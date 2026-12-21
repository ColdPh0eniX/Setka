import Foundation

/// Узел сетки: приложение или группа.
public enum GridNode: Hashable, Identifiable, Sendable {
    case app(path: String)
    case group(GroupNode)

    public var id: String {
        switch self {
        case .app(let path): return "app:\(path)"
        case .group(let group): return "group:\(group.id)"
        }
    }
}

/// Группа (папка): содержит приложения и, не глубже одного уровня, другие группы.
public struct GroupNode: Hashable, Sendable {
    public var id: String
    public var name: String
    /// Содержимое в порядке отображения: приложения и вложенные группы.
    public var children: [GridNode]

    public init(id: String = UUID().uuidString, name: String, children: [GridNode]) {
        self.id = id
        self.name = name
        self.children = children
    }

    /// Совместимость: группа из плоского списка путей.
    public init(id: String = UUID().uuidString, name: String, items: [String]) {
        self.init(id: id, name: name, children: items.map { GridNode.app(path: $0) })
    }

    /// Прямые приложения (без вложенных групп).
    public var items: [String] {
        children.compactMap { if case .app(let path) = $0 { path } else { nil } }
    }

    /// Все пути приложений, включая вложенные группы.
    public var allAppPaths: [String] {
        children.flatMap { node -> [String] in
            switch node {
            case .app(let path): return [path]
            case .group(let group): return group.allAppPaths
            }
        }
    }

    /// Есть ли вложенные группы.
    public var hasSubgroups: Bool {
        children.contains { if case .group = $0 { true } else { false } }
    }
}

// Кодирование: новый формат {id, name, children:[узлы]}; читается и старый
// {id, name, items:[пути]} — для миграции существующих layout.json.
extension GroupNode: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, children, items }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        let name = try container.decode(String.self, forKey: .name)
        if let children = try container.decodeIfPresent([GridNode].self, forKey: .children) {
            self.init(id: id, name: name, children: children)
        } else {
            let items = try container.decodeIfPresent([String].self, forKey: .items) ?? []
            self.init(id: id, name: name, items: items)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(children, forKey: .children)
    }
}

/// Страница сетки.
public struct Page: Hashable, Codable, Sendable {
    public var name: String?
    public var nodes: [GridNode]

    public init(name: String? = nil, nodes: [GridNode] = []) {
        self.name = name
        self.nodes = nodes
    }
}

/// Полная раскладка: страницы с узлами.
public struct Layout: Hashable, Codable, Sendable {
    public var pages: [Page]

    public init(pages: [Page] = []) {
        self.pages = pages
    }

    /// Все пути приложений, встречающиеся в раскладке (включая вложенные группы).
    public var allAppPaths: Set<String> {
        var result = Set<String>()
        for page in pages {
            for node in page.nodes {
                switch node {
                case .app(let path): result.insert(path)
                case .group(let group): result.formUnion(group.allAppPaths)
                }
            }
        }
        return result
    }
}

// GridNode кодируется с дискриминатором type:
// {"type":"app","path":...} | {"type":"group","id":...,"name":...,"children":[...]}
extension GridNode: Codable {
    private enum CodingKeys: String, CodingKey { case type, path }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "app":
            self = .app(path: try container.decode(String.self, forKey: .path))
        case "group":
            self = .group(try GroupNode(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container,
                debugDescription: L10n.text("Неизвестный тип узла: \(type)", "Unknown node type: \(type)")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .app(let path):
            try container.encode("app", forKey: .type)
            try container.encode(path, forKey: .path)
        case .group(let group):
            try container.encode("group", forKey: .type)
            try group.encode(to: encoder)
        }
    }
}
