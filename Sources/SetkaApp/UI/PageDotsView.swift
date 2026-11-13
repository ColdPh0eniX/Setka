import SwiftUI

/// Точки-пагинация: текущая страница — шампань, клик — переход.
struct PageDotsView: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0 ..< max(state.pages.count, 1), id: \.self) { index in
                Circle()
                    .fill(index == state.currentPage
                          ? Theme.accent
                          : Theme.textDim.opacity(0.4))
                    .frame(width: 7, height: 7)
                    .contentShape(Circle().scale(2.5))
                    .onTapGesture { state.goToPage(index) }
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.15), value: state.currentPage)
        .opacity(state.pages.count > 1 ? 1 : 0)
    }
}
