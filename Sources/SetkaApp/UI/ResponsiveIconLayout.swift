import SwiftUI

/// One conservative cap shared by grid and shelf; no measurements fed back into layout.
enum ResponsiveIconLayout {
    static func side(viewport: CGSize, configured: CGFloat, columns: Int, rows: Int,
                     hasShelf: Bool, hasError: Bool = false) -> CGFloat {
        let reserve: CGFloat = (hasShelf ? 360 : 180) + (hasError ? 80 : 0)
        let heightBudget = max(viewport.height - reserve, 0)
        let vertical = heightBudget * 0.62 / (CGFloat(max(rows, 1)) + (hasShelf ? 0.62 : 0))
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
