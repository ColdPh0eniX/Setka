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
        case .dev, .alpha: L10n.text("Альфа", "Alpha")
        case .beta: L10n.text("Бета", "Beta")
        case .rc: "RC"
        case .release: L10n.text("Релиз", "Release")
        }
    }

    /// Keep the legacy raw value for validation and IPC. Only the shelf groups it with alpha.
    fileprivate var shelfSlot: Self { self == .dev ? .alpha : self }
}

/// Selection affects the shelf only. It never removes cards from the scan or from IPC.
public enum WorkshopPresentation {
    public static let familyLimit = 3

    public static func family(of item: AppItem) -> String {
        if let id = item.familyID ?? item.appID, !id.isEmpty { return "app:\(id)" }
        if let bundle = item.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty {
            return "app:\(bundle)"
        }
        return "path:\(item.path)"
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
        case .beta: 1
        case .alpha: 2
        case .dev: 3
        case .rc: 4
        case nil: 5
        }
    }

    /// One card per shelf slot, preferring explicit alpha over legacy dev.
    /// Keep older unstaged cards within the same cap.
    /// Rank first, then restore the caller's order. No deletion from the loaded snapshot.
    public static func visible(_ items: [AppItem]) -> [AppItem] {
        var seenPaths = Set<String>()
        let unique = items.filter { seenPaths.insert($0.path).inserted }
        var hidden = Set<String>()
        for members in Dictionary(grouping: unique, by: family(of:)).values where members.count > 1 {
            let ranked = members.sorted { lhs, rhs in
                let l = priority(lhs.stage), r = priority(rhs.stage)
                return l == r ? orderedBefore(lhs, rhs) : l < r
            }
            var slots = Set<WorkshopStage>()
            var count = 0
            for item in ranked {
                let stage = item.stage.flatMap(WorkshopStage.init(manifestValue:))
                if count < familyLimit && (stage.map { slots.insert($0.shelfSlot).inserted } ?? true) {
                    count += 1
                } else {
                    hidden.insert(item.path)
                }
            }
        }
        return hidden.isEmpty ? unique : unique.filter { !hidden.contains($0.path) }
    }
}
