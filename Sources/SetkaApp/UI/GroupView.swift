import SwiftUI
import SetkaCore

/// Раскрытая группа: стеклянная панель с редактируемым именем и содержимым
/// (приложения и вложенные группы).
struct GroupView: View {
    @Environment(\.setkaPalette) private var theme
    let group: GroupNode

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var drag = DragController.shared
    @State private var editingName = false
    @State private var draftName = ""
    @FocusState private var nameFocused: Bool

    private let columns = 4

    private var parentID: String? {
        LayoutOps.parentGroupID(of: group.id, in: state.layout)
    }

    var body: some View {
        let children = drag.displayGroupChildren(group.children, groupID: group.id)
        let rows = max((children.count + columns - 1) / columns, 1)

        VStack(spacing: 20) {
            header

            GeometryReader { geo in
                let cell = CGSize(width: geo.size.width / CGFloat(columns),
                                  height: geo.size.height / CGFloat(rows))
                ZStack(alignment: .topLeading) {
                    Color.clear
                    ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                        Group {
                            switch child {
                            case .app(let path):
                                if let item = state.appsByPath[path] {
                                    AppIconView(item: item, cellSize: cell, selected: state.selectedID == child.id)
                                }
                            case .group(let sub):
                                GroupIconView(group: sub, cellSize: cell, selected: state.selectedID == child.id)
                            }
                        }
                        .frame(width: cell.width, height: cell.height)
                        .position(x: (CGFloat(index % columns) + 0.5) * cell.width,
                                  y: (CGFloat(index / columns) + 0.5) * cell.height)
                    }
                }
                .onAppear { registerMetrics(geo, rows: rows) }
                .onChange(of: geo.frame(in: .named("root"))) { registerMetrics(geo, rows: rows) }
                .onChange(of: children.count) { registerMetrics(geo, rows: rows) }
            }
            .frame(height: CGFloat(rows) * 130)
        }
        .padding(28)
        .frame(width: 620)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(theme.surface.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [theme.accent.opacity(0.45), theme.line],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
        )
        .shadow(color: theme.shadow(0.4), radius: 40, y: 12)
    }

    private var header: some View {
        ZStack {
            nameView
            if let parentID {
                HStack {
                    Button {
                        state.openGroupID = parentID
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                            Text(L10n.text("Назад", "Back"))
                                .font(.ui(12.5))
                        }
                        .foregroundStyle(theme.textDim)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
        }
    }

    private var nameView: some View {
        Group {
            if editingName {
                TextField(L10n.text("Название группы", "Folder name"), text: $draftName)
                    .textFieldStyle(.plain)
                    .font(.display(22, .semibold))
                    .foregroundStyle(theme.text)
                    .multilineTextAlignment(.center)
                    .focused($nameFocused)
                    .frame(maxWidth: 320)
                    .onChange(of: nameFocused) { state.textEditingIsActive = nameFocused }
                    .onDisappear { state.textEditingIsActive = false }
                    .onSubmit { commitName() }
                    .onExitCommand { editingName = false; state.textEditingIsActive = false }
            } else {
                Text(group.name)
                    .font(.display(22, .semibold))
                    .foregroundStyle(theme.text)
                    .onTapGesture {
                        draftName = group.name
                        editingName = true
                        nameFocused = true
                    }
            }
        }
    }

    private func commitName() {
        state.renameGroup(id: group.id, to: draftName)
        editingName = false
        state.textEditingIsActive = false
    }

    private func registerMetrics(_ geo: GeometryProxy, rows: Int) {
        var metrics = GridMetrics()
        metrics.frame = geo.frame(in: .named("root"))
        metrics.columns = columns
        metrics.rows = rows
        metrics.insetRatio = 0
        DragController.shared.groupMetrics = metrics
    }
}
