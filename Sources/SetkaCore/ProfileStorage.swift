import CryptoKit
import Darwin
import Foundation

/// Переносится только пара файлов. Указатель, резерв, права, IPC и полка всегда в home.
public struct ProfileStorage: Sendable {
    public let home: URL

    public init(home: URL) { self.home = home }

    private static let pointer = "profile-location.json"
    private static let backups = "ProfileBackups"
    private static let files = ["settings.json", "layout.json"]
    private static let limit = 16 * 1024 * 1024

    private enum Failure: LocalizedError {
        case unsafe, unavailable, overlap, occupied, changed, damaged, busy, write

        var errorDescription: String? {
            switch self {
            case .unsafe:
                L10n.text("Выбери личную папку с правом записи, без ссылок и общего доступа на запись.",
                          "Choose a folder only you can write to, with no links in its path.")
            case .unavailable:
                L10n.text("Папка Сетки недоступна или заменена. Подключи диск или верни локальную копию.",
                          "The Setka folder is unavailable or has been replaced. Connect the drive or restore the local copy.")
            case .overlap:
                L10n.text("Выбери папку отдельно от проектов и служебных данных Сетки.",
                          "Choose a folder separate from your projects and Setka’s local data.")
            case .occupied:
                L10n.text("В папке Setka уже есть другие данные. Выбери другую папку.",
                          "The Setka folder already contains other data. Choose a different folder.")
            case .changed:
                L10n.text("Данные Сетки изменились. Проверь настройки и раскладку перед переносом.",
                          "Your Setka data has changed. Review your settings and layout before moving the profile.")
            case .damaged:
                L10n.text("Не удалось проверить сохранённые данные Сетки.",
                          "Couldn’t verify your saved Setka data.")
            case .busy:
                L10n.text("Сетка уже переносит данные. Попробуй ещё раз.",
                          "Setka is already moving data. Try again in a moment.")
            case .write:
                L10n.text("Не удалось записать и проверить копию. Проверь права и свободное место.",
                          "Couldn’t save and verify the copy. Check your permissions and available disk space.")
            }
        }
    }

    /// Отпечаток нужен только при повторном выборе НЕактивного профиля.
    /// У активного проверяем личность каталога, сами файлы меняются при работе.
    fileprivate struct Stamp: Codable {
        let identity: String
        let hashes: [String?]
    }

    fileprivate struct Location: Codable {
        var active: String?
        var known: [String: Stamp] = [:]
        var snapshot: UUID?
        var snapshotHashes: [String?]?
    }

    fileprivate typealias Pair = [Data?]

    private static func hashes(_ pair: Pair) -> [String?] {
        pair.map { bytes in bytes.map { Data(SHA256.hash(data: $0)).base64EncodedString() } }
    }

    private static func checkedState(_ pair: Pair) throws -> SetkaState {
        guard let settings = pair[0], let layout = pair[1],
              let value = try? JSONDecoder().decode(Settings.self, from: settings),
              let pages = try? JSONDecoder().decode(Layout.self, from: layout) else {
            throw Failure.damaged
        }
        return SetkaState(layout: pages, settings: value.clamped())
    }

    public func current() throws -> URL {
        guard let local = try Directory.existing(home) else { return home }
        let location = try local.location()
        guard let path = location.active else {
            try local.validateFiles()
            return home
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try checkPath(url)
        guard try Directory.existing(url.deletingLastPathComponent()) != nil,
              let selected = try Directory.existing(url, privateOnly: true),
              selected.identity == location.known[path]?.identity else { throw Failure.unavailable }
        try selected.validateFiles(required: true)
        return url
    }

    /// Проверка перед чтением или записью. Пропавший внешний каталог не создаём.
    public func validate(_ directory: URL) throws {
        guard try current().path == directory.path else { throw Failure.unavailable }
    }

    public func read(_ name: String, in directory: URL) throws -> Data? {
        guard Self.files.contains(name) else { throw Failure.unsafe }
        let folder = try Directory.existing(directory, privateOnly: directory.path != home.path)
        try validate(directory)
        guard let folder else {
            guard directory.path == home.path else { throw Failure.unavailable }
            return nil
        }
        try folder.checkIdentity()
        return try folder.read(name)
    }

    public func write(_ data: Data, named name: String, in directory: URL) throws {
        guard Self.files.contains(name), data.count <= Self.limit else { throw Failure.unsafe }
        if directory.path != home.path { try validate(directory) }
        let local = try lockedHome()
        defer { withExtendedLifetime(local) {} }
        let folder = try directory.path == home.path ? local : Directory.openExisting(directory, privateOnly: true)
        let before = try folder.read(name)
        try validate(directory)
        try folder.checkIdentity()
        try folder.put(name, data, replacing: before)
    }

    /// Предпросмотр без записи. Пользователь выбирает родителя, не сам профиль.
    public func destination(for parent: URL?) throws -> URL {
        guard let parent else { return home }
        let target = parent.appendingPathComponent("Setka", isDirectory: true)
        try checkPath(target)
        guard try Directory.existing(parent) != nil,
              try parent.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true else {
            throw Failure.unavailable
        }
        let location = try Directory.existing(home)?.location() ?? Location()
        var reserved = location.known.keys.filter { $0 != target.path }
        if let projects = try WorkshopLocation(home: home).stored()?.root {
            reserved.append(projects.path)
        }
        for path in reserved {
            try checkOverlap(target, URL(fileURLWithPath: path, isDirectory: true))
        }
        if let folder = try Directory.existing(target, privateOnly: true) {
            try folder.checkDestination(location, isHome: false)
        }
        return target
    }

    private func sourcePair(_ original: Directory, _ state: SetkaState) throws -> (Pair, Pair) {
        let before = try original.pair()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // При первом открытии один или оба файла ещё могут отсутствовать.
        let pair: Pair = [
            try before[0] ?? encoder.encode(state.settings),
            try before[1] ?? encoder.encode(state.layout)
        ]
        guard try Self.checkedState(pair) == state else { throw Failure.changed }
        return (before, pair)
    }

    /// Снимок перед импортом. Перенос или переключение профиля не выполняются.
    public func backup(state: SetkaState) throws {
        let local = try lockedHome()
        defer { withExtendedLifetime(local) {} }
        let original = try Directory.openExisting(current())
        let (before, pair) = try sourcePair(original, state)
        _ = try snapshot(in: local, pair: pair, previous: [nil, nil], pointer: local.read(Self.pointer))
        try original.checkIdentity()
        guard try original.pair() == before, try current().path == original.url.path else {
            throw Failure.changed
        }
    }

    public func move(to parent: URL?, state: SetkaState) throws -> URL {
        let local = try lockedHome()
        let location = try local.location()
        let source = try current()
        let target = try destination(for: parent)
        guard source.path != target.path else { return source }
        let original = try Directory.openExisting(source)
        let (before, pair) = try sourcePair(original, state)
        var next = location
        next.known[source.path] = original.stamp(before)
        return try switchProfile(local, target, pair, next) {
            try original.checkIdentity()
            guard try original.pair() == before, try current().path == source.path else {
                throw Failure.changed
            }
        }
    }

    /// Явное действие человека. Внешний диск не открываем даже для чтения.
    public func recoverDefault() throws -> URL {
        let local = try lockedHome()
        let location = try local.location()
        guard location.active != nil else { return try current() }
        guard let id = location.snapshot else { throw Failure.damaged }
        let archive = try Directory.openExisting(home.appendingPathComponent(Self.backups), privateOnly: true)
        let snapshot = try Directory.openExisting(archive.url.appendingPathComponent(id.uuidString), privateOnly: true)
        let pair = try snapshot.pair()
        guard Self.hashes(pair) == location.snapshotHashes else { throw Failure.damaged }
        _ = try Self.checkedState(pair)
        return try switchProfile(local, home, pair, location) {}
    }

    private func lockedHome() throws -> Directory {
        if try Directory.existing(home) == nil {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        }
        let local = try Directory.openExisting(home)
        guard flock(local.fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure.busy }
        return local
    }

    private func checkPath(_ target: URL) throws {
        guard target.lastPathComponent == "Setka",
              !target.pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) else {
            throw Failure.unsafe
        }
        try checkOverlap(target, home)
    }

    /// Полка сверяет адреса по локальному указателю. Для этого диск с профилем
    /// не должен быть подключён, в том числе если профиль уже неактивен.
    func checkProjectOverlap(_ projects: URL) throws {
        try checkOverlap(projects, home)
        guard let location = try Directory.existing(home)?.location() else { return }
        var profiles = Set(location.known.keys)
        if let active = location.active { profiles.insert(active) }
        for path in profiles {
            try checkOverlap(projects, URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    private func checkOverlap(_ target: URL, _ other: URL) throws {
        let path = try Directory.path(target).lowercased()
        let base = try Directory.path(other).lowercased()
        guard path != base, !path.hasPrefix(base + "/"), !base.hasPrefix(path + "/") else {
            throw Failure.overlap
        }
    }

    private func snapshot(in local: Directory, pair: Pair, previous before: Pair,
                          pointer oldPointer: Data?) throws -> (UUID, Directory) {
        // Сохраняем исходную пару, прежнее содержимое назначения и указатель.
        let id = UUID()
        let snapshot = try local.child(Self.backups).child(id.uuidString, exclusive: true)
        for (index, name) in Self.files.enumerated() {
            if let data = pair[index] { try snapshot.put(name, data, replacing: nil) }
            if let previous = before[index] { try snapshot.put("previous-" + name, previous, replacing: nil) }
        }
        if let oldPointer { try snapshot.put(Self.pointer, oldPointer, replacing: nil) }
        guard try snapshot.pair() == pair else { throw Failure.write }
        return (id, snapshot)
    }

    private func switchProfile(_ local: Directory, _ target: URL, _ pair: Pair,
                               _ location: Location, recheck: () throws -> Void) throws -> URL {
        let isHome = target.path == home.path
        let folder = try isHome ? local : Directory.openExisting(target.deletingLastPathComponent())
            .child("Setka")
        try folder.checkDestination(location, isHome: isHome)
        let before = try folder.pair()
        let oldPointer = try local.read(Self.pointer)
        let (id, snapshot) = try snapshot(in: local, pair: pair, previous: before, pointer: oldPointer)

        var next = location
        next.active = isHome ? nil : target.path
        next.known[target.path] = folder.stamp(pair)
        next.snapshot = id
        next.snapshotHashes = Self.hashes(pair)
        let marker = try JSONEncoder().encode(next)
        var written: [Int] = []
        do {
            for index in Self.files.indices where before[index] != pair[index] {
                guard let data = pair[index] else { throw Failure.damaged }
                try folder.put(Self.files[index], data, replacing: before[index])
                written.append(index)
            }
            try recheck()
            try local.checkIdentity()
            try folder.checkIdentity()
            if !isHome { try folder.checkNames() }
            guard try folder.pair() == pair, try snapshot.pair() == pair else { throw Failure.write }
            // Последняя операция, единственная точка переключения.
            try local.put(Self.pointer, marker, replacing: oldPointer)
            return target
        } catch {
            for index in written.reversed() {
                let name = Self.files[index]
                if let previous = before[index] {
                    try? folder.put(name, previous, replacing: pair[index])
                } else if (try? folder.read(name)) == pair[index] {
                    _ = unlinkat(folder.fd, name, 0)
                }
            }
            throw error
        }
    }
}

extension ProfileStorage {
    /// Работает относительно дескриптора. Замена пути во время переноса не
    /// перенаправит уже начатые операции в другой каталог.
    final class Directory {
        let url: URL
        let fd: Int32
        let identity: String

        private init(_ url: URL, fd: Int32, info: stat) {
            self.url = url
            self.fd = fd
            // Номер устройства может поменяться после переподключения диска.
            identity = "\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
        }

        deinit { close(fd) }

        static func path(_ url: URL) throws -> String {
            let path = url.path
            guard url.isFileURL, url.baseURL == nil, (url.host ?? "").isEmpty, path.hasPrefix("/"),
                  !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  !url.pathComponents.contains(".."),
                  !url.pathComponents.contains(".") else { throw Failure.unsafe }
            // Публичные системные псевдонимы macOS. Пользовательские ссылки запрещены.
            if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { return "/private" + path }
            return path
        }

        static func existing(_ url: URL, privateOnly: Bool = false) throws -> Directory? {
            let descriptor = open(try path(url), O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            if descriptor < 0 && errno == ENOENT { return nil }
            guard descriptor >= 0 else { throw Failure.unsafe }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_uid == geteuid(),
                  info.st_mode & 0o700 == 0o700, info.st_mode & (privateOnly ? 0o077 : 0o022) == 0,
                  faccessat(descriptor, ".", R_OK | W_OK | X_OK, 0) == 0 else {
                close(descriptor)
                throw Failure.unsafe
            }
            return Directory(url, fd: descriptor, info: info)
        }

        static func openExisting(_ url: URL, privateOnly: Bool = false) throws -> Directory {
            guard let directory = try existing(url, privateOnly: privateOnly) else {
                throw Failure.unavailable
            }
            return directory
        }

        fileprivate func child(_ name: String, exclusive: Bool = false) throws -> Directory {
            guard mkdirat(fd, name, 0o700) == 0 || (!exclusive && errno == EEXIST) else {
                throw Failure.write
            }
            try checkIdentity()
            return try Self.openExisting(url.appendingPathComponent(name, isDirectory: true), privateOnly: true)
        }

        func checkIdentity() throws {
            guard try Self.openExisting(url).identity == identity else { throw Failure.unavailable }
        }

        fileprivate func stamp(_ pair: Pair) -> Stamp {
            Stamp(identity: identity, hashes: ProfileStorage.hashes(pair))
        }

        fileprivate func location() throws -> Location {
            guard let data = try read(ProfileStorage.pointer) else { return Location() }
            guard let value = try? JSONDecoder().decode(Location.self, from: data) else { throw Failure.damaged }
            return value
        }

        fileprivate func checkNames() throws {
            let entries = try FileManager.default.contentsOfDirectory(atPath: url.path)
            for entry in entries where !ProfileStorage.files.contains(entry) {
                // Finder may have visited a previously used folder. Preserve
                // its ordinary metadata file without reading or copying it.
                var info = stat()
                guard entry == ".DS_Store",
                      fstatat(fd, entry, &info, AT_SYMLINK_NOFOLLOW) == 0,
                      info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
                      info.st_nlink == 1 else { throw Failure.occupied }
            }
        }

        fileprivate func checkDestination(_ location: Location, isHome: Bool) throws {
            if !isHome { try checkNames() }
            let bytes = try pair()
            if let expected = location.known[url.path] {
                guard expected.identity == identity,
                      location.active == url.path || expected.hashes == ProfileStorage.hashes(bytes) else {
                    throw Failure.changed
                }
            } else if bytes.contains(where: { $0 != nil }) {
                throw Failure.occupied
            }
        }

        fileprivate func validateFiles(required: Bool = false) throws {
            for name in ProfileStorage.files {
                if let file = try openFile(name) { close(file) }
                else if required { throw Failure.unavailable }
            }
        }

        private func openFile(_ name: String) throws -> Int32? {
            var info = stat()
            if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw Failure.unsafe }
                return nil
            }
            guard info.st_mode & S_IFMT == S_IFREG else { throw Failure.unsafe }
            let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { throw Failure.unsafe }
            guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_nlink == 1, info.st_uid == geteuid(), info.st_mode & 0o022 == 0,
                  info.st_mode & 0o600 == 0o600, info.st_size <= ProfileStorage.limit else {
                close(file)
                throw Failure.unsafe
            }
            return file
        }

        func read(_ name: String) throws -> Data? {
            guard let file = try openFile(name) else { return nil }
            let stream = FileHandle(fileDescriptor: file, closeOnDealloc: false)
            defer { close(file) }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_size >= 0, info.st_size <= ProfileStorage.limit else {
                throw Failure.damaged
            }
            let bytes = try stream.read(upToCount: Int(info.st_size) + 1) ?? Data()
            guard bytes.count == info.st_size else { throw Failure.changed }
            return bytes
        }

        fileprivate func pair() throws -> Pair { try ProfileStorage.files.map { try read($0) } }

        /// Проверка временного файла выполняется до атомарной публикации.
        func put(_ name: String, _ bytes: Data, replacing previous: Data?) throws {
            let temp = "." + UUID().uuidString
            let file = openat(fd, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard file >= 0 else { throw Failure.write }
            defer {
                close(file)
                unlinkat(fd, temp, 0)
            }
            let stream = FileHandle(fileDescriptor: file, closeOnDealloc: false)
            try stream.write(contentsOf: bytes)
            try stream.synchronize()
            guard try read(temp) == bytes, try read(name) == previous,
                  renameatx_np(fd, temp, fd, name, previous == nil ? UInt32(RENAME_EXCL) : 0) == 0 else {
                throw Failure.write
            }
        }
    }
}
