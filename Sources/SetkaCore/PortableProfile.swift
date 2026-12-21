import Foundation

/// A proposal for the caller to confirm and apply as one undoable change.
public struct PortableImport: Sendable {
    public let state: SetkaState
    public let matched: Int
    public let missing: Int
    public let added: Int
}

/// Only a local scan can supply launch paths. The file carries no permissions,
/// Workshop entries, group identifiers, wallpaper, or device-specific settings.
public enum PortableProfile {
    public static let maximumBytes = 1_048_576

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private struct Document: Codable {
        var format = "ru.setka.portable"
        var version = 1
        let settings: Preferences
        let pages: [Sheet]
    }

    private struct Sheet: Codable {
        let name: String?
        let nodes: [Entry]
    }

    private struct Entry: Codable {
        var bundleID: String?
        var name: String?
        var children: [Entry]?
    }

    // Intentionally separate from the tolerant on-disk Settings decoder.
    private struct Preferences: Codable {
        let appearance: Settings.Appearance
        let customTheme: ThemeStyle?
        let columns, rows, groupMiniGrid, homePage: Int
        let iconSize, workshopIconSize, edgeFlipDelay: Double
        let reduceMotion: Bool

        init(_ settings: Settings) {
            appearance = settings.appearance
            customTheme = settings.customTheme
            columns = settings.columns
            rows = settings.rows
            groupMiniGrid = settings.groupMiniGrid
            homePage = settings.homePage
            iconSize = settings.iconSize
            workshopIconSize = settings.workshopIconSize
            edgeFlipDelay = settings.edgeFlipDelay
            reduceMotion = settings.reduceMotion
        }

        func applying(to local: Settings) throws -> Settings {
            if let error = customTheme?.validationError { throw Failure(error) }
            var result = local
            result.appearance = appearance
            result.customTheme = customTheme?.normalized
            result.columns = columns
            result.rows = rows
            result.groupMiniGrid = groupMiniGrid
            result.homePage = homePage
            result.iconSize = iconSize
            result.workshopIconSize = workshopIconSize
            result.edgeFlipDelay = edgeFlipDelay
            result.reduceMotion = reduceMotion
            guard result == result.clamped() else {
                throw Failure(L10n.text("В профиле недопустимые размеры или настройки сетки.",
                                        "The profile contains invalid grid dimensions or settings."))
            }
            return result
        }
    }

    private static func validID(_ value: String) -> Bool {
        (1...255).contains(value.utf8.count) && value.first != "." && value.last != "."
            && !value.contains("..") && value.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0)
                    || (48...57).contains($0) || $0 == 45 || $0 == 46
            }
    }

    private static func checkName(_ name: String?) throws {
        guard let name else { return }
        guard name.utf8.count <= 512,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.contains("/"), !name.contains("\\") else {
            throw Failure(L10n.text("Проверь названия страниц и папок. Убери пути и управляющие символы.",
                                    "Check page and folder names. Remove file paths and control characters."))
        }
    }

    private struct Catalog {
        var paths: [String] = []
        var byID: [String: String] = [:]
        var byPath: [String: String] = [:]

        init(_ apps: [AppItem]) {
            let shelf = Set(apps.filter(\.isDev).map(\.path))
            let regular = apps.filter { !$0.path.isEmpty && !shelf.contains($0.path) }
            let byLocation = Dictionary(grouping: regular, by: \.path)
            var seen = Set<String>()
            for app in regular where seen.insert(app.path).inserted { paths.append(app.path) }
            var candidates = [String: [String]]()
            for app in regular {
                guard let id = app.bundleID, validID(id) else { continue }
                candidates[id.lowercased(), default: []].append(app.path)
            }
            for (id, matches) in candidates {
                guard matches.count == 1, let path = matches.first, byLocation[path]?.count == 1 else { continue }
                byID[id] = path
                byPath[path] = id
            }
        }
    }

    public static func export(state: SetkaState, apps: [AppItem]) throws -> Data {
        let catalog = Catalog(apps)
        var used = Set<String>()
        func convert(_ node: GridNode, depth: Int) throws -> Entry? {
            switch node {
            case .app(let path):
                guard let id = catalog.byPath[path], used.insert(id).inserted else { return nil }
                return Entry(bundleID: id)
            case .group(let group):
                guard depth < 2 else {
                    throw Failure(L10n.text("Поддерживаются только два уровня папок.",
                                            "Folders can be nested only two levels deep."))
                }
                let children = try group.children.compactMap { try convert($0, depth: depth + 1) }
                guard !children.isEmpty else { return nil }
                try checkName(group.name)
                return Entry(name: group.name, children: children)
            }
        }

        var settings = try Preferences(state.settings).applying(to: state.settings)
        var pages = [Sheet]()
        var home = 0
        for (index, page) in state.layout.pages.enumerated() {
            let nodes = try page.nodes.compactMap { try convert($0, depth: 0) }
            guard !nodes.isEmpty || (page.nodes.isEmpty && page.name != nil) else { continue }
            try checkName(page.name)
            if index == settings.homePage { home = pages.count }
            let capacity = settings.columns * settings.rows
            for start in stride(from: 0, to: max(nodes.count, 1), by: capacity) {
                pages.append(Sheet(name: start == 0 ? page.name : nil,
                                   nodes: Array(nodes.dropFirst(start).prefix(capacity))))
            }
        }
        guard !used.isEmpty else {
            throw Failure(L10n.text("Нет приложений с однозначным идентификатором для переноса.",
                                    "No apps have a unique identifier for this transfer."))
        }
        guard pages.count <= 1024 else {
            throw Failure(L10n.text("В профиле слишком много страниц.",
                                    "The profile contains too many pages."))
        }
        settings.homePage = home
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Document(settings: Preferences(settings), pages: pages))
        _ = try fieldCount(data)
        return data
    }

    // Bound recursive decoding up front. The deepest valid object is an app
    // inside two folders. Count object fields outside strings, including repeats.
    private static func fieldCount(_ data: Data) throws -> Int {
        guard data.count <= maximumBytes else {
            throw Failure(L10n.text("Размер профиля превышает 1 МБ.", "The profile exceeds the 1 MB limit."))
        }
        var depth = 0, objects = 0, fields = 0
        var inString = false, escaped = false
        for byte in data {
            if escaped { escaped = false; continue }
            if byte == 92 && inString { escaped = true; continue }
            if byte == 34 { inString.toggle(); continue }
            guard !inString else { continue }
            switch byte {
            case 123, 91:
                depth += 1
                if byte == 123 { objects += 1 }
                guard depth <= 9 && objects <= 12_000 else {
                    throw Failure(L10n.text("Слишком много элементов или уровней вложенности в профиле.",
                                            "The profile contains too many items or levels of nesting."))
                }
            case 125, 93: depth -= 1
            case 58: fields += 1
            case 0: throw Failure(L10n.text("Профиль должен быть в кодировке UTF-8.",
                                            "The profile must use UTF-8 encoding."))
            default: break
            }
        }
        return fields
    }

    public static func preview(data: Data, current: SetkaState, apps: [AppItem]) throws -> PortableImport {
        let count = try fieldCount(data)
        guard let document = try? JSONDecoder().decode(Document.self, from: data),
              document.format == "ru.setka.portable", document.version == 1 else {
            throw Failure(L10n.text("Файл повреждён или версия профиля Сетки не поддерживается.",
                                    "The file is damaged or Setka doesn’t support this profile version."))
        }
        // Every encoded field must come from the input. Synthesized Codable
        // omits unknown, duplicate and null fields. Reject any such loss.
        guard try fieldCount(JSONEncoder().encode(document)) == count else {
            throw Failure(L10n.text("В профиле есть неизвестные, повторяющиеся или пустые поля.",
                                    "The profile contains unknown, duplicate, or empty fields."))
        }
        var settings = try document.settings.applying(to: current.settings)
        guard document.pages.count <= 1024, document.pages.indices.contains(settings.homePage) else {
            throw Failure(L10n.text("Проверь количество страниц и номер главной страницы.",
                                    "Check the page count and the home page number."))
        }
        let capacity = settings.columns * settings.rows
        let catalog = Catalog(apps)
        var ids = Set<String>(), matched = Set<String>()
        var pages = [Page]()
        var home = 0

        // Collect accepted local paths first, so that untouched local folders
        // retain their original identities even across repeated imports.
        func validate(_ entry: Entry, depth: Int) throws {
            if let id = entry.bundleID {
                guard entry.name == nil, entry.children == nil, validID(id),
                      ids.insert(id.lowercased()).inserted else {
                    throw Failure(L10n.text("Неверный или повторяющийся идентификатор приложения в профиле.",
                                            "The profile contains an invalid or duplicate app identifier."))
                }
                if let path = catalog.byID[id.lowercased()] { matched.insert(path) }
            } else {
                guard depth < 2, let name = entry.name, let children = entry.children, !children.isEmpty else {
                    throw Failure(L10n.text("Проверь содержимое и вложенность папок в профиле.",
                                            "Check the contents and nesting of folders in the profile."))
                }
                try checkName(name)
                for child in children { try validate(child, depth: depth + 1) }
            }
        }
        for page in document.pages {
            try checkName(page.name)
            guard page.nodes.count <= capacity, !page.nodes.isEmpty || page.name != nil else {
                throw Failure(L10n.text("Содержимое страницы не соответствует размерам сетки.",
                                        "The page contents don’t fit the grid."))
            }
            for entry in page.nodes { try validate(entry, depth: 0) }
        }
        guard !matched.isEmpty else {
            throw Failure(L10n.text("На этом Mac нет однозначных совпадений с профилем. Раскладка сохранена.",
                                    "Setka couldn’t find any exact matches on this Mac. Your layout is unchanged."))
        }

        var remaining = Set(catalog.paths).subtracting(matched)
        var groupIDs = Set<String>()
        func retain(_ node: GridNode) -> GridNode? {
            switch node {
            case .app(let path):
                return remaining.remove(path) == nil ? nil : node
            case .group(var group):
                group.children = group.children.compactMap(retain)
                guard !group.children.isEmpty else { return nil }
                groupIDs.insert(group.id)
                return .group(group)
            }
        }
        var local = [Page]()
        let incomingNames = Set(document.pages.compactMap(\.name))
        for page in current.layout.pages {
            if page.nodes.isEmpty, let name = page.name, !incomingNames.contains(name) {
                local.append(page)
                continue
            }
            let nodes = page.nodes.compactMap(retain)
            for start in stride(from: 0, to: nodes.count, by: capacity) {
                local.append(Page(name: start == 0 ? page.name : nil,
                                  nodes: Array(nodes.dropFirst(start).prefix(capacity))))
            }
        }

        var serial = 0
        func resolve(_ entry: Entry) -> GridNode? {
            if let id = entry.bundleID, let path = catalog.byID[id.lowercased()] {
                return .app(path: path)
            }
            guard let name = entry.name, let children = entry.children?.compactMap(resolve),
                  !children.isEmpty else { return nil }
            repeat { serial += 1 } while !groupIDs.insert("portable-\(serial)").inserted
            return .group(GroupNode(id: "portable-\(serial)", name: name, children: children))
        }
        for (index, sheet) in document.pages.enumerated() {
            let nodes = sheet.nodes.compactMap(resolve)
            guard !nodes.isEmpty || sheet.nodes.isEmpty else { continue }
            if index == settings.homePage { home = pages.count }
            pages.append(Page(name: sheet.name, nodes: nodes))
        }
        settings.homePage = home
        pages += local
        let newPaths = catalog.paths.filter { remaining.contains($0) }
        if !newPaths.isEmpty {
            pages += LayoutMerger.initialLayout(appPaths: newPaths, itemsPerPage: capacity).pages
        }
        let state = SetkaState(layout: Layout(pages: pages), settings: settings)
        return PortableImport(state: state, matched: matched.count,
                              missing: ids.count - matched.count, added: catalog.paths.count - matched.count)
    }
}
