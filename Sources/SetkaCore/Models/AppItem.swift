import Foundation

/// Установленное приложение, найденное сканером.
public struct AppItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    /// Абсолютный путь к .app-бандлу — первичный ключ.
    public let path: String
    /// Локализованное отображаемое имя.
    public var name: String
    /// Вторичный ключ на случай переезда бандла.
    public let bundleID: String?
    /// UTI категории (public.app-category.*) либо nil.
    public var categoryUTI: String?
    /// Локализованное (русское) имя категории.
    public var categoryName: String?
    /// Приложение в разработке (из манифеста DevApps) — значок в углу иконки.
    public var isDev: Bool
    /// Кастомная иконка (PNG) из манифеста DevApps.
    public var customIconPath: String?
    public var appID: String?
    /// Presentation only. Never used to authorize a bundle or to launch it.
    public var familyID: String?
    public var stage: String?
    public var version: String?

    public var url: URL { URL(fileURLWithPath: path) }

    public init(path: String, name: String, bundleID: String?,
                categoryUTI: String? = nil, categoryName: String? = nil,
                isDev: Bool = false, customIconPath: String? = nil, appID: String? = nil,
                stage: String? = nil, version: String? = nil, familyID: String? = nil) {
        self.path = path
        self.name = name
        self.bundleID = bundleID
        self.categoryUTI = categoryUTI
        self.categoryName = categoryName
        self.isDev = isDev
        self.customIconPath = customIconPath
        self.appID = appID
        self.familyID = familyID
        self.stage = stage
        self.version = version
    }
}
