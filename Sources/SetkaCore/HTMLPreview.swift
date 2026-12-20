import Darwin
import Foundation

/// A web preview has exactly one local entry point. Its root never grants
/// permission to launch applications and cannot be extended with bindings.
enum HTMLPreview {
    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Developer/Setka", isDirectory: true)
    }

    /// Check the original spelling before URL conversion can collapse separators.
    /// This part is also used in status requests and never probes the target.
    static func project(for path: String, under root: URL) -> URL? {
        guard let parts = components(of: path, under: root),
              parts.count == 2, parts[1] == "index.html" else { return nil }
        guard isProject(parts[0]) else { return nil }
        return root.appendingPathComponent(parts[0], isDirectory: true)
    }

    static func isProject(_ project: String) -> Bool {
        !project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            project.utf8.first != UInt8(ascii: ".") && !project.lowercased().hasSuffix(".app") &&
            !project.utf8.contains(UInt8(ascii: ":"))
    }

    /// A filesystem splits on slash bytes, including before combining marks.
    static func components(of path: String, under root: URL) -> [String]? {
        let prefix = (root.path + "/").utf8
        guard path.utf8.count <= 4096, path.utf8.starts(with: prefix),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let parts = path.utf8.dropFirst(prefix.count)
            .split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return parts
    }

    /// Do not follow links in any component. Refuse FIFOs, aliases, hard links,
    /// executable files, and files writable by other users.
    static func readableFile(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var attrs = stat()
        guard fstat(fd, &attrs) == 0, attrs.st_mode & S_IFMT == S_IFREG,
              attrs.st_uid == geteuid(), attrs.st_nlink == 1, attrs.st_size > 0,
              attrs.st_mode & 0o133 == 0 else { return false }
        let url = URL(fileURLWithPath: path, isDirectory: false)
        return (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == false
    }

    static func allowsIcon(_ path: String, in project: URL) -> Bool {
        guard path.lowercased().hasSuffix(".png"), components(of: path, under: project) != nil else { return false }
        return readableFile(path)
    }
}

extension DevApps {
    /// Recheck immediately before handing the document to the browser. The
    /// browser, not Setka, interprets the page and its external resources.
    public static func permitsHTMLPreview(at url: URL) -> Bool {
        permitsHTMLPreview(at: url, under: HTMLPreview.root, selection: WorkshopLocation.active)
    }

    static func permitsHTMLPreview(at url: URL, under root: URL,
                                   selection: WorkshopLocation.Selection? = nil) -> Bool {
        guard url.isFileURL, url.baseURL == nil,
              url.absoluteString == URL(fileURLWithPath: url.path, isDirectory: false).absoluteString,
              HTMLPreview.project(for: url.path, under: root) != nil ||
                selection?.project(for: url.path, html: true) != nil else { return false }
        return HTMLPreview.readableFile(url.path)
    }
}
