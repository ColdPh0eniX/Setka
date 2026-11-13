import SwiftUI

/// Живой сдвиг ленты страниц. Вынесен из AppState нарочно: он меняется
/// десятки раз в секунду, и подписана на него должна быть только лента
/// страниц — иначе каждый тик свайпа пересобирает все иконки (дёрганье).
@MainActor
final class PagingState: ObservableObject {
    static let shared = PagingState()

    /// Сдвиг в пунктах во время свайпа/панорамирования.
    @Published var dragOffset: CGFloat = 0
    /// Ширина страницы; обновляется PagesView.
    var width: CGFloat = 0
}
