import Darwin
import Foundation

/// Один дополнительный корень проектов. Выбор хранится на этом Mac отдельно
/// от настроек, переносимого профиля, манифестов и прав управления Сеткой.
public struct WorkshopLocation: Sendable {
    private typealias Directory = ProfileStorage.Directory
    private static let marker = "WorkshopLocation.json"
    private let home: URL

    public init(home: URL) { self.home = home }

    static var standard: Self { Self(home: SetkaPaths.supportDirectory) }
    static var active: Selection? { try? standard.selection() }

    private enum Failure: LocalizedError {
        case unsafe, overlap, replaced, damaged, write

        var errorDescription: String? {
            switch self {
            case .unsafe:
                L10n.text("Выбери отдельную личную папку проектов без ссылок и общего доступа на запись.",
                          "Choose a separate projects folder with no links in its path. Only you should have write access.")
            case .overlap:
                L10n.text("Папка проектов и папка данных Сетки должны быть раздельными.",
                          "Keep the projects folder and the Setka data folder separate.")
            case .replaced:
                L10n.text("Папка проектов недоступна или заменена. Подключи диск или выбери папку заново.",
                          "The projects folder is unavailable or has been replaced. Connect the drive or select the folder again.")
            case .damaged:
                L10n.text("Не удалось проверить сохранённый выбор папки проектов. Сбрось выбор и повтори.",
                          "Couldn’t verify the saved projects folder. Disconnect the folder and choose it again.")
            case .write:
                L10n.text("Не удалось сохранить выбор папки проектов. Проверь права на папку данных Сетки.",
                          "Couldn’t save your choice of projects folder. Check your permissions for the Setka data folder.")
            }
        }
    }

    /// Снимок на одно сканирование. Перед запуском читаем разрешение заново.
    struct Selection: Codable, Sendable {
        let path: String
        let identity: String
        var root: URL { URL(fileURLWithPath: path, isDirectory: true) }

        /// Для добавленного корня не допускаются ссылки даже внутри проекта.
        func project(for path: String, html: Bool) -> URL? {
            guard let parts = HTMLPreview.components(of: path, under: root), parts.count >= 2,
                  HTMLPreview.isProject(parts[0]) else { return nil }
            if html {
                guard parts.count == 2, parts[1] == "index.html" else { return nil }
            } else {
                guard WorkshopCardQuery.acceptsApplication(path: path),
                      !parts.dropLast().contains(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
            }
            var directory = root
            for part in parts.dropLast(html ? 1 : 0) {
                directory.appendPathComponent(part, isDirectory: true)
                guard (try? Directory.openExisting(directory)) != nil else { return nil }
            }
            guard (try? Directory.openExisting(root).identity) == identity else { return nil }
            return root.appendingPathComponent(parts[0], isDirectory: true)
        }
    }

    /// Для status проверяется только форма адреса. Содержимое и доступность
    /// переданного в запросе файла или его родителей не исследуются.
    func stored() throws -> Selection? {
        do {
            guard let local = try Directory.existing(home) else { return nil }
            var info = stat()
            guard fstatat(local.fd, Self.marker, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno == ENOENT { return nil }
                throw Failure.damaged
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o7777 == 0o600,
                  info.st_size > 0, info.st_size <= 16_384,
                  let bytes = try local.read(Self.marker),
                  let record = try? JSONDecoder().decode(Selection.self, from: bytes),
                  record.path.hasPrefix("/"), !record.path.utf8.contains(0),
                  record.path.utf8.elementsEqual(record.root.path.utf8) else { throw Failure.damaged }
            return record
        } catch { throw Failure.damaged }
    }

    func selection() throws -> Selection? {
        guard let record = try stored() else { return nil }
        guard let checked = try? inspect(record.root), checked.identity == record.identity else {
            throw Failure.replaced
        }
        return checked
    }

    public func current() throws -> URL? { try selection()?.root }

    public func validate(_ root: URL) throws { _ = try inspect(root) }

    /// Только явное решение пользователя. Не создаёт и не изменяет проекты.
    public func set(_ root: URL?) throws {
        let next = try root.map(inspect)
        do {
            if try Directory.existing(home) == nil {
                guard next != nil else { return }
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            let local = try Directory.openExisting(home)
            guard flock(local.fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure.write }
            defer { withExtendedLifetime(local) {} }
            try local.checkIdentity()
            if let next {
                let previous = try local.read(Self.marker)
                guard try inspect(next.root).identity == next.identity else { throw Failure.write }
                try local.put(Self.marker, JSONEncoder().encode(next), replacing: previous)
            } else if unlinkat(local.fd, Self.marker, 0) != 0 && errno != ENOENT {
                // Убираем только запись в своём каталоге, даже при повреждении
                // разрешения. unlinkat не открывает файл и не следует по ссылке.
                throw Failure.write
            }
        } catch { throw Failure.write }
    }

    private func inspect(_ root: URL) throws -> Selection {
        let path = root.path
        guard root.isFileURL, root.baseURL == nil,
              root.absoluteString == URL(fileURLWithPath: path, isDirectory: root.hasDirectoryPath).absoluteString,
              path.utf8.count <= 4096, (try? Directory.path(root)) == path,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !root.pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) else {
            throw Failure.unsafe
        }
        let parts = root.pathComponents.map { $0.lowercased() }
        let user = FileManager.default.homeDirectoryForCurrentUser.pathComponents.map { $0.lowercased() }
        if parts.starts(with: user) {
            let relative = parts.dropFirst(user.count)
            guard let first = relative.first, !first.hasPrefix("."),
                  !["library", "applications", "public"].contains(first),
                  relative.count > 1 || !["documents", "desktop", "downloads", "developer", "movies",
                                           "music", "pictures"].contains(first) else { throw Failure.unsafe }
        } else {
            // Отдельная папка на диске либо личная папка во временном каталоге.
            guard (parts.starts(with: ["/", "volumes"]) && parts.count >= 4 &&
                    !["applications", "library", "system", "users"].contains(parts[3])) ||
                  (parts.starts(with: ["/", "private", "tmp"]) && parts.count >= 4) else {
                throw Failure.unsafe
            }
        }
        do { try ProfileStorage(home: home).checkProjectOverlap(root) }
        catch { throw Failure.overlap }
        guard let folder = try? Directory.openExisting(root),
              (try? root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else {
            throw Failure.unsafe
        }
        return Selection(path: path, identity: folder.identity)
    }
}
