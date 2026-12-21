import SwiftUI
import SetkaCore

/// Иконка приложения с подписью: hover, выделение, запуск, перетаскивание.
struct AppIconView: View {
    @Environment(\.setkaPalette) private var theme
    let item: AppItem
    let cellSize: CGSize
    let selected: Bool

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var drag = DragController.shared
    @State private var icon: NSImage?
    @State private var loadedBucket: CGFloat?
    @State private var hovering = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.gridIconLimit) private var iconLimit
    @Environment(\.pageAccessibilityVisible) private var pageAccessibilityVisible

    private var node: GridNode { .app(path: item.path) }
    private var isBeingDragged: Bool { drag.draggingNode?.id == node.id }
    private var isGroupCandidate: Bool { drag.groupCandidateID == node.id }
    private var isPendingCandidate: Bool { drag.pendingGroupCandidateID == node.id }

    private var iconSide: CGFloat {
        min(iconLimit, CGFloat(state.settingsForPresentation.iconSize),
            cellSize.width * 0.72,
            cellSize.height * 0.62)
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: iconSide, height: iconSide)
                } else {
                    RoundedRectangle(cornerRadius: iconSide * 0.22, style: .continuous)
                        .fill(theme.raised.opacity(0.6))
                        .frame(width: iconSide, height: iconSide)
                }
            }
            // Значок «в разработке»: точка-шампань в углу (DevApps).
            .overlay(alignment: .topTrailing) {
                if item.isDev {
                    Circle()
                        .fill(theme.accent)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(theme.background, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }
            .padding(6)
            // Рамка — только вокруг иконки, не на всю ячейку.
            .background(
                RoundedRectangle(cornerRadius: iconSide * 0.26, style: .continuous)
                    .fill(Color.white.opacity(hovering && !drag.isDragging ? 0.06 : 0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: iconSide * 0.26, style: .continuous)
                    .strokeBorder(selected ? theme.accent : .clear, lineWidth: 1.5)
            )
            // Цель растёт при наведении (1.12) и сильнее после паузы (1.2) — как в iOS.
            .scaleEffect(hovering && !drag.isDragging && !state.settings.reduceMotion ? 1.06
                         : (isGroupCandidate ? 1.2 : (isPendingCandidate ? 1.12 : 1.0)))
            .animation(state.settings.reduceMotion ? nil : .spring(duration: 0.18), value: hovering)
            .animation(state.settings.reduceMotion ? nil : .spring(duration: 0.16), value: isPendingCandidate)
            .animation(state.settings.reduceMotion ? nil : .spring(duration: 0.16), value: isGroupCandidate)

            Text(item.name)
                .font(.ui(12.5, .medium))
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: min(iconSide * 1.6, cellSize.width * 0.95))
        .opacity(isBeingDragged ? 0 : 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { state.launch(item) }
        .contextMenu {
            Button(L10n.text("Показать в Finder", "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(L10n.text("Запустить приложение", "Open app"))
        .accessibilityAction { state.launch(item) }
        .accessibilityHidden(!pageAccessibilityVisible || isBeingDragged)
        .task(id: "\(item.path)-\(item.customIconPath ?? "")-\(Int(iconBucket))|\(state.iconRevision)") {
            let bucket = iconBucket
            let loaded = await IconCache.shared.icon(for: item.path, pixelSize: bucket,
                                                     customIconFile: item.customIconPath)
            guard !Task.isCancelled else { return }
            icon = loaded
            loadedBucket = bucket
        }
    }

    private var iconBucket: CGFloat {
        if state.settingsPreview != nil { return loadedBucket ?? 128 }
        return IconCache.bucket(for: iconSide * displayScale)
    }
}
