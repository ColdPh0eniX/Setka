import SwiftUI
import SetkaCore

/// Одна страница сетки: явная раскладка N×M, позиция ячейки — чистая функция индекса.
struct GridPageView: View {
    let nodes: [GridNode]
    let columns: Int
    let rows: Int
    let animateReorder: Bool
    @ObservedObject private var state = AppState.shared

    var body: some View {
        GeometryReader { geo in
            let cols = columns
            let insetX = geo.size.width * 0.08
            let field = CGSize(width: geo.size.width - insetX * 2, height: geo.size.height)
            let cell = CGSize(width: field.width / CGFloat(cols),
                              height: field.height / CGFloat(rows))

            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                    NodeCellView(node: node,
                                 cellSize: cell,
                                 selected: state.selectedID == node.id)
                        .frame(width: cell.width, height: cell.height)
                        .position(Self.cellCenter(index: index, columns: cols,
                                                  cell: cell, insetX: insetX))
                }
            }
            // Сдвиг иконок при перетаскивании — пружиной.
            .animation(animateReorder ? .spring(duration: 0.25) : nil, value: nodes.map(\.id))
        }
    }

    static func cellCenter(index: Int, columns: Int, cell: CGSize, insetX: CGFloat) -> CGPoint {
        let col = index % columns
        let row = index / columns
        return CGPoint(x: insetX + (CGFloat(col) + 0.5) * cell.width,
                       y: (CGFloat(row) + 0.5) * cell.height)
    }
}

/// Ячейка-узел: приложение либо группа.
struct NodeCellView: View {
    let node: GridNode
    let cellSize: CGSize
    let selected: Bool

    @ObservedObject private var state = AppState.shared

    var body: some View {
        switch node {
        case .app(let path):
            if let item = state.appsByPath[path] {
                AppIconView(item: item, cellSize: cellSize, selected: selected)
            } else {
                Color.clear // приложение ещё не просканировано / исчезло
            }
        case .group(let group):
            GroupIconView(group: group, cellSize: cellSize, selected: selected)
        }
    }
}
