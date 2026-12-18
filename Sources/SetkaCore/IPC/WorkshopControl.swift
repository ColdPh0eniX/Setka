import Foundation

/// A preview is a separate wire operation. Dropping an optional flag cannot
/// accidentally turn a preview into a settings change.
public enum IPCWorkshopAction: String, Codable, Sendable {
    case status, on, off
    case previewOn = "preview-on"
    case previewOff = "preview-off"

    public var target: Bool? {
        switch self {
        case .status: nil
        case .on, .previewOn: true
        case .off, .previewOff: false
        }
    }

    public var dryRun: Bool { self == .previewOn || self == .previewOff }
}

/// Counts the cards selected before the visibility switch. Zero cards is a
/// valid enabled shelf. A successful status can still report a closed gate.
public struct IPCWorkshopReceipt: Codable, Equatable, Sendable {
    public let ok: Bool
    public let action: IPCWorkshopAction
    public let workshopEnabled: Bool
    public let selectedCount: Int
    public let canChange: Bool
    public let dryRun: Bool
    public let wouldChange: Bool
    public let changed: Bool
    public let refusal: IPCRefusal?

    public init(action: IPCWorkshopAction, before: Bool, after: Bool, selectedCount: Int,
                accessRefusal: IPCRefusal?, operationRefusal: IPCRefusal?) {
        self.action = action
        self.workshopEnabled = after
        self.selectedCount = selectedCount
        canChange = accessRefusal == nil
        dryRun = action.dryRun
        refusal = operationRefusal ?? accessRefusal
        ok = action == .status || refusal == nil
        wouldChange = ok && (action.target.map { $0 != before } ?? false)
        // Journal failure can occur after persistence. Report both the actual
        // change and the failed confirmation instead of inviting a blind retry.
        changed = before != after
    }
}

public enum WorkshopArguments {
    public enum Invalid: Error { case arguments }

    public static func request(_ arguments: [String]) throws -> IPCRequest {
        if arguments == ["status"] { return IPCRequest(command: .workshop, workshop: .status) }
        guard let verb = arguments.first, verb == "on" || verb == "off" else { throw Invalid.arguments }
        var flags = Array(arguments.dropFirst())
        let dryRun = flags.contains("--dry-run")
        if dryRun {
            guard flags.first == "--dry-run" || flags.last == "--dry-run" else { throw Invalid.arguments }
            if flags.first == "--dry-run" { flags.removeFirst() } else { flags.removeLast() }
        }
        guard flags.count == 2, flags[0] == "--reason", !flags[1].hasPrefix("--"),
              ReasonGate.refusal(actor: .agent, reason: flags[1]) == nil,
              let reason = ReasonGate.sanitized(flags[1]) else { throw Invalid.arguments }
        let action: IPCWorkshopAction = verb == "on"
            ? (dryRun ? .previewOn : .on) : (dryRun ? .previewOff : .off)
        return IPCRequest(command: .workshop, reason: reason, workshop: action)
    }
}
