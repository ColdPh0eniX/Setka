import Foundation

/// A receipt from the loaded shelf snapshot, not proof of rendering or launch.
public struct IPCWorkshopCardStatus: Codable, Sendable, Equatable {
    public let path: String
    public let loaded: Bool
    public let workshopEnabled: Bool
    public let name: String?
    public let appID: String?
    public let stage: String?
    public let version: String?
    public let familyID: String?
    /// Selection before the visibility switch. Never implies rendering or launch.
    public let selectedForShelf: Bool?
}

public enum WorkshopCardQuery {
    /// Never probe a target supplied by an IPC caller. For a custom web root
    /// read only the local permission record, without examining the project.
    public static func accepts(path: String) -> Bool {
        accepts(path: path, location: .standard)
    }

    static func accepts(path: String, location: WorkshopLocation) -> Bool {
        if acceptsApplication(path: path) || HTMLPreview.project(for: path, under: HTMLPreview.root) != nil {
            return true
        }
        guard path.utf8.count <= 4096, path.hasSuffix("/index.html"),
              let selection = try? location.stored() else { return false }
        return HTMLPreview.project(for: path, under: selection.root) != nil
    }

    /// Keep application bindings limited to the original bundle grammar.
    static func acceptsApplication(path: String) -> Bool {
        guard path.hasPrefix("/"), path.utf8.count <= 4096,
              path.lowercased().hasSuffix(".app"),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        let parts = path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        return parts.count > 1 && parts.dropFirst().allSatisfy {
            !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8)
        }
    }

    /// Exactly one caller-supplied key; no directory/manifest scan or enumeration.
    public static func lookup(path: String, in items: [AppItem], workshopEnabled: Bool) -> IPCWorkshopCardStatus {
        let item = items.first { $0.isDev && $0.path == path }
        let selected = item.map { card in
            WorkshopPresentation.visible(items.filter(\.isDev)).contains { $0.path == card.path }
        }
        return IPCWorkshopCardStatus(path: path, loaded: item != nil, workshopEnabled: workshopEnabled,
            name: item?.name, appID: item?.appID, stage: item?.stage, version: item?.version,
            familyID: item?.familyID, selectedForShelf: selected)
    }
}

/// Strict status-only argument grammar, shared with tests before any IPC setup.
public enum StatusArguments {
    public enum Invalid: Error { case arguments }
    public static func path(in arguments: [String]) throws -> String? {
        if arguments.isEmpty { return nil }
        guard arguments.count == 2, arguments[0] == "--path",
              WorkshopCardQuery.accepts(path: arguments[1]) else { throw Invalid.arguments }
        return arguments[1]
    }
}
