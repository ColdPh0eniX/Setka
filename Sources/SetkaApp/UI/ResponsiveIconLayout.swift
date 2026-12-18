import SwiftUI

enum ResponsiveIconLayout {
    static func shelfLimit(viewport: CGSize) -> CGFloat {
        min(96, max(32, floor(viewport.height * 0.125)))
    }

    static func side(viewport: CGSize, configured: CGFloat, columns: Int, rows: Int,
                     hasShelf: Bool, hasError: Bool = false, shelfSize: CGFloat = 56) -> CGFloat {
        let shelf = hasShelf ? min(shelfSize, shelfLimit(viewport: viewport)) + 50 : 0
        let reservedHeight: CGFloat = 184 + shelf + (hasError ? 80 : 0)
        let vertical = max(viewport.height - reservedHeight, 0) * 0.62 / CGFloat(max(rows, 1))
        let horizontal = viewport.width * 0.84 / CGFloat(max(columns, 1)) * 0.72
        return max(12, min(configured, horizontal, vertical))
    }
}

private struct GridIconLimitKey: EnvironmentKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
}
extension EnvironmentValues {
    var gridIconLimit: CGFloat {
        get { self[GridIconLimitKey.self] }
        set { self[GridIconLimitKey.self] = newValue }
    }
}
