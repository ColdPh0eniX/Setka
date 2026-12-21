import Foundation

/// There is deliberately no IPC operation to change a trusted directory,
/// replace a profile or confirm an import.
public enum IPCStorageAction: String, Codable, Sendable {
    case status, open, export, preview

    public var needsReason: Bool { self == .open || self == .export }
}

public struct IPCStorageRequest: Codable, Equatable, Sendable {
    public let action: IPCStorageAction
    public let name: String?

    /// One basename in the local Transfers folder. The I/O layer must check
    /// ownership, file type and links separately, including the parent directory.
    public static func validName(_ name: String) -> Bool {
        guard name.hasSuffix(".json"), (6...105).contains(name.utf8.count),
              !name.hasPrefix("--") else { return false }
        return name.utf8.dropLast(5).allSatisfy {
            (65...90).contains($0) || (97...122).contains($0)
                || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    public init(action: IPCStorageAction, name: String? = nil) throws {
        if action == .preview {
            guard let name, Self.validName(name) else { throw IPCRequest.UnknownArgument() }
        } else if name != nil {
            throw IPCRequest.UnknownArgument()
        }
        self.action = action
        self.name = name
    }

    public init(from decoder: Decoder) throws {
        var fields = try [String: String](from: decoder)
        guard let raw = fields.removeValue(forKey: "action"),
              let action = IPCStorageAction(rawValue: raw) else { throw IPCRequest.UnknownArgument() }
        let name = fields.removeValue(forKey: "name")
        guard fields.isEmpty else { throw IPCRequest.UnknownArgument() }
        try self.init(action: action, name: name)
    }
}

public enum StorageArguments {
    public static var usage: String {
        L10n.text("""
        setka-cli storage status
        setka-cli storage open --reason "зачем"
        setka-cli storage export --reason "зачем"
        setka-cli storage preview --name Setka.json

        status показывает папки и доступные команды. Остальные команды требуют
        включённого режима «Лана за пультом». Для open и export укажи причину
        до 200 знаков. open запрашивает «Хранение данных» только в уже видимой
        Сетке, когда нет открытого редактора или диалога.

        export создаёт новый JSON в папке Transfers внутри storageHome и возвращает
        exportedPath. Если ответ потерялся, проверь эту папку до повтора.
        preview сверяет файл из Transfers с приложениями этого Mac без изменений.
        Укажи только имя из 1…100 латинских букв, цифр, дефисов или подчёркиваний
        и расширение .json. Имя не может начинаться с двух дефисов.
        matched, missing и added показывают число совпадений, отсутствующих
        приложений и сохранённых местных приложений соответственно.
        Папки выбирает и импорт подтверждает человек в «Хранении данных».
        """, """
        setka-cli storage status
        setka-cli storage open --reason "why"
        setka-cli storage export --reason "why"
        setka-cli storage preview --name Setka.json

        Use status to check folders and available actions. Other commands require
        “Lana in Control”. For open and export, give a reason of up to 200 characters.
        The open command shows Data Storage only when Setka is visible and no
        editor or dialog is open.

        Each export creates a new JSON file in the Transfers folder under storageHome
        and returns exportedPath. If the connection drops, check that folder first.
        Use preview to compare the file with the apps on this Mac without importing.
        Specify only the file name. Use 1 to 100 ASCII letters, digits, hyphens or
        underscores followed by .json. The name cannot start with two hyphens.
        The matched, missing and added counts show matches, missing apps and local
        apps kept separately. The owner chooses folders and confirms imports in
        Data Storage.
        """)
    }

    public static func request(_ arguments: [String]) throws -> IPCRequest {
        guard let first = arguments.first, let action = IPCStorageAction(rawValue: first)
        else { throw IPCRequest.UnknownArgument() }
        var name: String?
        var reason: String?
        switch action {
        case .status:
            guard arguments.count == 1 else { throw IPCRequest.UnknownArgument() }
        case .preview:
            guard arguments.count == 3, arguments[1] == "--name" else { throw IPCRequest.UnknownArgument() }
            name = arguments[2]
        case .open, .export:
            guard arguments.count == 3, arguments[1] == "--reason", !arguments[2].hasPrefix("--"),
                  ReasonGate.refusal(actor: .agent, reason: arguments[2]) == nil,
                  let explanation = ReasonGate.sanitized(arguments[2]) else { throw IPCRequest.UnknownArgument() }
            reason = explanation
        }
        return IPCRequest(command: .storage, reason: reason,
                          storage: try IPCStorageRequest(action: action, name: name))
    }
}

/// No profile contents, raw file errors or import tokens are sent to the peer.
public struct IPCStorageReceipt: Codable, Equatable, Sendable {
    public let action: IPCStorageAction
    public let storageHome: String
    public let storageDirectory: String?
    public let workshopLocation: String?
    public let storageError: Bool
    public let workshopLocationError: Bool
    public let canOpen: Bool
    public let canExport: Bool
    public let canPreview: Bool
    public let accessRefusal: IPCRefusal?
    public let exportedPath: String?
    public let matched: Int?
    public let missing: Int?
    public let added: Int?
    public let refusal: IPCRefusal?
    public let ok: Bool

    public init(action: IPCStorageAction, storageHome: String, storageDirectory: String?,
                workshopLocation: String?, storageError: Bool, workshopLocationError: Bool,
                canOpen: Bool, canTransfer: Bool, accessRefusal: IPCRefusal?,
                exportedPath: String?, preview: (matched: Int, missing: Int, added: Int)?,
                refusal: IPCRefusal?) {
        self.action = action
        self.storageHome = storageHome
        self.storageDirectory = storageDirectory
        self.workshopLocation = workshopLocation
        self.storageError = storageError
        self.workshopLocationError = workshopLocationError
        self.canOpen = canOpen
        self.canExport = canTransfer
        self.canPreview = canTransfer
        self.accessRefusal = accessRefusal
        self.exportedPath = exportedPath
        matched = preview?.matched
        missing = preview?.missing
        added = preview?.added
        self.refusal = refusal
        ok = refusal == nil
    }
}
