import Foundation

/// A read-only preview has its own action. Omitting a flag can never save it.
public enum IPCThemeAction: String, Codable, Sendable {
    case status, preview, apply, reset

    public var writes: Bool { self == .apply || self == .reset }
}

/// Theme arguments are strings on the wire, just as on the command line.
/// Decode the closed set of options here, including for non-CLI clients.
public struct IPCThemeRequest: Codable, Equatable, Sendable {
    public let action: IPCThemeAction
    private let options: [String: String]

    fileprivate init(action: IPCThemeAction, options: [String: String]) throws {
        switch action {
        case .status:
            guard options.isEmpty else { throw IPCRequest.UnknownArgument() }
        case .preview, .apply:
            guard !options.isEmpty else { throw IPCRequest.UnknownArgument() }
        case .reset:
            guard options.keys.allSatisfy({ $0 == "base" }) else { throw IPCRequest.UnknownArgument() }
        }
        for (key, value) in options {
            switch key {
            case "base":
                guard Settings.Appearance(rawValue: value) != nil else { throw IPCRequest.UnknownArgument() }
            case "shadow":
                guard value.utf8.count <= 3, value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let n = Int(value), (0...100).contains(n) else { throw IPCRequest.UnknownArgument() }
            case "background", "surface", "text", "accent":
                guard value.utf8.count == 7, value.first == "#",
                      value.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
                    throw IPCRequest.UnknownArgument()
                }
            default:
                throw IPCRequest.UnknownArgument()
            }
        }
        self.action = action
        self.options = options
    }

    public init(from decoder: Decoder) throws {
        var fields = try [String: String](from: decoder)
        guard let raw = fields.removeValue(forKey: "action"),
              let action = IPCThemeAction(rawValue: raw) else { throw IPCRequest.UnknownArgument() }
        try self.init(action: action, options: fields)
    }

    public func encode(to encoder: Encoder) throws {
        var fields = options
        fields["action"] = action.rawValue
        try fields.encode(to: encoder)
    }

    /// Build a value from the saved settings, never from a pending UI draft.
    /// Without --base, apply only the requested fields. With --base, start fresh.
    public func proposal(for settings: Settings) -> Settings? {
        guard action != .status else { return nil }
        var result = settings
        if let base = options["base"].flatMap(Settings.Appearance.init(rawValue:)) {
            result.appearance = base
            result.customTheme = nil
        }
        if action == .reset {
            result.customTheme = nil
            return result
        }
        var style = result.themeStyle
        style.background = options["background"] ?? style.background
        style.surface = options["surface"] ?? style.surface
        style.accent = options["accent"] ?? style.accent
        style.text = options["text"] ?? style.text
        style.shadow = options["shadow"].flatMap(Int.init) ?? style.shadow
        let normalized = style.normalized
        result.customTheme = normalized == .preset(result.appearance) ? nil : normalized
        return result
    }
}

public enum ThemeArguments {
    public static var usage: String {
        L10n.text("""
        setka theme status
        setka theme preview [параметры]
        setka theme apply [параметры] --reason "зачем"
        setka theme reset [--base graphite|orchestra] --reason "зачем"

        Для preview и apply нужен хотя бы один параметр
          --base graphite|orchestra   начать с заводской темы
          --background '#RRGGBB'      тёмный фон
          --surface '#RRGGBB'         тёмная панель
          --text '#RRGGBB'            светлый текст
          --accent '#RRGGBB'          светлый акцент
          --shadow 0..100             интенсивность теней

        Без --base остальные цвета и тени сохраняются. reset возвращает заводские
        значения. preview рассчитывает результат от сохранённой темы, без записи
        и показа окна. Для apply и reset включи «Лана за пультом» в настройках,
        закрой панель и укажи причину до 200 знаков. После сбоя проверь theme status.
        """, """
        setka theme status
        setka theme preview [options]
        setka theme apply [options] --reason "why"
        setka theme reset [--base graphite|orchestra] --reason "why"

        For preview and apply, specify at least one option
          --base graphite|orchestra   start from a built-in theme
          --background '#RRGGBB'      dark background
          --surface '#RRGGBB'         dark panel
          --text '#RRGGBB'            light text
          --accent '#RRGGBB'          light accent
          --shadow 0..100             shadow intensity

        Without --base, unspecified colors and shadows stay the same. Use reset
        to restore the built-in palette. Preview uses the saved theme without
        writing changes or opening a window. To apply or reset, turn on
        “Lana in Control” in Settings, close the panel and give a reason of up to
        200 characters. If the connection drops, check theme status before retrying.
        """)
    }

    public static func request(_ arguments: [String]) throws -> IPCRequest {
        guard let verb = arguments.first, let action = IPCThemeAction(rawValue: verb),
              arguments.count % 2 == 1 else { throw IPCRequest.UnknownArgument() }
        var options: [String: String] = [:]
        for index in stride(from: 1, to: arguments.count, by: 2) {
            let option = arguments[index], value = arguments[index + 1]
            let key = String(option.dropFirst(2))
            guard option.hasPrefix("--"), !value.hasPrefix("--"), options[key] == nil else {
                throw IPCRequest.UnknownArgument()
            }
            options[key] = value
        }
        let reason = options.removeValue(forKey: "reason")
        guard action.writes == (reason != nil),
              !action.writes || (ReasonGate.refusal(actor: .agent, reason: reason) == nil
                && ReasonGate.sanitized(reason) != nil) else { throw IPCRequest.UnknownArgument() }
        let request = try IPCThemeRequest(action: action, options: options)
        return IPCRequest(command: .theme, reason: ReasonGate.sanitized(reason), theme: request)
    }
}

/// Do not expose wallpaper paths, app lists or other settings on this route.
public struct IPCThemeSnapshot: Codable, Equatable, Sendable {
    public let base: Settings.Appearance
    public let custom: Bool
    public let palette: ThemeStyle

    init(_ settings: Settings) {
        base = settings.appearance
        custom = settings.customTheme != nil
        palette = settings.themeStyle
    }
}

public struct IPCThemeReceipt: Codable, Equatable, Sendable {
    public let ok: Bool
    public let action: IPCThemeAction
    public let current: IPCThemeSnapshot
    public let proposed: IPCThemeSnapshot?
    public let canChange: Bool
    public let accessRefusal: IPCRefusal?
    public let wouldChange: Bool
    public let changed: Bool
    public let refusal: IPCRefusal?
    public let validationError: String?
    public let presets: [String: ThemeStyle]?
    public let help: String?

    public init(action: IPCThemeAction, before: Settings, after: Settings, proposal: Settings?,
                accessRefusal: IPCRefusal?, refusal: IPCRefusal?, validationError: String?) {
        self.action = action
        current = IPCThemeSnapshot(after)
        self.accessRefusal = accessRefusal
        canChange = accessRefusal == nil
        self.refusal = refusal
        self.validationError = validationError
        ok = refusal == nil
        proposed = proposal.map(IPCThemeSnapshot.init)
        wouldChange = ok && (proposal.map { $0 != before } ?? false)
        // The journal can fail after persistence. Report the actual change too.
        changed = before != after
        presets = action == .status ? Dictionary(uniqueKeysWithValues:
            Settings.Appearance.allCases.map { ($0.rawValue, ThemeStyle.preset($0)) }) : nil
        help = action == .status ? ThemeArguments.usage : nil
    }
}
