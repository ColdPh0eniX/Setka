import Foundation

/// Only announces builds. The feed cannot choose a host, a command or an installation path.
public struct BetaRelease: Equatable, Sendable {
    public static let repository = "ColdPh0eniX/Setka"
    public let tag: String
    public let build: Int
    public let notes: String

    public var page: URL {
        URL(string: "https://github.com/\(Self.repository)/releases/tag/\(tag)")!
    }

    private struct Entry: Decodable {
        let tag: String
        let draft: Bool
        let prerelease: Bool
        let notes: String
        let files: [String]
    }

    static func latest(in data: Data) throws -> BetaRelease? {
        guard data.count <= 512 * 1024 else { throw FeedError.invalid }
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        let candidates: [BetaRelease] = entries.compactMap { entry in
            guard entry.prerelease, !entry.draft else { return nil }
            return candidate(tag: entry.tag, files: entry.files, notes: entry.notes, beta: true)
        }
        return candidates.max { $0.build < $1.build }
    }

    static func candidate(tag: String, files: [String], notes: String, beta: Bool) -> BetaRelease? {
        guard tag.utf8.count <= 64 else { return nil }
        let build: Int
        if beta {
            guard let match = tag.wholeMatch(of: /v([0-9]+\.[0-9]+\.[0-9]+)-beta\.([1-9][0-9]*)/),
                  let number = Int(match.2),
                  files.contains("Setka-\(tag.dropFirst())-arm64.zip") else { return nil }
            build = number
        } else {
            guard tag.wholeMatch(of: /v(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)/) != nil else { return nil }
            let numbers = files.compactMap { name -> Int? in
                guard name.utf8.count <= 128,
                      let match = name.wholeMatch(of: /Setka-([0-9]+\.[0-9]+\.[0-9]+)-([1-9][0-9]*)-arm64\.zip/),
                      match.1 == tag.dropFirst() else { return nil }
                return Int(match.2)
            }
            // A stable tag must identify exactly one ready build for this architecture.
            guard numbers.count == 1, let number = numbers.first else { return nil }
            build = number
        }
        return BetaRelease(tag: tag, build: build,
                           notes: notes.prefix(350).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public enum FeedError: LocalizedError {
        case noClient, unavailable, invalid, notPublic, privateUnavailable

        public var errorDescription: String? {
            switch self {
            case .noClient: L10n.text("Для закрытого канала нужен GitHub CLI.", "GitHub CLI is required for the private channel.")
            case .unavailable: L10n.text("Не удалось проверить выпуски на GitHub. Повтори попытку позже.", "Could not check for updates on GitHub. Try again later.")
            case .notPublic: L10n.text("Публичный канал обновлений пока недоступен.", "The public update channel is not available yet.")
            case .privateUnavailable: L10n.text("Не удалось проверить закрытые выпуски. Проверь интернет и доступ GitHub CLI к репозиторию.", "Could not check private releases. Check your connection and GitHub CLI access.")
            case .invalid: L10n.text("GitHub вернул неожиданные сведения о выпусках.", "GitHub returned unexpected release information.")
            }
        }
    }

    /// The official client handles authentication. Setka never reads or stores its credentials.
    public static func fetch() throws -> BetaRelease? {
        let executables = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        guard let executable = executables.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw FeedError.noClient
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = [
            "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "GH_PROMPT_DISABLED": "1",
            "GH_NO_UPDATE_NOTIFIER": "1", "GH_NO_EXTENSION_UPDATE_NOTIFIER": "1"
        ]
        let projection = """
        [.[] | select(.draft == false and .prerelease == true) |
        {tag: .tag_name, draft, prerelease, notes: ((.body // "")[0:350]),
        files: [.assets[] | select(.state == "uploaded") | .name]}]
        """
        process.arguments = ["api", "--hostname", "github.com", "--method", "GET",
                             "repos/\(repository)/releases?per_page=100", "--jq", projection]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 25, execute: timeout)
        defer { timeout.cancel() }
        var data = Data()
        let reader = pipe.fileHandleForReading
        defer { try? reader.close() }
        while let chunk = try reader.read(upToCount: 16_384), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= 512 * 1024 else {
                if process.isRunning { process.terminate() }
                throw FeedError.invalid
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw FeedError.privateUnavailable }
        do { return try latest(in: data) }
        catch { throw FeedError.invalid }
    }
}
