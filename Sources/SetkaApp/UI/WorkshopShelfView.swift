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
                             interactive: state.overlayIsVisible && !state.showPageManager && !state.showingWelcome && !state.showingInfo
                                 && state.openGroupID == nil && state.folderDropPrompt == nil,
                             tourCopiesPrompt: state.showingWelcome && state.welcomeStep == .workshop,
                             frameChanged: { DragController.shared.shelfFrame = $0 })
    }
}

/// Short shelves wrap their cells. Long shelves keep identical cells and scroll.
struct WorkshopShelfMetrics: Equatable {
    let side: CGFloat
    var cellWidth: CGFloat { max(80, side + 16) }
    var spacing: CGFloat { 8 }
    var zoomGrowth: CGFloat { min(24, side * 0.48) }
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

struct EmptyWorkshopShelf: View {
    static let standardHeight: CGFloat = 78
    var tourCopiesPrompt = false

    private var prompt: some View {
        AgentPromptButton()
            .opacity(tourCopiesPrompt ? 0 : 1)
            .tourTarget(.shelfPrompt)
    }
    @Environment(\.setkaPalette) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                Image(systemName: "tray")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(width: 38, height: 38)
                    .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                instructions(alignment: .leading)
                prompt.padding(.leading, 6)
            }
            .fixedSize()
            VStack(spacing: 10) {
                instructions(alignment: .center)
                prompt
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(minHeight: Self.standardHeight)
        // A click in the space around the button must not dismiss the grid.
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
        }
    }

    private func instructions(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(L10n.text("На полке пока нет приложений", "Your shelf is empty"))
                .font(.ui(14, .semibold))
                .foregroundStyle(theme.text)
            Text(L10n.text("Скопируй текст, вставь в чат с агентом и назови приложение.",
                           "Paste the prompt into a chat with your agent and name the app."))
                .font(.ui(12.5))
                .foregroundStyle(theme.textDim)
        }
        .accessibilityElement(children: .combine)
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
    var interactive = true
    var tourCopiesPrompt = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var lens = ShelfLens()
    var frameChanged: (CGRect) -> Void = { _ in }
    @Environment(\.setkaPalette) private var theme

    var body: some View {
        let orchestra = theme.isOrchestra
        let headroom = orchestra && !items.isEmpty ? ShelfLensGeometry.headroom : 0
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        // Keep one frame observer when the first shortcut appears or the last one goes away.
        ZStack {
            if items.isEmpty {
                EmptyWorkshopShelf(tourCopiesPrompt: tourCopiesPrompt)
                    .disabled(!interactive || previewingGridSettings)
            } else {
                populatedShelf(headroom: headroom)
            }
        }
        .background {
            shape.fill(theme.panel)
                .overlay {
                    if orchestra {
                        shape.fill(LinearGradient(colors: [theme.accent.opacity(0.055), .clear],
                                                  startPoint: .top, endPoint: .bottom))
                    }
                }
                .overlay(shape.strokeBorder(theme.border, lineWidth: 1))
                .padding(.top, headroom)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Полка приложений", "App shelf"))
        // Only the visible strip consumes wheel events. The margins still turn pages.
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("root")) }) {
            frameChanged($0)
        }
        .tourTarget(.shelf)
        .onDisappear { frameChanged(.zero) }
        .padding(.top, -headroom)
        // Keep the corner controls clear on long, scrolling shelves.
        .padding(.horizontal, 76)
        .frame(maxWidth: .infinity)
    }

    private func populatedShelf(headroom: CGFloat) -> some View {
        let visible = WorkshopPresentation.visible(items)
        let metrics = WorkshopShelfMetrics(side: iconSize)
        let geometry = ShelfLensGeometry(metrics: metrics, count: visible.count)
        let enabled = theme.isOrchestra && interactive && !previewingGridSettings
            && !reduceMotion && !systemReduceMotion
        return Group {
            if snapshotContentOnly {
                HStack(spacing: metrics.spacing) { cells(visible, geometry, enabled) }
                    .padding(.horizontal, ShelfLensGeometry.inset)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: metrics.spacing) { cells(visible, geometry, enabled) }
                        .padding(.vertical, metrics.verticalInset)
                        .padding(.horizontal, ShelfLensGeometry.inset)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .workshopWheelScrolling { x in lens.scrolled(to: x, in: geometry) }
            }
        }
        .frame(maxWidth: metrics.rowWidth(count: visible.count) + 2 * ShelfLensGeometry.inset)
        .frame(height: metrics.height + headroom)
        .onContinuousHover { phase in
            if enabled { lens.hover(phase, in: geometry) }
        }
        .onChange(of: enabled) { lens.end() }
        .onChange(of: geometry) { lens.end() }
        .onDisappear { lens.end() }
    }

    private func cells(_ items: [AppItem], _ geometry: ShelfLensGeometry, _ enabled: Bool) -> some View {
        ForEach(items.enumerated(), id: \.element.id) { index, item in
            WorkshopItemView(item: item, metrics: geometry.metrics, loadsRuntimeFacts: loadsRuntimeFacts,
                             refreshKey: refreshKey, previewingGridSettings: previewingGridSettings,
                             reduceMotion: reduceMotion || systemReduceMotion,
                             focus: enabled ? lens.cell(index) : nil, launch: { launch(item) })
        }
    }
}

/// Keep the hit rectangle fixed. The stage text stays sharp and the process dot
/// follows the enlarged corner without growing or covering the badge.
private struct ShelfArtworkMotion: ViewModifier {
    let metrics: WorkshopShelfMetrics
    let focus: ShelfLens.Cell?
    let stage: WorkshopStage?
    let version: String?
    let runningPath: String?

    func body(content: Content) -> some View {
        let effect = focus?.effect ?? .rest
        let extra = (effect.scale - 1) * metrics.side
        content
            .scaleEffect(effect.scale, anchor: .bottom)
            .overlay(alignment: .topTrailing) {
                if let runningPath {
                    WorkshopRunningIndicator(resolvedPath: runningPath)
                        .offset(x: extra / 2, y: -extra)
                }
            }
            .frame(width: metrics.cellWidth)
            .overlay(alignment: .bottom) {
                if stage != nil || version != nil {
                    WorkshopStageBadge(stage: stage, version: version, height: metrics.badgeHeight)
                        .offset(y: metrics.badgeExtension)
                }
            }
            .offset(x: effect.shift, y: -effect.lift)
            .padding(.bottom, metrics.badgeExtension)
    }
}

private struct WorkshopItemView: View {
    let item: AppItem
    let metrics: WorkshopShelfMetrics
    let loadsRuntimeFacts: Bool
    let refreshKey: String
    let previewingGridSettings: Bool
    let reduceMotion: Bool
    let focus: ShelfLens.Cell?
    let launch: () -> Void
    @State private var icon: NSImage?
    @State private var loadedBucket: CGFloat?
    @State private var buildDate: Date?
    @State private var resolvedPath: String?
    @State private var project: URL?
    @State private var hovering = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.setkaPalette) private var theme

    private var side: CGFloat { metrics.side }
    private var stage: WorkshopStage? { item.stage.flatMap(WorkshopStage.init(manifestValue:)) }
    private var details: [String] {
        [item.name, item.url.pathExtension == "html" ? L10n.text("Открыть в браузере", "Open in browser") : nil,
         stage?.title, item.version, buildDate.map { WorkshopFacts.humanAge(from: $0) }].compactMap { $0 }
    }
    private var iconBucket: CGFloat {
        if previewingGridSettings { return loadedBucket ?? 128 }
        // Choose one raster size for the whole gesture, never one per mouse event.
        let peak = theme.isOrchestra && !reduceMotion ? side + metrics.zoomGrowth : side
        return IconCache.bucket(for: peak * displayScale)
    }

    var body: some View {
        let labels = details
        Button(action: launch) {
            VStack(spacing: metrics.nameSpacing) {
                artwork
                    .modifier(ShelfArtworkMotion(metrics: metrics, focus: focus, stage: stage,
                                                 version: item.version, runningPath: resolvedPath))
                Text(item.name).font(.ui(12, .medium)).foregroundStyle(theme.text)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(width: metrics.cellWidth, height: metrics.nameHeight)
            }
            .padding(.top, theme.isOrchestra ? ShelfLensGeometry.headroom : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = focus == nil && $0 }
        .help(labels.joined(separator: " · "))
        .accessibilityLabel(labels.joined(separator: ", "))
        .contextMenu {
            Button(L10n.text("Показать в Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            if let project {
                Button(L10n.text("Открыть папку проекта", "Open Project Folder")) { NSWorkspace.shared.activateFileViewerSelecting([project]) }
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
            buildDate = facts.date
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
            .fill((theme.isOrchestra ? theme.accent : .white).opacity(hovering && focus == nil ? 0.075 : 0))
            .padding(-3))
        .scaleEffect(hovering && !reduceMotion && !theme.isOrchestra ? 1.05 : 1)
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
        case .alpha, .dev: Color(red: 0xF0 / 255, green: 0xB6 / 255, blue: 0xA1 / 255)
        case .beta: theme.isOrchestra ? theme.accent : Color(red: 0xD5 / 255, green: 0xB3 / 255, blue: 0xFF / 255)
        case .release: theme.champagne
        case .rc: theme.accentLight
        case nil: theme.text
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
        .background {
            let pill = Capsule(style: .circular)
            pill.fill(Color(red: 0x15 / 255, green: 0x14 / 255, blue: 0x1B / 255))
                .overlay(pill.fill(tint.opacity(theme.isOrchestra ? 0.16 : 0)))
                .overlay(pill.strokeBorder(tint.opacity(theme.isOrchestra ? 0.45 : 0.35), lineWidth: 0.5))
        }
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
                .offset(x: 3, y: -3).accessibilityLabel(L10n.text("Приложение запущено", "App is running"))
        }
    }
}
