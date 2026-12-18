import AppKit
import SwiftUI
import SetkaCore

struct WorkshopShelfView: View {
    @Environment(\.gridIconLimit) private var iconLimit
    @ObservedObject private var state = AppState.shared

    var body: some View {
        WorkshopShelfContent(items: state.workshopApps, iconSize: min(CGFloat(state.settingsForPresentation.iconSize), iconLimit),
                             launch: { state.launch($0) }, refreshKey: "\(state.overlayIsVisible)|\(state.iconRevision)",
                             previewingGridSettings: state.settingsPreview != nil)
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { DragController.shared.shelfFrame = geo.frame(in: .named("root")) }
                    .onChange(of: geo.frame(in: .named("root"))) {
                        DragController.shared.shelfFrame = geo.frame(in: .named("root"))
                    }
                    .onDisappear { DragController.shared.shelfFrame = .zero }
            })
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
    @State private var expanded = false

    private var visible: [AppItem] { WorkshopPresentation.visible(items, expanded: expanded) }
    private var hiddenCount: Int { WorkshopPresentation.visible(items, expanded: true).count - WorkshopPresentation.visible(items, expanded: false).count }

    var body: some View {
        if !items.isEmpty {
            VStack(spacing: 12) {
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack {
                    Label("Мастерская", systemImage: "hammer")
                        .font(.ui(12.5, .medium)).foregroundStyle(Theme.textDim)
                    Spacer()
                    if hiddenCount > 0 {
                        Button(expanded ? "Свернуть" : "Показать все (+\(hiddenCount))") {
                            expanded.toggle()
                        }
                        .buttonStyle(.plain).font(.ui(12.5, .medium)).foregroundStyle(Theme.accent)
                        .accessibilityHint("Дополнительные сборки сохраняются на полке")
                    }
                }
                if snapshotContentOnly {
                    row
                } else {
                    ScrollView(.horizontal) { row }.scrollIndicators(.visible)
                        .frame(height: iconSize + 80)
                }
            }
            .padding(.horizontal, 36)
        }
    }
    private var row: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(visible) { item in
                WorkshopItemView(item: item, side: iconSize, loadsRuntimeFacts: loadsRuntimeFacts,
                                 refreshKey: refreshKey, previewingGridSettings: previewingGridSettings,
                                 launch: { launch(item) })
            }
        }.padding(.horizontal, 6).padding(.vertical, 6)
    }

}

private struct WorkshopItemView: View {
    let item: AppItem
    let side: CGFloat
    let loadsRuntimeFacts: Bool
    let refreshKey: String
    let previewingGridSettings: Bool
    let launch: () -> Void
    @State private var icon: NSImage?
    @State private var loadedBucket: CGFloat?
    @State private var age: String?
    @State private var hovering = false
    @Environment(\.displayScale) private var displayScale
    private var stage: WorkshopStage? { item.stage.flatMap(WorkshopStage.init(manifestValue:)) }
    private var iconBucket: CGFloat {
        if previewingGridSettings { return loadedBucket ?? 128 }
        return IconCache.bucket(for: side * displayScale)
    }

    var body: some View {
        Button(action: launch) {
            VStack(spacing: 8) {
                ZStack {
                    if let icon {
                        Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    } else {
                        WorkshopIconPlaceholder(name: item.name, side: side)
                    }
                }
                .frame(width: side, height: side)
                .overlay(alignment: .topTrailing) {
                    if loadsRuntimeFacts { WorkshopRunningIndicator(path: item.path) }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.06 : 0)))
                .scaleEffect(hovering ? 1.06 : 1)
                .animation(.spring(duration: 0.18), value: hovering)
                Text(item.name).font(.ui(12.5, .medium)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.tail)
                HStack(spacing: 5) {
                    if let stage { WorkshopStageBadge(stage: stage) }
                    if let age { Text(age).font(.ui(10)).foregroundStyle(Theme.textDim).lineLimit(1) }
                }.frame(height: 18)
            }
            .frame(width: max(side * 1.6, 110))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help([item.name, stage?.title].compactMap { $0 }.joined(separator: " · "))
        .accessibilityLabel([item.name, stage?.title].compactMap { $0 }.joined(separator: ", "))
        .contextMenu {
            Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            if let project = DevApps.workshopProjectDirectory(for: item.url) {
                Button("Открыть папку проекта") { NSWorkspace.shared.activateFileViewerSelecting([project]) }
            }
        }
        .task(id: "\(item.path)|\(item.customIconPath ?? "")|\(Int(iconBucket))|\(refreshKey)") {
            guard loadsRuntimeFacts else { return }
            let path = item.path
            let bucket = iconBucket
            let facts = await Task.detached(priority: .utility) {
                (own: WorkshopFacts.bundleHasOwnIcon(bundlePath: path), date: WorkshopFacts.buildDate(bundlePath: path))
            }.value
            guard !Task.isCancelled else { return }
            age = facts.date.map { WorkshopFacts.humanAge(from: $0) }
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
}

struct WorkshopStageBadge: View {
    let stage: WorkshopStage
    var body: some View {
        Text(stage.title).font(.ui(9, .medium)).foregroundStyle(Theme.accent).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Theme.raised))
            .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 0.5))
    }
}

struct WorkshopIconPlaceholder: View {
    let name: String
    let side: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
            .fill(Theme.raised)
            .overlay(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                .strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1))
            .overlay(Text(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased())
                .font(.display(side * 0.42, .medium)).foregroundStyle(Theme.text.opacity(0.72)))
            .frame(width: side, height: side)
    }
}

private struct WorkshopRunningIndicator: View {
    let path: String
    @ObservedObject private var running = RunningAppsMonitor.shared
    var body: some View {
        if running.isRunning(bundlePath: path) {
            Circle().fill(Theme.accent).frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(Theme.background, lineWidth: 1.5))
                .offset(x: 3, y: -3).accessibilityLabel("Приложение запущено")
        }
    }
}
