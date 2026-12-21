import Foundation

/// Протокол управления Сеткой: одна строка JSON-запроса → одна строка JSON-ответа.
public enum IPCCommand: String, Codable, Sendable, CaseIterable {
    case show
    case hide
    case toggle
    case rescan
    case status
    case workshop
    case theme
    case storage
    case language
    case reloadSettings = "reload-settings"
    case reloadLayout = "reload-layout"
    case page
    /// Откат последней изменяющей операции. Сам изменяющая операция.
    case undo
}

/// Запрос управления. Список аргументов ЗАКРЫТ: дыра живёт в аргументе,
/// поэтому неизвестный ключ отвергается целиком, а не игнорируется молча
/// (синтезированный декодер лишние ключи пропускал).
///
/// Поля актора здесь нет и не будет: кто пришёл — свойство точки входа
/// (`EntryPoint.actorForSocket`), а не тела запроса. `token` — не «кто я»,
/// а предъявление секрета, выданного самой Сеткой.
public struct IPCRequest: Codable, Sendable {
    public let command: IPCCommand
    /// Номер страницы (1-базный) для команды page.
    public let page: Int?
    /// Exact loaded shelf key, only for status; never a file to read.
    public let path: String?
    public let workshop: IPCWorkshopAction?
    public let theme: IPCThemeRequest?
    public let storage: IPCStorageRequest?
    public let language: IPCLanguageRequest?
    /// Токен коннектора (см. ConnectorToken) — только для мозга Ланы.
    public let token: String?
    /// Зачем модель это делает — САМООТЧЁТ, а не факт (до 200 знаков).
    /// Для изменяющих команд от актора, отличного от `человек`, обязателен:
    /// нет — отказ `нужно` (см. `ReasonGate`). Проверить объяснение нечем,
    /// поэтому оно никуда, кроме журнала и подписанной строки в квитанции,
    /// не идёт и ни на что не влияет.
    public let reason: String?
    /// Идентификатор записи журнала для команды undo — чтобы откатить
    /// конкретную операцию, а не «последнюю какую-то».
    public let entry: String?

    public init(command: IPCCommand, page: Int? = nil, token: String? = nil,
                reason: String? = nil, entry: String? = nil, path: String? = nil,
                workshop: IPCWorkshopAction? = nil, theme: IPCThemeRequest? = nil,
                storage: IPCStorageRequest? = nil, language: IPCLanguageRequest? = nil) {
        self.command = command
        self.page = page
        self.path = path
        self.workshop = workshop
        self.theme = theme
        self.storage = storage
        self.language = language
        self.token = token
        self.reason = reason
        self.entry = entry
    }

    /// Проверяет 1-базный номер до вычитания: недоверенный Int.min не должен
    /// приводить к арифметическому переполнению обработчика.
    public static func pageIndex(for page: Int) -> Int? {
        guard page >= 1 else { return nil }
        return page - 1
    }

    /// Запрос нёс ключ вне закрытого списка. Наружу превращается в отказ
    /// `нет_органа` — без указания, какой именно ключ лишний.
    public struct UnknownArgument: Error, Sendable {
        public init() {}
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case command, page, token, reason, entry, path, workshop, theme, storage, language
    }

    /// Ключ произвольного имени — чтобы увидеть всё, что реально прислали.
    private struct AnyCodingKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let everything = try decoder.container(keyedBy: AnyCodingKey.self)
        let allowed = Set(CodingKeys.allCases.map(\.stringValue))
        guard everything.allKeys.allSatisfy({ allowed.contains($0.stringValue) }) else {
            throw UnknownArgument()
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        command = try c.decode(IPCCommand.self, forKey: .command)
        page = try c.decodeIfPresent(Int.self, forKey: .page)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        if path != nil && command != .status { throw UnknownArgument() }
        token = try c.decodeIfPresent(String.self, forKey: .token)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        entry = try c.decodeIfPresent(String.self, forKey: .entry)
        if command == .language {
            guard !c.contains(.page), !c.contains(.entry), !c.contains(.path),
                  let operation = try? c.decode(IPCLanguageRequest.self, forKey: .language),
                  operation != .status || !c.contains(.reason) else { throw UnknownArgument() }
            language = operation
        } else {
            guard !c.contains(.language) else { throw UnknownArgument() }
            language = nil
        }
        if command == .storage {
            guard !c.contains(.page), !c.contains(.entry), !c.contains(.path),
                  let operation = try? c.decode(IPCStorageRequest.self, forKey: .storage),
                  operation.action.needsReason || !c.contains(.reason) else { throw UnknownArgument() }
            storage = operation
        } else {
            guard !c.contains(.storage) else { throw UnknownArgument() }
            storage = nil
        }
        if command == .theme {
            guard !c.contains(.page), !c.contains(.entry), !c.contains(.path),
                  let operation = try? c.decode(IPCThemeRequest.self, forKey: .theme),
                  operation.action.writes || !c.contains(.reason) else { throw UnknownArgument() }
            theme = operation
        } else {
            guard !c.contains(.theme) else { throw UnknownArgument() }
            theme = nil
        }
        if command == .workshop {
            guard !c.contains(.page), !c.contains(.entry), !c.contains(.path),
                  let action = try? c.decode(IPCWorkshopAction.self, forKey: .workshop),
                  action != .status || !c.contains(.reason) else { throw UnknownArgument() }
            workshop = action
        } else {
            guard !c.contains(.workshop) else { throw UnknownArgument() }
            workshop = nil
        }
    }
}

public struct IPCStatus: Codable, Sendable {
    public let visible: Bool
    public let apps: Int
    public let pages: Int
    public let currentPage: Int
    public let version: String

    public init(visible: Bool, apps: Int, pages: Int, currentPage: Int, version: String) {
        self.visible = visible
        self.apps = apps
        self.pages = pages
        self.currentPage = currentPage
        self.version = version
    }
}

/// Закрытый словарь отказов протокола — свободный текст сюда не подставляется.
/// Меняется только вместе с протоколом; подробности (какой файл, какой путь)
/// остаются в NSLog и наружу не идут.
public enum IPCRefusal: String, Codable, Sendable {
    case noPermission = "нет_права"
    case limit = "предел"
    case required = "нужно"
    case expired = "срок"
    case corrupted = "порча"
    case busy = "занято"
    case noAuthority = "нет_органа"
    case timeout = "таймаут"
}

public struct IPCResponse: Codable, Sendable {
    public let ok: Bool
    public let message: String?
    public let status: IPCStatus?
    public let workshopCard: IPCWorkshopCardStatus?
    public let workshop: IPCWorkshopReceipt?
    public let theme: IPCThemeReceipt?
    public let storage: IPCStorageReceipt?
    public let language: IPCLanguageReceipt?
    /// Закрытая причина отказа (см. IPCRefusal). Опционально — старый JSON без
    /// этого поля читается как nil.
    public let refusal: IPCRefusal?

    public init(ok: Bool, message: String? = nil, status: IPCStatus? = nil,
               refusal: IPCRefusal? = nil, workshopCard: IPCWorkshopCardStatus? = nil,
               workshop: IPCWorkshopReceipt? = nil, theme: IPCThemeReceipt? = nil,
               storage: IPCStorageReceipt? = nil, language: IPCLanguageReceipt? = nil) {
        self.ok = ok
        self.message = message
        self.status = status
        self.workshopCard = workshopCard
        self.workshop = workshop
        self.theme = theme
        self.storage = storage
        self.language = language
        self.refusal = refusal
    }

    public static func success(_ message: String? = nil) -> IPCResponse {
        IPCResponse(ok: true, message: message)
    }

    public static func failure(_ message: String) -> IPCResponse {
        IPCResponse(ok: false, message: message)
    }

    /// Отказ по закрытому словарю — без свободного текста в message.
    public static func refused(_ refusal: IPCRefusal) -> IPCResponse {
        IPCResponse(ok: false, refusal: refusal)
    }
}
