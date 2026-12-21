import Foundation

/// Класс риска по словарю протокола.
public enum RiskClass: String, Codable, Sendable {
    case observe = "набл"
    case reversible = "обр"
    case irreversible = "необр"
}

/// Собственное имя операции Сетки.
///
/// Это НЕ команда из запроса и не текст, пришедший снаружи: квитанцию человеку
/// приложение собирает из своих полей (правило 8). Всё, что показывается Антону,
/// выводится из этого перечисления, а не из строки, которую прислала модель.
public enum SetkaOperation: String, Codable, Sendable, CaseIterable {
    case layout = "раскладка"
    case settings = "настройки"
    case rescan = "скан"
    case reloadLayout = "перечитать_раскладку"
    case reloadSettings = "перечитать_настройки"
    case rebuildAlphabetical = "перестроить_по_алфавиту"
    case rebuildByCategories = "перестроить_по_категориям"
    case importProfile = "импорт_профиля"
    case undo = "откат"

    /// Название для квитанции — слова приложения, не модели.
    public var title: String {
        switch self {
        case .layout: return L10n.text("Раскладка изменена", "Layout changed")
        case .settings: return L10n.text("Настройки применены", "Settings applied")
        case .rescan: return L10n.text("Пересканирование приложений", "App scan")
        case .reloadLayout: return L10n.text("Раскладка перечитана с диска", "Layout reloaded")
        case .reloadSettings: return L10n.text("Настройки перечитаны с диска", "Settings reloaded")
        case .rebuildAlphabetical: return L10n.text("Перестройка по алфавиту", "Sort alphabetically")
        case .rebuildByCategories: return L10n.text("Перестройка по категориям", "Group by category")
        case .importProfile: return L10n.text("Профиль импортирован", "Profile imported")
        case .undo: return L10n.text("Откат", "Undo")
        }
    }

    /// Класс риска.
    ///
    /// ОСОБЫЙ СЛУЧАЙ, и его нельзя «оптимизировать» как непоследовательность.
    /// Со снимком и откатом раскладка, настройки, скан и перечитывание стали
    /// честно обратимыми (`обр`) — вернуть их действие теперь есть чем.
    /// А `перестроить_*` остаются `необр` НАВСЕГДА: снимок вернёт раскладку,
    /// но не вернёт годы привычки и вечер, потраченный на расстановку иконок.
    /// Обратимость — про состояние, а не про время человека.
    public var risk: RiskClass {
        switch self {
        case .rebuildAlphabetical, .rebuildByCategories: return .irreversible
        default: return .reversible
        }
    }

    /// Операция доступна только руке Антона — ни агенту, ни Лане, ни в режиме 2.
    /// Следствие `необр` выше: то, что нельзя вернуть по смыслу, требует
    /// решения человека, и отказ здесь — `нужно`, а не `нет_права`.
    public var humanOnly: Bool { self == .importProfile || risk == .irreversible }
}

/// Результат операции: успех либо слово из закрытого словаря отказов.
public enum JournalResult: Sendable, Equatable {
    case success
    case refused(IPCRefusal)

    public static let successWord = "успех"

    public var word: String {
        switch self {
        case .success: return Self.successWord
        case .refused(let refusal): return refusal.rawValue
        }
    }

    /// Для квитанции — снова наши слова, а не чужие.
    public var title: String {
        switch self {
        case .success: return L10n.text("выполнено", "completed")
        case .refused(let refusal): return L10n.text("отказано: \(refusal.rawValue)", "declined: \(refusal.displayReason)")
        }
    }
}

extension JournalResult: Codable {
    public init(from decoder: Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        if word == Self.successWord {
            self = .success
        } else if let refusal = IPCRefusal(rawValue: word) {
            self = .refused(refusal)
        } else {
            throw DecodingError.dataCorruptedError(
                in: try decoder.singleValueContainer(),
                debugDescription: "Результат вне закрытого словаря")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(word)
    }
}

/// Аргументы операции — ЗАКРЫТЫЙ список, и он закрыт типом, а не проверкой.
///
/// Здесь нет и не может быть словаря «что прислали»: именно так в журнал
/// попадает то, чего там быть не должно. Токен коннектора в журнал не
/// записывается никогда — ни целиком, ни частями, ни в составе аргументов:
/// поля для него не существует.
public struct JournalArguments: Codable, Sendable, Equatable {
    /// Номер страницы (команда page).
    public var page: Int?
    /// Идентификатор записи журнала (команда undo).
    public var entry: String?

    public init(page: Int? = nil, entry: String? = nil) {
        self.page = page
        self.entry = entry
    }

    public static let none = JournalArguments()
}

/// Одна строка журнала — один факт. Отказ тоже факт и пишется так же.
public struct JournalEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let time: Date
    public let actor: SetkaActor
    public let operation: SetkaOperation
    public let arguments: JournalArguments
    /// САМООТЧЁТ МОДЕЛИ, а не факт.
    ///
    /// Имя поля выбрано так, чтобы читающий журнал не мог перепутать: это
    /// объяснение, которое дала о себе модель, ему нельзя верить. Проверить
    /// его нечем, но и выбрасывать нельзя — без него непонятно, что модель
    /// думала, будто делает. В интерфейсе показывается отдельной строкой,
    /// приглушённо и с подписью «слова модели».
    public let reasonSelfReported: String?
    public let risk: RiskClass
    /// Идентификатор снимка «до». nil — снимка нет (отказ либо ничего не изменилось),
    /// значит откатывать нечего.
    public let snapshotBefore: String?
    /// Отпечаток состояния «после». По нему откат понимает, не изменилось ли
    /// с тех пор состояние чужой рукой.
    public let stateAfter: String?
    public let result: JournalResult

    private enum CodingKeys: String, CodingKey {
        case id
        case time
        case actor
        case operation
        case arguments
        case reasonSelfReported = "reason_self_reported"
        case risk
        case snapshotBefore = "snapshot_before"
        case stateAfter = "state_after"
        case result
    }

    public init(id: String = UUID().uuidString, time: Date, actor: SetkaActor,
                operation: SetkaOperation, arguments: JournalArguments = .none,
                reasonSelfReported: String?, risk: RiskClass,
                snapshotBefore: String?, stateAfter: String?, result: JournalResult) {
        self.id = id
        self.time = time
        self.actor = actor
        self.operation = operation
        self.arguments = arguments
        self.reasonSelfReported = reasonSelfReported
        self.risk = risk
        self.snapshotBefore = snapshotBefore
        self.stateAfter = stateAfter
        self.result = result
    }

    /// Эту запись можно откатить: она удалась, у неё есть снимок «до»
    /// и отпечаток «после», с которым можно сверить текущее состояние.
    public var isUndoable: Bool {
        result == .success && snapshotBefore != nil && stateAfter != nil
    }
}

/// Append-only журнал `~/Library/Application Support/Setka/journal.jsonl` (0600).
///
/// Пишется на служебной очереди — ответ на команду не ждёт записи.
/// Ротация по размеру: один архивный файл, урок соседнего проекта, где журнал
/// дорос до 36 МБ и стал нечитаемым ни человеком, ни машиной.
public enum Journal {
    /// Подменяются в тестах — боевые файлы они не трогают.
    nonisolated(unsafe) public static var fileURL: URL = SetkaPaths.journalFile
    nonisolated(unsafe) public static var archiveURL: URL = SetkaPaths.journalArchiveFile

    /// 5 МБ — после этого журнал уезжает в архив, и начинается новый.
    public static let rotationLimit = 5 * 1024 * 1024

    /// Сколько байт с хвоста читать, когда нужны последние записи.
    private static let tailWindow = 256 * 1024

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Записать факт. Возвращает идентификатор записи сразу; кодирование,
    /// подсчёт отпечатка состояния «после» и запись на диск уходят на очередь.
    @discardableResult
    public static func record(operation: SetkaOperation, actor: SetkaActor,
                              arguments: JournalArguments = .none,
                              reason: String?, snapshotBefore: String?,
                              stateAfter: SetkaState?, result: JournalResult,
                              at date: Date = Date()) -> String {
        let id = UUID().uuidString
        SetkaAudit.queue.async {
            let entry = JournalEntry(
                id: id, time: date, actor: actor, operation: operation,
                arguments: arguments,
                reasonSelfReported: ReasonGate.sanitized(reason),
                risk: operation.risk,
                snapshotBefore: snapshotBefore,
                stateAfter: stateAfter?.hash,
                result: result
            )
            append(entry)
        }
        return id
    }

    /// Синхронная запись — только для тестов и для мест, где порядок важнее скорости.
    @discardableResult
    public static func recordChecked(operation: SetkaOperation, actor: SetkaActor,
                                     arguments: JournalArguments = .none, reason: String?,
                                     snapshotBefore: String?, stateAfter: SetkaState?,
                                     result: JournalResult) throws -> String {
        let entry = JournalEntry(time: Date(), actor: actor, operation: operation,
            arguments: arguments, reasonSelfReported: ReasonGate.sanitized(reason),
            risk: operation.risk, snapshotBefore: snapshotBefore,
            stateAfter: stateAfter?.hash, result: result)
        try appendChecked(entry)
        return entry.id
    }

    public static func appendChecked(_ entry: JournalEntry, file: URL? = nil,
                                     archive: URL? = nil) throws {
        let file = file ?? fileURL
        let archive = archive ?? archiveURL
        try SetkaAudit.queue.sync {
            try SetkaAudit.ensureDirectoryChecked(file.deletingLastPathComponent())
            var line = try encoder.encode(entry)
            line.append(0x0A)
            let manager = FileManager.default
            let size = (try? manager.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
            if size + line.count > rotationLimit {
                if manager.fileExists(atPath: archive.path) { try manager.removeItem(at: archive) }
                try manager.moveItem(at: file, to: archive)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)
            }
            if !manager.fileExists(atPath: file.path) {
                guard manager.createFile(atPath: file.path, contents: nil,
                    attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            }
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.synchronize()
        }
    }

    public static func appendNow(_ entry: JournalEntry) {
        SetkaAudit.queue.sync { append(entry) }
    }

    private static func append(_ entry: JournalEntry) {
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)
        SetkaAudit.ensureDirectory(fileURL.deletingLastPathComponent())
        rotateIfNeeded(adding: line.count)

        let manager = FileManager.default
        if !manager.fileExists(atPath: fileURL.path) {
            _ = manager.createFile(atPath: fileURL.path, contents: nil,
                                   attributes: [.posixPermissions: 0o600])
        }
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    /// Ротация: журнал плюс новая строка не должны переваливать за предел.
    /// Архив ровно один — предыдущий затирается. Так место, занятое журналом,
    /// ограничено сверху навсегда.
    private static func rotateIfNeeded(adding bytes: Int) {
        let manager = FileManager.default
        let size = (try? manager.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?
            .intValue ?? 0
        guard size + bytes > rotationLimit else { return }
        try? manager.removeItem(at: archiveURL)
        try? manager.moveItem(at: fileURL, to: archiveURL)
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archiveURL.path)
    }

    /// Последние записи журнала, от старых к новым.
    ///
    /// Читается только хвост файла: журнал может быть в мегабайты, а нужны
    /// последние строки. Строка, которая не разбирается в наши собственные
    /// типы (чужой формат, обрезанный хвост, дописанное посторонним), молча
    /// пропускается — в квитанцию человеку попадает только то, что мы понимаем.
    public static func tail(limit: Int = 50) -> [JournalEntry] {
        SetkaAudit.queue.sync { readTail(limit: limit) }
    }

    private static func readTail(limit: Int) -> [JournalEntry] {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()).map(Int.init) ?? 0
        let offset = max(0, size - tailWindow)
        try? handle.seek(toOffset: UInt64(offset))
        guard let data = try? handle.readToEnd() else { return [] }

        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        // Первая строка окна может быть обрезана посередине — отбрасываем.
        if offset > 0, !lines.isEmpty { lines.removeFirst() }
        let decoder = self.decoder
        let entries = lines.compactMap { try? decoder.decode(JournalEntry.self, from: Data($0)) }
        return Array(entries.suffix(limit))
    }

    /// Последняя запись, которую ещё можно откатить.
    public static func lastUndoable(in entries: [JournalEntry]) -> JournalEntry? {
        entries.last(where: \.isUndoable)
    }
}

/// Решение об откате — вынесено из приложения сюда, чтобы защиту от отката
/// чужой работы можно было проверить тестом, а не только глазами.
public enum UndoPlan {
    public enum Decision: Equatable {
        /// Восстанавливать снимок этой записи.
        case restore(JournalEntry)
        /// Не трогать ничего, ответить этим словом.
        case refuse(IPCRefusal)
    }

    /// Что делать по журналу и текущему состоянию.
    ///
    /// ГЛАВНОЕ ЗДЕСЬ — ВТОРАЯ ПРОВЕРКА. Первая находит запись: по умолчанию
    /// последнюю откатываемую, либо ту, которую назвали, — но только если она
    /// же и последняя. Вторая сверяет отпечаток состояния, который эта запись
    /// оставила в `state_after`, с отпечатком состояния прямо сейчас.
    ///
    /// Совпало — значит с момента той операции состояние никто не менял, и
    /// восстановление снимка вернёт ровно её действие. Не совпало — значит
    /// после ИИ уже поработала рука Антона; восстановить снимок означало бы
    /// стереть ЕГО работу заодно с действием ИИ. Такой откат запрещён: снимок
    /// протух, ответ `срок`, состояние не трогаем вовсе.
    public static func decide(entries: [JournalEntry], currentStateHash: String,
                              requestedEntryID: String? = nil) -> Decision {
        guard let target = Journal.lastUndoable(in: entries) else { return .refuse(.expired) }
        // Просят конкретную запись — она должна быть последней откатываемой:
        // откатывать из середины истории нельзя, промежуточные операции
        // остались бы висеть поверх восстановленного состояния.
        if let requestedEntryID, requestedEntryID != target.id { return .refuse(.expired) }
        guard target.stateAfter == currentStateHash else { return .refuse(.expired) }
        return .restore(target)
    }
}

private extension IPCRefusal {
    /// Display only. The journal and the wire protocol keep stable raw values.
    var displayReason: String {
        switch self {
        case .noPermission: "permission denied"
        case .limit: "limit reached"
        case .required: "confirmation or reason required"
        case .expired: "state changed"
        case .corrupted: "data error"
        case .busy: "busy"
        case .noAuthority: "unsupported request"
        case .timeout: "timed out"
        }
    }
}
