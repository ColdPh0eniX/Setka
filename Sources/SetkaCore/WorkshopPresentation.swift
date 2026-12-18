import Foundation

public enum WorkshopStage: String, CaseIterable, Codable, Sendable {
    case dev, alpha, beta, rc, release
    public init?(manifestValue: String) {
        let normalized: String
        switch manifestValue {
        case "pre-alpha", "development": normalized = "dev"
        case "production": normalized = "release"
        default: normalized = manifestValue
        }
        self.init(rawValue: normalized)
    }
    public var title: String {
        switch self {
        case .dev: "Разработка"
        case .alpha: "Альфа"
        case .beta: "Бета"
        case .rc: "RC"
        case .release: "Релиз"
        }
    }
}

/// Presentation filtering never deletes entries or assumes bundleID identifies a family.
public enum WorkshopPresentation {
    public static func family(of item: AppItem) -> String {
        item.appID.map { "app:\($0)" } ?? "path:\(item.path)"
    }
    /// Dictionary iteration order changes on a rescan. Keep equally named releases stable.
    public static func orderedBefore(_ lhs: AppItem, _ rhs: AppItem) -> Bool {
        let names = lhs.name.localizedStandardCompare(rhs.name)
        if names != .orderedSame { return names == .orderedAscending }
        let left = family(of: lhs), right = family(of: rhs)
        if left != right { return left < right }
        let l = priority(lhs.stage), r = priority(rhs.stage)
        return l == r ? lhs.path < rhs.path : l < r
    }

    private static func priority(_ value: String?) -> Int {
        switch value.flatMap(WorkshopStage.init(manifestValue:)) {
        case .release: 0
        case .rc: 1
        case .beta: 2
        case .alpha: 3
        case .dev: 4
        case nil: 5
        }
    }

    public static func visible(_ items: [AppItem], expanded: Bool, limit: Int = 3) -> [AppItem] {
        let unique = items.reduce(into: [AppItem]()) { result, item in
            if !result.contains(where: { $0.path == item.path }) { result.append(item) }
        }
        guard !expanded else { return unique }
        let families = Dictionary(grouping: unique, by: family(of:))
        let selected = Set(families.values.flatMap { members in
            members.sorted { lhs, rhs in
                let l = priority(lhs.stage)
                let r = priority(rhs.stage)
                if l != r { return l < r }
                let names = lhs.name.localizedStandardCompare(rhs.name)
                return names == .orderedSame ? lhs.path < rhs.path : names == .orderedAscending
            }.prefix(max(limit, 1)).map(\.path)
        })
        return unique.filter { selected.contains($0.path) }
    }
}
