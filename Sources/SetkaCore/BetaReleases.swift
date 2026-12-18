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
            guard entry.prerelease, !entry.draft, entry.tag.utf8.count <= 64,
                  let match = entry.tag.wholeMatch(of: /v([0-9]+\.[0-9]+\.[0-9]+)-beta\.([1-9][0-9]*)/),
                  let build = Int(match.2),
                  entry.files.contains("Setka-\(entry.tag.dropFirst())-arm64.zip") else { return nil }
            let notes = entry.notes.prefix(350).trimmingCharacters(in: .whitespacesAndNewlines)
            return BetaRelease(tag: entry.tag, build: build, notes: notes)
        }
        return candidates.max { $0.build < $1.build }
    }

    public enum FeedError: LocalizedError {
        case noClient, unavailable, invalid

        public var errorDescription: String? {
            switch self {
            case .noClient: "Для закрытого канала нужен GitHub CLI."
            case .unavailable: "Не удалось проверить выпуски. Проверь интернет и доступ GitHub CLI к закрытому репозиторию."
            case .invalid: "GitHub вернул неожиданные сведения о выпусках."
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
        guard process.terminationStatus == 0 else { throw FeedError.unavailable }
        do { return try latest(in: data) }
        catch { throw FeedError.invalid }
    }
}
