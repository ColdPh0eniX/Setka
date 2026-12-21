import Darwin
import Foundation
import SetkaCore

struct ProfileProposal: Sendable {
    let before: SetkaState
    let directory: URL
    let revision: Int
    let preview: PortableImport
    var matched: Int { preview.matched }
    var missing: Int { preview.missing }
    var added: Int { preview.added }
}

enum TransferError: LocalizedError {
    case unavailable, pending, changed, overlap, access, invalid, exists, noScan

    var errorDescription: String? {
        switch self {
        case .unavailable:
            L10n.text("Не удалось проверить профиль. Проверь папку и права записи.",
                      "Couldn’t verify your profile. Check the folder and your write permissions.")
        case .pending:
            L10n.text("Сначала заверши изменение настроек или дождись окончания операции.",
                      "Finish editing your settings or wait for the current operation to complete.")
        case .changed:
            L10n.text("Данные изменились. Открой предварительный просмотр ещё раз.",
                      "The data has changed. Open the preview again.")
        case .overlap:
            L10n.text("Папка профиля должна быть отдельно от проектов и служебных данных.",
                      "Keep your profile folder separate from your projects and Setka’s local data.")
        case .access:
            L10n.text("Доступ к переносу профиля закрыт.", "Profile transfer is disabled.")
        case .invalid:
            L10n.text("Выбери обычный файл профиля JSON размером до 1 МБ без ссылок.",
                      "Choose a JSON profile up to 1 MB. Links aren’t supported.")
        case .exists:
            L10n.text("Выбери другое имя или папку. Сетка сохраняет только новый файл JSON.",
                      "Choose a different name or folder. Setka only saves to new JSON files.")
        case .noScan:
            L10n.text("Дождись появления приложений в Сетке.", "Wait for your apps to appear in Setka.")
        }
    }
}

enum ProfileTransfer {
    static func contains(_ parent: URL, _ item: URL) -> Bool {
        let root = path(parent).lowercased()
        let child = path(item).lowercased()
        return child == root || child.hasPrefix(root + "/")
    }

    private static func path(_ url: URL) -> String {
        let path = url.path
        return path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
    }

    private static func check(_ url: URL) throws {
        guard url.isFileURL, (url.host ?? "").isEmpty, url.pathExtension.lowercased() == "json",
              !url.pathComponents.contains(".."), !url.pathComponents.contains("."),
              !url.path.utf8.contains(0), !url.lastPathComponent.contains("/") else { throw TransferError.invalid }
    }

    static func exchange(home: URL, create: Bool) throws -> URL {
        let root = home.appendingPathComponent("Transfers", isDirectory: true)
        let fd = open(path(home), O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw TransferError.access }
        defer { close(fd) }
        if create, mkdirat(fd, "Transfers", 0o700) != 0, errno != EEXIST { throw TransferError.access }
        var info = stat()
        guard fstatat(fd, "Transfers", &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
              info.st_mode & 0o077 == 0 else { throw TransferError.access }
        return root
    }

    static func read(_ url: URL, forAgent: Bool = false) throws -> Data {
        try check(url)
        let fd = open(path(url), O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw TransferError.invalid }
        let stream = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? stream.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              !forAgent || info.st_uid == geteuid(), info.st_nlink == 1, info.st_size > 0,
              info.st_size <= PortableProfile.maximumBytes,
              let data = try stream.read(upToCount: PortableProfile.maximumBytes + 1),
              data.count == info.st_size else { throw TransferError.invalid }
        return data
    }

    static func write(_ data: Data, to url: URL) throws {
        try check(url)
        let folder = open(path(url.deletingLastPathComponent()), O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard folder >= 0 else { throw TransferError.exists }
        defer { close(folder) }
        let name = url.lastPathComponent
        let fd = openat(folder, name, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw TransferError.exists }
        let stream = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? stream.close() }
        do {
            try stream.write(contentsOf: data)
            try stream.synchronize()
            try stream.seek(toOffset: 0)
            guard try stream.read(upToCount: data.count + 1) == data else { throw TransferError.invalid }
        } catch {
            var a = stat(), b = stat()
            if fstat(fd, &a) == 0, fstatat(folder, name, &b, AT_SYMLINK_NOFOLLOW) == 0,
               a.st_dev == b.st_dev, a.st_ino == b.st_ino { _ = unlinkat(folder, name, 0) }
            throw error
        }
    }
}
