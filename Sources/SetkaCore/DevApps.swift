import Foundation

/// Манифест приложения в разработке: один JSON-файл в папке DevApps.
public struct DevAppManifest: Codable, Sendable {
    /// Отображаемое имя (иначе — имя бандла).
    public var name: String?
    /// Абсолютный путь к .app (обязательно внутри «мастерской», см. DevApps.developmentRoots).
    public var path: String
    /// Абсолютный путь к кастомной иконке (png), опционально.
    public var icon: String?
    public var appID: String?
    public var stage: String?

    public init(name: String? = nil, path: String, icon: String? = nil, appID: String? = nil, stage: String? = nil) {
        self.name = name
        self.path = path
        self.icon = icon
        self.appID = appID
        self.stage = stage
    }
}

/// Причина отказа манифесту — закрытый список, свободный текст в него не подставляется.
public enum DevAppRejectionReason: String, Codable, Sendable, Error {
    /// `path` (после разрешения симлинков) лежит не внутри `<мастерская>/<проект>/…/*.app`.
    case pathOutsideWorkshop = "путь_вне_мастерской"
    /// `name` пустое после обрезки пробелов, длиннее 64 символов или содержит управляющие символы.
    case badName = "имя_негодное"
    case badMetadata = "метаданные_негодные"
    /// `icon` лежит вне папки того же проекта, что и `path`, либо не является обычным файлом.
    case iconOutsideProject = "значок_вне_проекта"
    /// Файл манифеста не JSON, путь не существует и т. п.
    case unreadable = "не_читается"
}

/// Отклонённый манифест — для показа человеку («просятся в сетку», но не приняты).
public struct RejectedDevAppManifest: Codable, Sendable, Equatable {
    public let file: String
    public let reason: DevAppRejectionReason
}

/// Потокобезопасное хранилище отклонённых манифестов: `manifests()` вызывается
/// из фонового Task.detached (AppState.rescan), поэтому обычный static var не годится.
private final class RejectedStore: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [RejectedDevAppManifest] = []

    func reset(_ new: [RejectedDevAppManifest]) {
        lock.lock(); defer { lock.unlock() }
        items = new
    }

    func snapshot() -> [RejectedDevAppManifest] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
}

private let rejectedStore = RejectedStore()

/// «Мастерская»: приложения в разработке подключаются манифестами
/// в ~/Library/Application Support/Setka/DevApps/ — по одному JSON на приложение.
/// Агент-гость кладёт файл — Сетка подхватывает сама (FSEvents + rescan).
///
/// Манифест из недоверенного места (не `<мастерская>/<проект>/…/*.app`) —
/// это фишинг: чужой процесс под тем же UID мог бы подсунуть иконку с любым
/// именем на любой .app. Поэтому путь проверяется строго по компонентам —
/// не строковым `hasPrefix`, чтобы `_Разработка-чужое` не проходил как `_Разработка`.
public enum DevApps {
    public static var directory: URL {
        SetkaPaths.supportDirectory.appendingPathComponent("DevApps", isDirectory: true)
    }

    /// Корни «мастерской» — только внутри одного из них ищутся `<проект>/…/*.app`.
    /// Подменяется в тестах; в остальном не меняется во время работы приложения.
    /// Второй корень (`_Лана`) добавлен, чтобы сборки Сирина
    /// (`_Лана/_Плеер/Sirin/dist/Sirin-zhar.app`) не отвергались как чужие:
    /// раньше единственным корнем была `_Разработка`.
    nonisolated(unsafe) public static var developmentRoots: [URL] = [
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/_Проекты/_Разработка", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/_Проекты/_Лана", isDirectory: true),
    ]

    /// Манифесты, отклонённые при последнем вызове `manifests()` — с причиной,
    /// без свободного текста. Человек видит, что «просится в сетку», но не принято.
    public static var rejected: [RejectedDevAppManifest] { rejectedStore.snapshot() }

    /// Создать папку и положить инструкцию для агентов.
    ///
    /// Файл переписывается, когда текст инструкции изменился: раньше он писался
    /// только при отсутствии, и правка в коде не доезжала до диска — агенты
    /// читали позапрошлую версию правил.
    public static func ensureDirectoryExists() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let readme = directory.appendingPathComponent("README-FOR-AGENTS.md")
        let onDisk = try? String(contentsOf: readme, encoding: .utf8)
        guard onDisk != agentInstructions else { return }
        try? agentInstructions.write(to: readme, atomically: true, encoding: .utf8)
    }

    /// Все валидные манифесты из стандартной папки DevApps.
    public static func manifests() -> [DevAppManifest] {
        manifests(in: directory)
    }

    /// Та же логика с параметризуемой папкой — так тесты не трогают
    /// реальный `~/Library/Application Support/Setka/DevApps/`.
    static func manifests(in directory: URL) -> [DevAppManifest] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory,
                                                     includingPropertiesForKeys: nil) else {
            rejectedStore.reset([])
            return []
        }

        var accepted: [DevAppManifest] = []
        var rejectedNow: [RejectedDevAppManifest] = []

        func reject(_ fileName: String, _ reason: DevAppRejectionReason, _ detail: String) {
            rejectedNow.append(RejectedDevAppManifest(file: fileName, reason: reason))
            NSLog("Сетка DevApps: манифест «%@» отклонён (%@) — %@",
                  fileName, reason.rawValue, detail)
        }

        for url in files
            .filter({ $0.pathExtension.lowercased() == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let fileName = url.lastPathComponent

            switch validate(file: url) {
            case .success(let manifest): accepted.append(manifest)
            case .failure(let reason): reject(fileName, reason, reason.rawValue)
            }
        }

        rejectedStore.reset(rejectedNow)
        return accepted
    }

    /// Pure read-only validation; does not create directories, log or mutate rejected.
    public static func validate(file: URL) -> Result<DevAppManifest, DevAppRejectionReason> {
        guard let data = try? Data(contentsOf: file),
              let manifest = try? JSONDecoder().decode(DevAppManifest.self, from: data) else {
            return .failure(.unreadable)
        }
        return validate(manifest: manifest)
    }

    public static func validate(manifest input: DevAppManifest) -> Result<DevAppManifest, DevAppRejectionReason> {
        var manifest = input
        guard (manifest.path as NSString).isAbsolutePath,
              let project = workshopProjectDirectory(for: URL(fileURLWithPath: manifest.path)) else {
            return .failure(.pathOutsideWorkshop)
        }
        guard FileManager.default.fileExists(atPath: URL(fileURLWithPath: manifest.path).resolvingSymlinksInPath().path) else {
            return .failure(.unreadable)
        }
        if let name = manifest.name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidDevAppName(trimmed) else { return .failure(.badName) }
            manifest.name = trimmed
        }
        if let appID = manifest.appID {
            guard isValidAppID(appID) else {
                return .failure(.badMetadata)
            }
        }
        if let raw = manifest.stage {
            guard let stage = WorkshopStage(manifestValue: raw) else { return .failure(.badMetadata) }
            manifest.stage = stage.rawValue
        }
        if let icon = manifest.icon {
            guard (icon as NSString).isAbsolutePath,
                  isIcon(URL(fileURLWithPath: icon), insideProject: project) else {
                return .failure(.iconOutsideProject)
            }
        }
        return .success(manifest)
    }

    private static func isValidAppID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        func alphanumeric(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
        }
        guard (1...64).contains(bytes.count), let first = bytes.first, alphanumeric(first) else { return false }
        return bytes.allSatisfy { alphanumeric($0) || $0 == 46 || $0 == 95 || $0 == 45 }
    }

    // MARK: - Проверки

    /// Если `url` (после разрешения симлинков) лежит внутри папки проекта
    /// одного из корней мастерской НА ЛЮБОЙ ГЛУБИНЕ
    /// (`<developmentRoots[i]>/<проект>/…/что-то.app`) — возвращает папку
    /// проекта (`<developmentRoots[i]>/<проект>`), иначе nil.
    ///
    /// Раньше требовалось строго `<проект>/dist/*.app`. Правило пришло из описи,
    /// а живые проекты разложены иначе (`_Свиток/Svitok/dist`, `_1_Lana/_01_Интерфейс/dist`,
    /// `_Оберег/obereg-app`) — из четырёх проходил один. Ослабили до «внутри
    /// своего проекта», защита от подмены при этом не пострадала: сравнение
    /// по-прежнему покомпонентное (обманка `_Разработка-чужое` не пройдёт),
    /// и по-прежнему сравнивается путь ПОСЛЕ разрешения симлинков (симлинк
    /// из проекта на чужой .app не пройдёт). Корней несколько (`_Разработка`,
    /// `_Лана`) — проверяются по очереди, побеждает первый подходящий.
    ///
    /// Папка проекта нужна дальше: иконка из манифеста обязана лежать внутри неё.
    public static func workshopProjectDirectory(for url: URL) -> URL? {
        guard url.pathExtension.lowercased() == "app" else { return nil }

        let resolved = url.resolvingSymlinksInPath()
        let pathComponents = resolved.pathComponents

        for developmentRoot in developmentRoots {
            let root = developmentRoot.resolvingSymlinksInPath()
            let rootComponents = root.pathComponents

            // Минимум: <root> + <проект> + сам .app, то есть .app лежит внутри
            // папки проекта, а не самой мастерской и не выше.
            guard pathComponents.count >= rootComponents.count + 2 else { continue }
            guard Array(pathComponents.prefix(rootComponents.count)) == rootComponents else { continue }

            let project = pathComponents[rootComponents.count]
            guard !project.isEmpty, project != ".", project != ".." else { continue }

            var projectURL = root
            projectURL.appendPathComponent(project, isDirectory: true)
            return projectURL
        }
        return nil
    }

    /// Имя валидно: не пустое, не длиннее 64 символов, без управляющих символов
    /// (в том числе перевода строки и табуляции — они тоже в CharacterSet.controlCharacters).
    static func isValidDevAppName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64 else { return false }
        return !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Иконка допустима, только если после разрешения симлинков лежит внутри
    /// папки проекта и является обычным файлом (не директорией).
    static func isIcon(_ iconURL: URL, insideProject projectDirectory: URL) -> Bool {
        let resolvedIcon = iconURL.resolvingSymlinksInPath()
        let iconComponents = resolvedIcon.pathComponents
        let projectComponents = projectDirectory.pathComponents
        guard iconComponents.count > projectComponents.count else { return false }
        guard Array(iconComponents.prefix(projectComponents.count)) == projectComponents else {
            return false
        }
        // Metadata only: never attempt image payload reads from FIFOs or devices.
        return (try? resolvedIcon.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }

    /// Инструкция, которую Сетка сама кладёт в DevApps/README-FOR-AGENTS.md.
    public static var agentInstructions: String {
        let guideURL = Bundle.main.resourceURL?.appendingPathComponent("GUIDE.md")
        let guideLocation: String
        if let guideURL, FileManager.default.fileExists(atPath: guideURL.path) {
            guideLocation = "Полный вход: [GUIDE.md](\(guideURL.absoluteString))."
        } else {
            guideLocation = "Bundled GUIDE.md не найден (например, swift run). Открой GUIDE.md рядом с README.md в исходниках Сетки V1. Не пользуйся старой инструкцией из Library как заменой."
        }
        return """
        # Сетка V1: вход для агента

        \(guideLocation)

        Сначала прочитай GUIDE.md. Подготовь учебный manifest ВНЕ DevApps и проверь
        командой validate-manifest по этому руководству. Лишь после успешной проверки
        и поручения владельца назначенная редакторка переносит его на живую полку.
        Запись в DevApps запускает изменение состояния; не используй её как пробу.
        Help и status не доказывают присутствие конкретного ярлыка.
        Этот файл только указывает на единый GUIDE.md; правила здесь не дублируются.
        """
    }
}
