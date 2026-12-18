import AppKit
import SwiftUI
import SetkaCore

struct WorkshopShelfView: View {
    let iconLimit: CGFloat
    @ObservedObject private var state = AppState.shared

    var body: some View {
        let settings = state.settingsForPresentation
        WorkshopShelfContent(items: state.workshopApps,
                             iconSize: min(CGFloat(settings.workshopIconSize), iconLimit),
                             launch: { state.launch($0) },
                             refreshKey: "\(state.iconRevision)",
                             previewingGridSettings: state.settingsPreview != nil,
                             loadsRuntimeFacts: state.overlayIsVisible,
                             reduceMotion: settings.reduceMotion,
                             frameChanged: { DragController.shared.shelfFrame = $0 })
    }
}

/// Short shelves wrap their cells. Long shelves keep identical cells and scroll.
struct WorkshopShelfMetrics {
    let side: CGFloat
    var cellWidth: CGFloat { max(80, side + 16) }
    var spacing: CGFloat { 8 }
    var badgeHeight: CGFloat { side <= 32 ? 14 : 16 }
    var badgeExtension: CGFloat { 10 }
    var verticalInset: CGFloat { 10 }
    var nameSpacing: CGFloat { 4 }
    var nameHeight: CGFloat { 16 }
    var height: CGFloat { side + 2 * verticalInset + badgeExtension + nameSpacing + nameHeight }

    func rowWidth(count: Int) -> CGFloat {
        CGFloat(count) * cellWidth + CGFloat(max(count - 1, 0)) * spacing
    }
}

/// Data-driven content can be rendered with synthetic entries without AppState.
struct WorkshopShelfContent: View {
    let items: [AppItem]
    let iconSize: CGFloat
    var launch: (AppItem) -> Void = { _ in }
    var refreshKey = ""
    var previewingGridSettings = false
    var loadsRuntimeFacts = true
    var snapshotContentOnly = false
    var reduceMotion = false
    var frameChanged: (CGRect) -> Void = { _ in }
    @Environment(\.setkaPalette) private var theme

    var body: some View {
        if !items.isEmpty {
            let visible = WorkshopPresentation.visible(items)
            let metrics = WorkshopShelfMetrics(side: iconSize)
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            Group {
                if snapshotContentOnly {
                    HStack(spacing: metrics.spacing) { cells(visible, metrics: metrics) }
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: metrics.spacing) { cells(visible, metrics: metrics) }
                            .padding(.vertical, metrics.verticalInset)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .workshopWheelScrolling()
                }
            }
            .frame(maxWidth: metrics.rowWidth(count: visible.count))
            .frame(height: metrics.height)
            .padding(.horizontal, 14)
            .background(shape.fill(theme.panel))
            .overlay(shape.strokeBorder(theme.border, lineWidth: 1).allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Полка приложений")
            // Only the visible strip consumes wheel events. The margins still turn pages.
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("root")) }) {
                frameChanged($0)
            }
            .onDisappear { frameChanged(.zero) }
            // Keep the corner controls clear on long, scrolling shelves.
            .padding(.horizontal, 76)
            .frame(maxWidth: .infinity)
        }
    }

    private func cells(_ items: [AppItem], metrics: WorkshopShelfMetrics) -> some View {
        ForEach(items) { item in
            WorkshopItemView(item: item, metrics: metrics, loadsRuntimeFacts: loadsRuntimeFacts,
                             refreshKey: refreshKey, previewingGridSettings: previewingGridSettings,
                             reduceMotion: reduceMotion, launch: { launch(item) })
        }
    }
}

private struct WorkshopItemView: View {
    let item: AppItem
    let metrics: WorkshopShelfMetrics
    let loadsRuntimeFacts: Bool
    let refreshKey: String
    let previewingGridSettings: Bool
    let reduceMotion: Bool
    let launch: () -> Void
    @State private var icon: NSImage?
    @State private var loadedBucket: CGFloat?
    @State private var age: String?
    @State private var resolvedPath: String?
    @State private var project: URL?
    @State private var hovering = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.setkaPalette) private var theme

    private var side: CGFloat { metrics.side }
    private var stage: WorkshopStage? { item.stage.flatMap(WorkshopStage.init(manifestValue:)) }
    private var details: [String] {
        [item.name, stage?.title, item.version, age].compactMap { $0 }
    }
    private var iconBucket: CGFloat {
        if previewingGridSettings { return loadedBucket ?? 128 }
        return IconCache.bucket(for: side * displayScale)
    }

    var body: some View {
        Button(action: launch) {
            VStack(spacing: metrics.nameSpacing) {
                artwork
                    .frame(width: metrics.cellWidth)
                    .overlay(alignment: .bottom) {
                        if stage != nil || item.version != nil {
                            WorkshopStageBadge(stage: stage, version: item.version, height: metrics.badgeHeight)
                                .offset(y: metrics.badgeExtension)
                        }
                    }
                    .padding(.bottom, metrics.badgeExtension)
                Text(item.name).font(.ui(12, .medium)).foregroundStyle(theme.text)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(width: metrics.cellWidth, height: metrics.nameHeight)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(details.joined(separator: " · "))
        .accessibilityLabel(details.joined(separator: ", "))
        .contextMenu {
            Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            if let project {
                Button("Открыть папку проекта") { NSWorkspace.shared.activateFileViewerSelecting([project]) }
            }
        }
        .task(id: "\(loadsRuntimeFacts)|\(item.path)|\(item.customIconPath ?? "")|\(Int(iconBucket))|\(refreshKey)") {
            guard loadsRuntimeFacts else { return }
            let url = item.url
            let bucket = iconBucket
            let facts = await Task.detached(priority: .utility) {
                (own: WorkshopFacts.bundleHasOwnIcon(bundlePath: url.path),
                 date: WorkshopFacts.buildDate(bundlePath: url.path),
                 resolved: url.resolvingSymlinksInPath().path,
                 project: DevApps.workshopProjectDirectory(for: url))
            }.value
            guard !Task.isCancelled else { return }
            age = facts.date.map { WorkshopFacts.humanAge(from: $0) }
            resolvedPath = facts.resolved
            project = facts.project
            if item.customIconPath != nil || facts.own {
                let loaded = await IconCache.shared.icon(for: item.path, pixelSize: bucket,
                                                         customIconFile: item.customIconPath)
                guard !Task.isCancelled else { return }
                icon = loaded
            } else {
                icon = nil
            }
            loadedBucket = bucket
        }
    }

    private var artwork: some View {
        ZStack {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                WorkshopIconPlaceholder(name: item.name, side: side)
            }
        }
        .frame(width: side, height: side)
        .background(RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
            .fill(Color.white.opacity(hovering ? 0.06 : 0)).padding(-4))
        .overlay(alignment: .topTrailing) {
            if let resolvedPath { WorkshopRunningIndicator(resolvedPath: resolvedPath) }
        }
        .scaleEffect(hovering && !reduceMotion ? 1.05 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
    }
}

struct WorkshopStageBadge: View {
    let stage: WorkshopStage?
    let version: String?
    let height: CGFloat
    @Environment(\.setkaPalette) private var theme

    private var tint: Color {
        switch stage {
        case .alpha: Color(red: 0xF0 / 255, green: 0xB6 / 255, blue: 0xA1 / 255)
        case .beta: Color(red: 0xD5 / 255, green: 0xB3 / 255, blue: 0xFF / 255)
        case .release: Color(red: 0xE2 / 255, green: 0xC4 / 255, blue: 0x8F / 255)
        case .rc: theme.champagne
        case .dev, nil: theme.text
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if let stage, let version {
                Text("\(stage.title) \(version)").fixedSize()
            }
            Text(stage?.title ?? version ?? "").truncationMode(.middle)
        }
        .lineLimit(1)
        .font(.ui(10, .semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .frame(height: height)
        .background(Capsule().fill(Color(red: 0x15 / 255, green: 0x14 / 255, blue: 0x1B / 255)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 0.5))
        .allowsHitTesting(false)
    }
}

struct WorkshopIconPlaceholder: View {
    let name: String
    let side: CGFloat
    @Environment(\.setkaPalette) private var theme
    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
            .fill(theme.raised)
            .overlay(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                .strokeBorder(theme.accent.opacity(0.45), lineWidth: 1))
            .overlay(Text(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased())
                .font(.display(side * 0.42, .medium)).foregroundStyle(theme.text.opacity(0.72)))
            .frame(width: side, height: side)
    }
}

private struct WorkshopRunningIndicator: View {
    let resolvedPath: String
    @ObservedObject private var running = RunningAppsMonitor.shared
    @Environment(\.setkaPalette) private var theme
    var body: some View {
        if running.runningPaths.contains(resolvedPath) {
            Circle().fill(theme.champagne).frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(theme.background, lineWidth: 1.5))
                .offset(x: 3, y: -3).accessibilityLabel("Приложение запущено")
        }
    }
}
