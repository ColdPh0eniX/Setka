import Foundation

/// Хранилище настроек: человекочитаемый settings.json + живое слежение за файлом.
/// Ручная правка файла применяется без перезапуска приложения.
@MainActor
public final class SettingsStore {
    public let fileURL: URL
    private let profile: ProfileStorage?
    private var lastWrittenData: Data?
    private var watcher: DispatchSourceFileSystemObject?
    private var watchedDescriptor: Int32 = -1
    private var reloadWork: DispatchWorkItem?
    private var onChange: ((Settings) -> Void)?
    private var onError: ((String) -> Void)?
    public private(set) var lastError: String?

    /// В последнем прочитанном settings.json встретился ключ `controlMode`.
    ///
    /// Поля с таким именем в `Settings` больше нет — режим 2 живёт в
    /// `ControlModeStore`. Ключ в файле означает попытку поднять себе права
    /// правкой приглашённого канала. Поведение не меняем, но и не молчим:
    /// пишем NSLog и поднимаем флаг, который настройки показывают человеку.
    public private(set) var sawControlModeKey = false

    public init(fileURL: URL = SetkaPaths.settingsFile, profile: ProfileStorage? = nil) {
        self.fileURL = fileURL
        self.profile = profile
    }

    private func readData() throws -> Data {
        guard let profile else { return try Data(contentsOf: fileURL) }
        guard let data = try profile.read(fileURL.lastPathComponent, in: fileURL.deletingLastPathComponent())
        else { throw CocoaError(.fileReadNoSuchFile) }
        return data
    }

    /// Ошибка чтения не подменяет существующий файл настройками по умолчанию.
    public func load() -> Settings {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let defaults = Settings()
            _ = save(defaults)
            return defaults
        }
        do { return try loadChecked() }
        catch { lastError = String(describing: error); return Settings() }
    }

    public func loadChecked() throws -> Settings {
        let data = try readData()
        noteControlModeKey(in: data)
        let settings = try JSONDecoder().decode(Settings.self, from: data).clamped()
        lastError = nil
        return settings
    }

    @discardableResult
    public func save(_ settings: Settings) -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            let folder = fileURL.deletingLastPathComponent()
            if let profile {
                try profile.write(data, named: fileURL.lastPathComponent, in: folder)
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
            }
            lastWrittenData = data
            sawControlModeKey = false
            lastError = nil
            restartWatcherIfNeeded()
            return true
        } catch { lastError = String(describing: error); return false }
    }

    /// Слежение за ручными правками файла.
    public func startWatching(onChange: @escaping (Settings) -> Void,
                              onError: ((String) -> Void)? = nil) {
        self.onChange = onChange
        self.onError = onError
        startWatcher()
    }

    public func stopWatching() {
        reloadWork?.cancel()
        reloadWork = nil
        onChange = nil
        onError = nil
        stopWatcher()
    }

    private func startWatcher() {
        guard onChange != nil else { return }
        stopWatcher()
        let fd = open(fileURL.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        watchedDescriptor = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let events = self.watcher?.data ?? []
                self.scheduleReload()
                // Редакторы заменяют файл — источник указывает на старый inode.
                if events.contains(.delete) || events.contains(.rename) {
                    self.restartWatcherIfNeeded()
                }
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        watcher = source
    }

    private func stopWatcher() {
        watcher?.cancel()
        watcher = nil
        watchedDescriptor = -1
    }

    private func restartWatcherIfNeeded() {
        guard onChange != nil else { return }
        // Отложенно: дать редактору завершить замену файла.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.startWatcher()
        }
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let onChange = self.onChange else { return }
                guard let data = try? self.readData() else {
                    self.onError?(L10n.text("Не удалось прочитать изменённые настройки",
                                            "Couldn’t read the updated settings"))
                    return
                }
                // Наши собственные записи не считаются внешней правкой.
                guard data != self.lastWrittenData else { return }
                self.noteControlModeKey(in: data)
                guard let parsed = try? JSONDecoder().decode(Settings.self, from: data) else {
                    self.onError?(L10n.text("Файл настроек повреждён; прежние настройки сохранены",
                                            "The settings file is damaged. Setka kept your previous settings"))
                    return
                }
                self.lastWrittenData = data
                onChange(parsed.clamped())
            }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Отметить и залогировать попытку поднять режим через settings.json.
    private func noteControlModeKey(in data: Data) {
        sawControlModeKey = Settings.mentionsControlMode(in: data)
        if sawControlModeKey {
            NSLog("%@", L10n.text("Сетка: в settings.json встретился controlMode — значение проигнорировано",
                                  "Setka ignored the controlMode key in settings.json"))
        }
    }
}
