import Foundation

/// A preview is an explicit wire action. No missing field can promote it to a write.
public enum IPCLanguageRequest: Codable, Equatable, Sendable {
    case status
    case preview(InterfaceLanguage)
    case set(InterfaceLanguage)

    public enum Action: String, Codable, Sendable { case status, preview, set }

    public var action: Action {
        switch self {
        case .status: .status
        case .preview: .preview
        case .set: .set
        }
    }

    public var target: InterfaceLanguage? {
        switch self {
        case .status: nil
        case .preview(let choice), .set(let choice): choice
        }
    }

    public init(from decoder: Decoder) throws {
        let fields = try [String: String](from: decoder)
        guard let verb = fields["action"], let action = Action(rawValue: verb) else {
            throw IPCRequest.UnknownArgument()
        }
        if action == .status {
            guard fields.count == 1 else { throw IPCRequest.UnknownArgument() }
            self = .status
        } else {
            guard fields.count == 2, let value = fields["target"],
                  let target = InterfaceLanguage(rawValue: value) else {
                throw IPCRequest.UnknownArgument()
            }
            self = action == .preview ? .preview(target) : .set(target)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var fields = ["action": action.rawValue]
        fields["target"] = target?.rawValue
        try fields.encode(to: encoder)
    }
}

/// Report the stored choice and its effective language separately. A failed
/// journal write after persistence must not be reported as a successful retry.
public struct IPCLanguageReceipt: Codable, Equatable, Sendable {
    public let ok: Bool
    public let action: IPCLanguageRequest.Action
    public let language: InterfaceLanguage
    public let resolved: InterfaceLanguage
    public let target: InterfaceLanguage?
    public let canChange: Bool
    public let dryRun: Bool
    public let wouldChange: Bool
    public let changed: Bool
    public let refusal: IPCRefusal?

    public init(request: IPCLanguageRequest, before: InterfaceLanguage, after: InterfaceLanguage,
                accessRefusal: IPCRefusal?, operationRefusal: IPCRefusal?) {
        action = request.action
        language = after
        resolved = after.resolved
        target = request.target
        canChange = accessRefusal == nil
        dryRun = action == .preview
        refusal = operationRefusal ?? accessRefusal
        ok = action == .status || refusal == nil
        wouldChange = ok && (request.target.map { $0 != before } ?? false)
        changed = before != after
    }
}

public enum LanguageArguments {
    public static var usage: String {
        L10n.text("""
        setka-cli language status
        setka-cli language set system|ru|en --reason "зачем" [--dry-run]

        Сетка должна быть запущена. status показывает выбор (language),
        фактический язык (resolved) и доступ агента (canChange).
        system использует язык Mac, ru выбирает русский, en английский.
        Для set включи «Лана за пультом» и укажи причину до 200 знаков.
        Сначала проверь изменение с --dry-run. Для применения убери этот флаг.
        При обрыве связи проверь language status перед повтором.
        """, """
        setka-cli language status
        setka-cli language set system|ru|en --reason "why" [--dry-run]

        Setka must be running. Use status to see the saved choice (language),
        current display language (resolved) and agent access (canChange).
        Use system to follow your Mac, ru for Russian or en for English.
        To make a change, enable “Lana in Control” and give a reason of up to
        200 characters. Preview with --dry-run, then omit that flag to apply.
        If the connection drops, check language status before retrying.
        """)
    }

    public static func request(_ arguments: [String]) throws -> IPCRequest {
        if arguments == ["status"] { return IPCRequest(command: .language, language: .status) }
        guard arguments.count >= 4, arguments[0] == "set",
              let language = InterfaceLanguage(rawValue: arguments[1]) else {
            throw IPCRequest.UnknownArgument()
        }
        var flags = arguments.dropFirst(2)
        let preview = flags.first == "--dry-run" || flags.last == "--dry-run"
        if flags.first == "--dry-run" { flags = flags.dropFirst() }
        else if flags.last == "--dry-run" { flags = flags.dropLast() }
        guard flags.count == 2, flags.first == "--reason", let text = flags.last,
              ReasonGate.refusal(actor: .agent, reason: text) == nil,
              let reason = ReasonGate.sanitized(text), !reason.hasPrefix("--") else {
            throw IPCRequest.UnknownArgument()
        }
        return IPCRequest(command: .language, reason: reason,
                          language: preview ? .preview(language) : .set(language))
    }
}
