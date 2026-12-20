import Foundation

/// Чистая merge-логика раскладки — отдельно от I/O, полностью тестируема.
public enum LayoutMerger {
    /// Первичная раскладка: приложения по алфавиту, страницами по itemsPerPage.
    public static func initialLayout(appPaths: [String], itemsPerPage: Int) -> Layout {
        let per = max(itemsPerPage, 1)
        let pages = stride(from: 0, to: appPaths.count, by: per).map { start in
            Page(nodes: appPaths[start ..< min(start + per, appPaths.count)]
                .map { GridNode.app(path: $0) })
        }
        return Layout(pages: pages.isEmpty ? [Page()] : pages)
    }

    /// Слияние существующей раскладки со свежим сканом:
    /// исчезнувшие приложения удаляются (пустые группы схлопываются),
    /// новые добавляются в конец последней страницы (с переливом в новые страницы).
    /// Порядок существующих узлов не меняется.
    ///
    /// `devPaths` — приложения мастерской. Они НЕ часть раскладки: своя витрина
    /// (полка) живёт под сеткой на всех страницах. Поэтому в страницы они не
    /// добавляются, пропавшими не считаются, а если попали в layout.json от
    /// прежних версий — вычищаются отсюда при первом же слиянии.
    public static func merge(layout: Layout, scannedPaths: [String], itemsPerPage: Int,
                             devPaths: Set<String> = []) -> Layout {
        // Приложение мастерской исключается из скана целиком: и «новым» его не
        // сочтут, и из старых страниц уберут тем же проходом очистки.
        let pageablePaths = devPaths.isEmpty ? scannedPaths
            : scannedPaths.filter { !devPaths.contains($0) }
        let scanned = Set(pageablePaths)
        var result = Layout(pages: [])

        // 1. Вычистить исчезнувшее (рекурсивно; пустые группы схлопываются).
        func clean(_ node: GridNode) -> GridNode? {
            switch node {
            case .app(let path):
                return scanned.contains(path) ? node : nil
            case .group(var group):
                group.children = group.children.compactMap(clean)
                return group.children.isEmpty ? nil : .group(group)
            }
        }
        for page in layout.pages {
            let nodes = page.nodes.compactMap(clean)
            if !nodes.isEmpty || page.name != nil {
                result.pages.append(Page(name: page.name, nodes: nodes))
            }
        }

        // 2. Добавить новое — в конец, с переливом.
        let known = result.allAppPaths
        let newPaths = pageablePaths.filter { !known.contains($0) }
        let per = max(itemsPerPage, 1)
        for path in newPaths {
            if result.pages.isEmpty || result.pages[result.pages.count - 1].nodes.count >= per {
                result.pages.append(Page())
            }
            result.pages[result.pages.count - 1].nodes.append(.app(path: path))
        }

        if result.pages.isEmpty { result.pages = [Page()] }
        return result
    }

    /// Перекладка под новый размер сетки: порядок сохраняется, страницы перенарезаются.
    public static func reflow(layout: Layout, itemsPerPage: Int) -> Layout {
        let per = max(itemsPerPage, 1)
        let nodes = layout.pages.flatMap(\.nodes)
        let pages = stride(from: 0, to: nodes.count, by: per).map {
            Page(nodes: Array(nodes[$0 ..< min($0 + per, nodes.count)]))
        }
        return Layout(pages: pages.isEmpty ? [Page()] : pages)
    }
}

/// Хранилище раскладки: подтверждённая атомарная запись.
@MainActor
public final class LayoutStore {
    public let fileURL: URL
    private let profile: ProfileStorage?
    public private(set) var lastError: String?

    public init(fileURL: URL = SetkaPaths.layoutFile, profile: ProfileStorage? = nil) {
        self.fileURL = fileURL
        self.profile = profile
    }

    private func readData() throws -> Data {
        guard let profile else { return try Data(contentsOf: fileURL) }
        guard let data = try profile.read(fileURL.lastPathComponent, in: fileURL.deletingLastPathComponent())
        else { throw CocoaError(.fileReadNoSuchFile) }
        return data
    }

    public func load() -> Layout? {
        lastError = nil
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        do { return try loadChecked() }
        catch { lastError = String(describing: error); return nil }
    }

    public func loadChecked() throws -> Layout {
        try JSONDecoder().decode(Layout.self, from: readData())
    }

    @discardableResult
    public func save(_ layout: Layout) -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(layout)
            let folder = fileURL.deletingLastPathComponent()
            if let profile {
                try profile.write(data, named: fileURL.lastPathComponent, in: folder)
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
            }
            lastError = nil
            return true
        } catch { lastError = String(describing: error); return false }
    }
}
