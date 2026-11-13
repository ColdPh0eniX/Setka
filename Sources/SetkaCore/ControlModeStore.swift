import Foundation

/// Достоверное состояние режима 2 («Лана за пультом»).
///
/// Правда живёт в отдельном файле `~/Library/Application Support/Setka/control-mode`
/// (0600, каталог 0700), а НЕ в settings.json. Пишется ровно из одного места —
/// `AppState.setControlMode`, то есть из тумблера в настройках.
///
/// ЧЕСТНАЯ РАМКА (записываем прямо, чтобы никого не вводить в заблуждение).
/// Под одним UID один принципал: любой процесс, работающий от имени Антона,
/// может дописать любой наш файл — и этот тоже. Сделать подъём режима
/// невозможным нельзя, и мы этого не утверждаем.
///
/// Смысл отдельного хранилища другой — в контракте, а не в криптографии.
/// `settings.json` — приглашённый, документированный канал: README и AI-GUIDE
/// прямо говорят «правьте руками, применяется на лету». Пока режим лежал там,
/// ИИ поднимал себе права ПО ПРИГЛАШЕНИЮ, не нарушая ни одного писаного
/// правила, — то есть обходом, который мы сами и разрешили. Вынос режима в
/// собственное хранилище выводит его из контракта: этот файл нигде не
/// приглашают править, у него нет наблюдателя и нет «применяется на лету».
/// Тот, кто в него полез, ломает договор явно и заметно, а не пользуется дырой.
public enum ControlModeStore {
    /// Подменяется в тестах — боевой файл они не трогают.
    nonisolated(unsafe) public static var fileURL: URL = SetkaPaths.controlModeFile

    /// Единственные два признаваемых значения файла. Всё остальное (пустой
    /// файл, мусор, отсутствие файла) читается как «выключено»: меньшее из прав.
    private static let onMarker = "включено"
    private static let offMarker = "выключено"

    /// Состояние режима при старте. Никаких запасных источников: если файла
    /// нет или он нечитаем — режим выключен.
    public static func read(from url: URL? = nil) -> Bool {
        let url = url ?? fileURL
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) == onMarker
    }

    /// Запись состояния с правами 0600; каталог — 0700.
    /// `attributes:` в createDirectory действует только на вновь созданный
    /// каталог, поэтому права на каталог ставим безусловно (как у токена).
    @discardableResult
    public static func write(_ on: Bool, to url: URL? = nil) -> Bool {
        let url = url ?? fileURL
        let directory = url.deletingLastPathComponent()
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                         attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let body = (on ? onMarker : offMarker) + "\n"
            let temporary = directory.appendingPathComponent(".control-mode-\(UUID().uuidString)")
            defer { try? manager.removeItem(at: temporary) }
            try Data(body.utf8).write(to: temporary, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            return true
        } catch { return false }
    }
}
