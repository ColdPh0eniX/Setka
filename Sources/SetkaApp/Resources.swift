import Foundation

/// Доступ к SPM-ресурсам: Bundle.module ненадёжен после переноса в .app,
/// поэтому сначала ищем бандл ресурсов вручную.
enum Resources {
    static let bundle: Bundle = {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Setka_SetkaApp.bundle"),
            Bundle.main.executableURL?.deletingLastPathComponent()
                .appendingPathComponent("Setka_SetkaApp.bundle"),
        ]
        for candidate in candidates {
            if let candidate, let bundle = Bundle(url: candidate) { return bundle }
        }
        return Bundle.module // dev-запуск через swift run / .build
    }()

    /// Таблица «UTI категории → русское название».
    static func categoriesTable() -> [String: String] {
        guard let url = bundle.url(forResource: "Categories", withExtension: "json",
                                   subdirectory: "Resources")
                ?? bundle.url(forResource: "Categories", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return table
    }

    /// URL шрифтов для регистрации.
    static func fontURLs() -> [URL] {
        let dirs = [
            bundle.resourceURL?.appendingPathComponent("Resources/Fonts"),
            bundle.resourceURL?.appendingPathComponent("Fonts"),
        ]
        for dir in dirs {
            if let dir,
               let files = try? FileManager.default.contentsOfDirectory(
                   at: dir, includingPropertiesForKeys: nil) {
                let fonts = files.filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
                if !fonts.isEmpty { return fonts }
            }
        }
        return []
    }
}
