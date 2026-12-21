import SwiftUI
import SetkaCore

/// Иконка группы: графитовая плитка с мини-иконками (2×2 или 3×3 — настройка).
struct GroupIconView: View {
    @Environment(\.setkaPalette) private var theme
    let group: GroupNode
    let cellSize: CGSize
    let selected: Bool

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var drag = DragController.shared
    @State private var miniIcons: [String: NSImage] = [:]
    @State private var hovering = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.gridIconLimit) private var iconLimit
    @Environment(\.pageAccessibilityVisible) private var pageAccessibilityVisible

    private var node: GridNode { .group(group) }
    private var isBeingDragged: Bool { drag.draggingNode?.id == node.id }
    private var isGroupCandidate: Bool { drag.groupCandidateID == node.id }
    private var isPendingCandidate: Bool { drag.pendingGroupCandidateID == node.id }

    private var iconSide: CGFloat {
        min(iconLimit, CGFloat(state.settingsForPresentation.iconSize),
            cellSize.width * 0.72,
            cellSize.height * 0.62)
    }

    private var mini: Int { state.settings.groupMiniGrid }

    var body: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: iconSide * 0.22, style: .continuous)
                .fill(theme.raised.opacity(0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: iconSide * 0.22, style: .continuous)
                        .strokeBorder(theme.line, lineWidth: 1)
                )
                .overlay(miniGrid.padding(iconSide * 0.1))
                .frame(width: iconSide, height: iconSide)
                .padding(6)
                // Рамка — только вокруг плитки, не на всю ячейку.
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

            Text(group.name)
                .font(.ui(12.5, .medium))
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: min(iconSide * 1.6, cellSize.width * 0.95))
        .opacity(isBeingDragged ? 0 : 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { state.openGroupID = group.id }
        .contextMenu {
            Button(L10n.text("Открыть", "Open")) { state.openGroupID = group.id }
            Button(L10n.text("Разгруппировать", "Ungroup")) { state.ungroup(id: group.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(L10n.text("Открыть папку", "Open folder"))
        .accessibilityAction { state.openGroupID = group.id }
        .accessibilityHidden(!pageAccessibilityVisible || isBeingDragged)
        .task(id: "\(group.allAppPaths.prefix(mini * mini).joined())|\(mini)|\(state.iconRevision)") {
            let side = miniSide * displayScale
            var images: [String: NSImage] = [:]
            for path in group.allAppPaths.prefix(mini * mini) {
                guard !Task.isCancelled else { return }
                images[path] = await IconCache.shared.icon(
                    for: path, pixelSize: min(side, 128),
                    customIconFile: state.appsByPath[path]?.customIconPath)
            }
            guard !Task.isCancelled else { return }
            miniIcons = images
        }
    }

    private var miniSide: CGFloat {
        let spacing: CGFloat = mini == 3 ? 3 : 4
        let inner = iconSide - iconSide * 0.2
        return (inner - spacing * CGFloat(mini - 1)) / CGFloat(mini)
    }

    private var miniGrid: some View {
        let paths = Array(group.allAppPaths.prefix(mini * mini))
        let spacing: CGFloat = mini == 3 ? 3 : 4
        let side = miniSide
        return VStack(spacing: spacing) {
            ForEach(0 ..< mini, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0 ..< mini, id: \.self) { col in
                        let idx = row * mini + col
                        if idx < paths.count, let img = miniIcons[paths[idx]] {
                            Image(nsImage: img)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: side, height: side)
                        } else {
                            Color.clear.frame(width: side, height: side)
                        }
                    }
                }
            }
        }
    }
}
