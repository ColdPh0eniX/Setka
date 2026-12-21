import Foundation
import CoreServices

/// Определение категории приложения: Info.plist → Spotlight → своя таблица.
public struct CategoryProvider: Sendable {
    /// UTI (public.app-category.*) → русское название.
    private let table: [String: String]

    private static let englishTable: [String: String] = [
        "public.app-category.business": "Business",
        "public.app-category.developer-tools": "Developer Tools",
        "public.app-category.education": "Education",
        "public.app-category.entertainment": "Entertainment",
        "public.app-category.finance": "Finance",
        "public.app-category.games": "Games",
        "public.app-category.graphics-design": "Graphics & Design",
        "public.app-category.healthcare-fitness": "Health & Fitness",
        "public.app-category.lifestyle": "Lifestyle",
        "public.app-category.medical": "Medical",
        "public.app-category.music": "Music",
        "public.app-category.news": "News",
        "public.app-category.photography": "Photography",
        "public.app-category.productivity": "Productivity",
        "public.app-category.reference": "Reference",
        "public.app-category.social-networking": "Social Networking",
        "public.app-category.sports": "Sports",
        "public.app-category.travel": "Travel",
        "public.app-category.utilities": "Utilities",
        "public.app-category.video": "Video",
        "public.app-category.weather": "Weather"
    ]

    public init(localizedTable: [String: String]) {
        self.table = localizedTable
    }

    /// Spotlight возвращает имя категории на языке системы, который может отличаться
    /// от языка Сетки. Сохраняем его для категорий, отсутствующих в таблице.
    public func category(for url: URL) -> (uti: String?, name: String?) {
        var uti: String?
        var name: String?

        // 1. Быстрый путь: Info.plist (есть у меньшинства приложений).
        if let bundle = Bundle(url: url),
           let plistUTI = bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String,
           !plistUTI.isEmpty {
            uti = plistUTI
        }

        // 2. Spotlight-метаданные (работает и без Info.plist-ключа).
        if let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) {
            if uti == nil {
                uti = MDItemCopyAttribute(item, "kMDItemAppStoreCategoryType" as CFString) as? String
            }
            name = MDItemCopyAttribute(item, "kMDItemAppStoreCategory" as CFString) as? String
        }

        return (uti, localizedName(uti: uti, fallback: name))
    }

    private func localizedName(uti: String?, fallback: String?) -> String? {
        guard let uti else { return fallback }
        return (L10n.isEnglish ? Self.englishTable[uti] : table[uti]) ?? fallback
    }

    public func displayName(for url: URL) -> String {
        category(for: url).name ?? L10n.text("Другое", "Other")
    }

    /// Resolve again at rebuild time. Changing the language alone never renames saved pages.
    public func displayName(for item: AppItem) -> String {
        localizedName(uti: item.categoryUTI, fallback: item.categoryName) ?? L10n.text("Другое", "Other")
    }
}

/// Сборка раскладки по категориям: страница = категория.
public enum CategoryLayoutBuilder {
    /// Приложения группируются по имени категории; категории и приложения — по алфавиту.
    /// Категория, не влезающая в страницу, продолжается на «Имя 2», «Имя 3»…
    public static func byCategories(items: [(path: String, name: String, category: String)],
                                    itemsPerPage: Int) -> Layout {
        let per = max(itemsPerPage, 1)
        let grouped = Dictionary(grouping: items, by: \.category)
        var pages: [Page] = []
        for category in grouped.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let apps = grouped[category]!
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let chunks = stride(from: 0, to: apps.count, by: per).map {
                Array(apps[$0 ..< min($0 + per, apps.count)])
            }
            for (n, chunk) in chunks.enumerated() {
                let title = chunks.count > 1 ? "\(category) \(n + 1)" : category
                pages.append(Page(name: title, nodes: chunk.map { .app(path: $0.path) }))
            }
        }
        return Layout(pages: pages.isEmpty ? [Page()] : pages)
    }

    /// Перестройка по алфавиту (страницы без имён).
    public static func alphabetical(items: [(path: String, name: String)],
                                    itemsPerPage: Int) -> Layout {
        let sorted = items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return LayoutMerger.initialLayout(appPaths: sorted.map(\.path), itemsPerPage: itemsPerPage)
    }
}
