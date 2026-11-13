import Foundation

/// Снимок состояния «до» изменяющей операции.
public struct SetkaSnapshot: Codable, Sendable {
    public let id: String
    public let takenAt: Date
    public let state: SetkaState

    public init(id: String, takenAt: Date, state: SetkaState) {
        self.id = id
        self.takenAt = takenAt
        self.state = state
    }
}

/// Кольцевой буфер снимков: `~/Library/Application Support/Setka/snapshots/`,
/// каталог 0700, файлы 0600, глубина `depth`.
///
/// Снимок сам по себе бесполезен — он имеет смысл только вместе со строкой
/// журнала, которая на него ссылается (см. `Journal`), и с откатом
/// (`AppState.undo`). Правило протокола: снимок без отката — не обратимость.
public enum SnapshotStore {
    /// Подменяется в тестах — боевой каталог они не трогают.
    nonisolated(unsafe) public static var directory: URL = SetkaPaths.snapshotsDirectory

    /// Глубина кольца. Старые вытесняются молча: это буфер отката, а не архив.
    public static let depth = 20

    /// Завести каталог кольца с правами 0700 заранее (вызывается при запуске).
    public static func ensureDirectoryExists() {
        SetkaAudit.ensureDirectory(directory)
    }

    /// Имя файла сортируется как время: `<миллисекунды, 15 знаков>-<id>.json`.
    /// Так «последний снимок» и вытеснение старых — это обычная сортировка имён,
    /// без чтения содержимого.
    private static func fileName(id: String, takenAt: Date) -> String {
        // Дополняем нулями руками: `String(format:"%015d")` на 64-битном Int
        // читает только младшие 32 бита и даёт отрицательное число — имя тогда
        // начинается с минуса, и разбор идентификатора ломается.
        let millis = max(0, Int((takenAt.timeIntervalSince1970 * 1000).rounded()))
        let digits = String(millis)
        let stamp = String(repeating: "0", count: max(0, 15 - digits.count)) + digits
        return "\(stamp)-\(id).json"
    }

    /// Взять снимок переданного состояния. Идентификатор возвращается сразу,
    /// кодирование и запись уходят на служебную очередь: главный поток не ждёт.
    @discardableResult
    public static func take(_ state: SetkaState, at date: Date = Date()) -> String {
        let id = UUID().uuidString
        let snapshot = SetkaSnapshot(id: id, takenAt: date, state: state)
        // Каталог захватывается ЗДЕСЬ, а не читается из глобальной точки внутри
        // асинхронного блока: иначе подмена каталога (в тестах) успевала бы
        // вернуться обратно, и запись уезжала бы в боевые данные Антона.
        let root = directory
        let url = root.appendingPathComponent(fileName(id: id, takenAt: date))
        SetkaAudit.queue.async {
            write(snapshot, to: url)
            prune(in: root)
        }
        return id
    }

    /// Подтверждённый снимок до изменения данных. Каталог захвачен до очереди.
    public static func takeChecked(_ state: SetkaState, at date: Date = Date(),
                                   in root: URL? = nil) throws -> String {
        let root = root ?? directory
        let id = UUID().uuidString
        let snapshot = SetkaSnapshot(id: id, takenAt: date, state: state)
        let url = root.appendingPathComponent(fileName(id: id, takenAt: date))
        try SetkaAudit.queue.sync {
            try SetkaAudit.ensureDirectoryChecked(root)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(snapshot).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
                .filter { $0.hasSuffix(".json") }.sorted()
            for name in names.prefix(max(0, names.count - depth)) {
                try FileManager.default.removeItem(at: root.appendingPathComponent(name))
            }
        }
        return id
    }

    private static func write(_ snapshot: SetkaSnapshot, to url: URL) {
        SetkaAudit.ensureDirectory(url.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        let manager = FileManager.default
        if manager.createFile(atPath: url.path, contents: data,
                              attributes: [.posixPermissions: 0o600]) {
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    /// Имена файлов кольца в порядке от старого к новому.
    static func fileNames(in root: URL? = nil) -> [String] {
        let root = root ?? directory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted()
    }

    /// Идентификаторы снимков в кольце, от старого к новому.
    public static func identifiers() -> [String] {
        fileNames().compactMap(identifier(inFileName:))
    }

    private static func identifier(inFileName name: String) -> String? {
        guard name.hasSuffix(".json") else { return nil }
        let body = String(name.dropLast(".json".count))
        guard let dash = body.firstIndex(of: "-") else { return nil }
        let id = String(body[body.index(after: dash)...])
        return id.isEmpty ? nil : id
    }

    /// Вытеснение старых: в кольце остаётся не больше `depth` снимков.
    static func prune(in root: URL? = nil) {
        let root = root ?? directory
        let names = fileNames(in: root)
        guard names.count > depth else { return }
        for name in names.prefix(names.count - depth) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    /// Прочитать снимок по идентификатору. nil — снимок вытеснен или испорчен.
    public static func read(id: String) -> SetkaSnapshot? {
        guard let name = fileNames().last(where: { identifier(inFileName: $0) == id }) else {
            return nil
        }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SetkaSnapshot.self, from: data)
    }
}
