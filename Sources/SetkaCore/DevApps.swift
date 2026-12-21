import Darwin
import Foundation

/// Манифест приложения в разработке: один JSON-файл в папке DevApps.
public struct DevAppManifest: Codable, Sendable {
    /// Отображаемое имя (иначе — имя бандла).
    public var name: String?
    /// Абсолютный путь к .app или к index.html при kind = "html".
    public var path: String
    /// Missing for ordinary applications. Web documents require an explicit "html".
    public var kind: String?
    /// Абсолютный путь к кастомной иконке (png), опционально.
    public var icon: String?
    public var appID: String?
    /// Presentation only. Never used to authorize a bundle or to launch it.
    public var familyID: String?
    public var stage: String?
    /// Короткая версия для плашки. Задаётся только автором карточки.
    public var version: String?

    public init(name: String? = nil, path: String, icon: String? = nil, appID: String? = nil,
                stage: String? = nil, version: String? = nil, familyID: String? = nil,
                kind: String? = nil) {
        self.name = name
        self.path = path
        self.kind = kind
        self.icon = icon
        self.appID = appID
        self.familyID = familyID
        self.stage = stage
        self.version = version
    }
}

/// Причина отказа манифесту — закрытый список, свободный текст в него не подставляется.
public enum DevAppRejectionReason: String, Codable, Sendable, Error {
    /// Путь не допущен ни правилами проекта, ни привязкой к конкретному пакету.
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
        manifests(in: directory, selection: WorkshopLocation.active)
    }

    /// Та же логика с параметризуемой папкой — так тесты не трогают
    /// реальный `~/Library/Application Support/Setka/DevApps/`.
    static func manifests(in directory: URL, selection: WorkshopLocation.Selection? = nil) -> [DevAppManifest] {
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

        let bindings = directory.deletingLastPathComponent().appendingPathComponent("WorkshopBindings.json")
        for url in files
            .filter({ $0.pathExtension.lowercased() == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let fileName = url.lastPathComponent

            switch validate(file: url, bindingsFile: bindings, selection: selection) {
            case .success(let manifest): accepted.append(manifest)
            case .failure(let reason): reject(fileName, reason, reason.rawValue)
            }
        }

        rejectedStore.reset(rejectedNow)
        return accepted
    }

    private static var bindingsFile: URL {
        SetkaPaths.supportDirectory.appendingPathComponent("WorkshopBindings.json")
    }

    /// Check again at activation. A replaced bundle can invalidate a loaded card.
    public static func permitsWorkshopLaunch(at url: URL, appID: String?) -> Bool {
        guard url.isFileURL else { return false }
        let manifest = DevAppManifest(path: url.path, appID: appID)
        if case .success = validate(manifest: manifest) { return true }
        return false
    }

    /// Pure read-only validation; does not create directories, log or mutate rejected.
    public static func validate(file: URL) -> Result<DevAppManifest, DevAppRejectionReason> {
        validate(file: file, bindingsFile: bindingsFile, selection: WorkshopLocation.active)
    }

    static func validate(file: URL, bindingsFile: URL, roots: [URL] = developmentRoots,
                         htmlRoot: URL = HTMLPreview.root, selection: WorkshopLocation.Selection? = nil)
        -> Result<DevAppManifest, DevAppRejectionReason> {
        guard let data = try? Data(contentsOf: file),
              let manifest = try? JSONDecoder().decode(DevAppManifest.self, from: data) else {
            return .failure(.unreadable)
        }
        if manifest.kind == "html" {
            // Reject rather than silently ignore instructions to run a command or URL.
            let fields = Set(["kind", "path", "name", "icon", "appID", "familyID", "stage", "version"])
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  fields.isSuperset(of: object.keys) else { return .failure(.badMetadata) }
        }
        return validate(manifest: manifest, roots: roots, bindingsFile: bindingsFile,
                        htmlRoot: htmlRoot, selection: selection)
    }

    public static func validate(manifest: DevAppManifest) -> Result<DevAppManifest, DevAppRejectionReason> {
        validate(manifest: manifest, roots: developmentRoots, bindingsFile: bindingsFile,
                 selection: WorkshopLocation.active)
    }

    static func validate(manifest input: DevAppManifest, roots: [URL], bindingsFile: URL?,
                         htmlRoot: URL = HTMLPreview.root, selection: WorkshopLocation.Selection? = nil)
        -> Result<DevAppManifest, DevAppRejectionReason> {
        var manifest = input
        guard (manifest.path as NSString).isAbsolutePath else { return .failure(.pathOutsideWorkshop) }
        let project: URL?
        let strictIcon: Bool
        if manifest.kind == "html" {
            guard manifest.name != nil else { return .failure(.badName) }
            strictIcon = true
            guard let folder = HTMLPreview.project(for: manifest.path, under: htmlRoot)
                    ?? selection?.project(for: manifest.path, html: true) else {
                return .failure(.pathOutsideWorkshop)
            }
            guard HTMLPreview.readableFile(manifest.path) else { return .failure(.unreadable) }
            project = folder
        } else {
            guard manifest.kind == nil else { return .failure(.badMetadata) }
            guard WorkshopCardQuery.acceptsApplication(path: manifest.path) else {
                return .failure(.pathOutsideWorkshop)
            }
            let url = URL(fileURLWithPath: manifest.path, isDirectory: true)
            // Do not let a symlink at a bound path become an ordinary project on replacement.
            let components = url.pathComponents
            let inRoot = roots.contains { components.starts(with: $0.pathComponents) }
            let original = inRoot ? workshopProjectDirectory(for: url, roots: roots) : nil
            if original == nil, let selected = selection?.project(for: manifest.path, html: false) {
                guard permitsBundle(path: manifest.path, expectedID: nil) else { return .failure(.unreadable) }
                strictIcon = true
                project = selected
            } else {
                strictIcon = false
                project = original
            }
            if project == nil {
                guard let bindingsFile,
                      permitsBinding(path: manifest.path, appID: manifest.appID, file: bindingsFile) else {
                    return .failure(.pathOutsideWorkshop)
                }
            }
            guard FileManager.default.fileExists(atPath: url.resolvingSymlinksInPath().path) else {
                return .failure(.unreadable)
            }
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
        if let familyID = manifest.familyID, !isValidAppID(familyID) {
            return .failure(.badMetadata)
        }
        if let raw = manifest.stage {
            guard let stage = WorkshopStage(manifestValue: raw) else { return .failure(.badMetadata) }
            manifest.stage = stage.rawValue
        }
        if let version = manifest.version {
            // Keep the badge single-line and bounded. Stage and version are independent.
            guard version.utf8.count <= 16,
                  version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)*(?:[-+][A-Za-z0-9]+(?:[.+-][A-Za-z0-9]+)*)?/) != nil
            else { return .failure(.badMetadata) }
        }
        if let icon = manifest.icon {
            guard let project, (icon as NSString).isAbsolutePath else { return .failure(.iconOutsideProject) }
            // Only legacy project roots accept in-project icon links.
            let allowed = strictIcon
                ? HTMLPreview.allowsIcon(icon, in: project)
                : isIcon(URL(fileURLWithPath: icon), insideProject: project)
            guard allowed else { return .failure(.iconOutsideProject) }
        }
        return .success(manifest)
    }

    private struct Binding: Decodable {
        let path: String
        let bundleID: String
    }

    /// The binding grants no permissions to siblings, icons or path aliases.
    private static func permitsBinding(path: String, appID: String?, file: URL) -> Bool {
        guard let appID, isValidAppID(appID), WorkshopCardQuery.acceptsApplication(path: path),
              let data = regularFile(file.path, limit: 64 * 1024, ownerOnly: true),
              let bindings = try? JSONDecoder().decode([Binding].self, from: data),
              bindings.allSatisfy({ WorkshopCardQuery.acceptsApplication(path: $0.path) && isValidAppID($0.bundleID) }),
              Set(bindings.map(\.path)).count == bindings.count,
              bindings.contains(where: { $0.path == path && $0.bundleID == appID }) else { return false }

        return permitsBundle(path: path, expectedID: appID)
    }

    private static func permitsBundle(path: String, expectedID: String?) -> Bool {
        // Installed applications may belong to root. A selected development
        // directory grants access only to the user's own builds.
        let personal = expectedID == nil
        if personal {
            let contents = URL(fileURLWithPath: path + "/Contents", isDirectory: true)
            let executables = contents.appendingPathComponent("MacOS", isDirectory: true)
            guard (try? ProfileStorage.Directory.openExisting(contents)) != nil,
                  (try? ProfileStorage.Directory.openExisting(executables)) != nil else { return false }
        }
        // Bundle(url:) may cache values across updates, so read the plist afresh.
        guard let plist = regularFile(path + "/Contents/Info.plist", limit: 1024 * 1024, personal: personal),
              let info = try? PropertyListDecoder().decode(BundleInfo.self, from: plist),
              info.CFBundlePackageType == "APPL", !info.CFBundleIdentifier.isEmpty,
              expectedID == nil || info.CFBundleIdentifier == expectedID,
              !info.CFBundleExecutable.isEmpty, !info.CFBundleExecutable.utf8.contains(UInt8(ascii: "/")),
              info.CFBundleExecutable.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        let binary = path + "/Contents/MacOS/" + info.CFBundleExecutable
        let fd = open(binary, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
              attributes.st_size > 0, access(binary, X_OK) == 0 else { return false }
        return !personal || (attributes.st_uid == geteuid() && attributes.st_nlink == 1
                             && attributes.st_mode & 0o022 == 0)
    }

    private struct BundleInfo: Decodable {
        let CFBundlePackageType: String
        let CFBundleIdentifier: String
        let CFBundleExecutable: String
    }

    /// Do not follow links in any component. O_NONBLOCK also prevents waiting
    /// on a FIFO before we can check the actual descriptor.
    private static func regularFile(_ path: String, limit: Int, ownerOnly: Bool = false,
                                    personal: Bool = false) -> Data? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
              attributes.st_nlink == 1, attributes.st_size > 0, attributes.st_size <= limit else { return nil }
        if personal && (attributes.st_uid != geteuid() || attributes.st_mode & 0o022 != 0) { return nil }
        if ownerOnly {
            let mode = attributes.st_mode & 0o7777
            guard attributes.st_uid == geteuid(), mode == 0o600 || mode == 0o400 else { return nil }
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: limit + 1), data.count == attributes.st_size else { return nil }
        return data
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
        guard url.isFileURL else { return nil }
        let selection = WorkshopLocation.active
        if url.pathExtension == "html" {
            guard permitsHTMLPreview(at: url, under: HTMLPreview.root, selection: selection) else { return nil }
            return HTMLPreview.project(for: url.path, under: HTMLPreview.root)
                ?? selection?.project(for: url.path, html: true)
        }
        if developmentRoots.contains(where: { url.pathComponents.starts(with: $0.pathComponents) }),
           let project = workshopProjectDirectory(for: url, roots: developmentRoots) { return project }
        return selection?.project(for: url.path, html: false)
    }

    private static func workshopProjectDirectory(for url: URL, roots: [URL]) -> URL? {
        guard url.pathExtension.lowercased() == "app" else { return nil }

        let resolved = url.resolvingSymlinksInPath()
        let pathComponents = resolved.pathComponents

        for developmentRoot in roots {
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
            guideLocation = "Открой [GUIDE.md](\(guideURL.absoluteString))."
        } else {
            guideLocation = "Открой Contents/Resources/GUIDE.md в установленном пакете Сетки или GUIDE.md рядом с README.md в исходниках своей сборки."
        }
        return """
        # Как добавить приложение на полку Сетки

        \(guideLocation)

        **English** · Read Contents/Resources/AGENTS.en.md and GUIDE.en.md in Setka.app.
        Start with workshop status. Validate the card outside DevApps before any authorized
        change and verify the result with status --path. Writing here triggers a rescan.

        Для уже установленной программы начни с раздела «Привязка установленной сборки».
        Для сборки в проекте перейди к разделу «Подготовь одну карточку».
        Для проекта без .app открой «Веб-прототип без приложения».
        Дополнительную папку проектов выбирает сам пользователь в настройках.
        Переносить файлы разработки в папку данных Сетки не нужно.
        Видимость полки проверяй командой workshop status из встроенного setka-cli.
        Проверь манифест вне DevApps командой validate-manifest. В эту папку пишет
        только редактор полки. Запись вызывает сканирование и меняет состояние Сетки.
        После подключения проверь загрузку конкретной карточки через status --path.
        """
    }
}
