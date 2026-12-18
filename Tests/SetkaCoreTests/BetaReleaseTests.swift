import Foundation
import Testing
@testable import SetkaCore

@Suite("Закрытый бета-канал Сетки")
struct BetaReleaseTests {
    private func entry(_ build: Int, draft: Bool = false, beta: Bool = true) -> [String: Any] {
        ["tag": "v0.9.3-beta.\(build)", "draft": draft, "prerelease": beta,
         "notes": "Проверка", "files": ["Setka-0.9.3-beta.\(build)-arm64.zip"]]
    }

    private func latest(_ entries: [[String: Any]]) throws -> BetaRelease? {
        try BetaRelease.latest(in: JSONSerialization.data(withJSONObject: entries))
    }

    @Test func highestReadyBetaAcrossUnsortedReleases() throws {
        let result = try latest([entry(9), entry(11, draft: true), entry(12, beta: false), entry(10), entry(7)])
        let chosen = try #require(result)
        #expect(chosen.build == 10)
        #expect(chosen.page.absoluteString == "https://github.com/ColdPh0eniX/Setka/releases/tag/v0.9.3-beta.10")
    }

    @Test func ignoresMismatchedAssetsAndExternalDestinations() throws {
        var wrongAsset = entry(9)
        wrongAsset["files"] = ["Setka-0.9.3-beta.8-arm64.zip"]
        var badTag = entry(9)
        badTag["tag"] = "v0.9.3-beta.9/../../other"
        var fakeLink = entry(9)
        fakeLink["tag"] = "https://example.org/v0.9.3-beta.9"
        #expect(try latest([wrongAsset, badTag, fakeLink]) == nil)
        #expect(try latest([]) == nil)
    }

    @Test func invalidResponseDoesNotMasqueradeAsUpToDate() {
        #expect(throws: (any Error).self) { try BetaRelease.latest(in: Data("{}".utf8)) }
        #expect(throws: (any Error).self) { try BetaRelease.latest(in: Data(repeating: 32, count: 524289)) }
    }
}

@Suite("Открытые выпуски Сетки")
struct PublicReleaseTests {
    private func release(_ tag: String, _ file: String, beta: Bool = false,
                         draft: Bool = false, state: String = "uploaded", size: Int = 1024) -> [String: Any] {
        ["tag_name": tag, "prerelease": beta, "draft": draft, "body": " Изменения ",
         "html_url": "https://example.org/other",
         "assets": [["name": file, "state": state, "size": size,
                     "browser_download_url": "https://example.org/file.zip"]]]
    }

    private func latest(_ entries: [[String: Any]], beta: Bool = false) throws -> BetaRelease? {
        try BetaRelease.latestPublic(in: JSONSerialization.data(withJSONObject: entries), beta: beta)
    }

    @Test func separatesChannelsAndGeneratesItsOwnLink() throws {
        let entries = [
            release("v0.9.4", "Setka-0.9.4-16-arm64.zip", draft: true),
            release("v0.9.4-beta.15", "Setka-0.9.4-beta.15-arm64.zip", beta: true),
            release("v0.9.3", "Setka-0.9.3-13-arm64.zip"),
            release("v0.9.2", "Setka-0.9.2-3-arm64.zip")
        ]
        let selected = try latest(entries)
        let stable = try #require(selected)
        #expect(stable.build == 13)
        #expect(stable.notes == "Изменения")
        #expect(stable.page.absoluteString == "https://github.com/ColdPh0eniX/Setka/releases/tag/v0.9.3")
        #expect(try latest(entries, beta: true)?.build == 15)
        #expect(try latest([], beta: false) == nil)
    }

    @Test func rejectsInvalidAndAmbiguousArchives() throws {
        let file = "Setka-0.9.3-13-arm64.zip"
        var ambiguous = release("v0.9.3", file)
        ambiguous["assets"] = [file, "Setka-0.9.3-14-arm64.zip"].map {
            ["name": $0, "state": "uploaded", "size": 1] as [String: Any]
        }
        let invalid = [
            ambiguous, release("v0.9.3", file, beta: true), release("v0.9.3", file, state: "starter"),
            release("v0.9.3", file, size: 0), release("v0.9.4", file), release("v0.9.3/../else", file),
            release("v0.9.3", "Setka-0.9.3-13-x86_64.zip"), release("v0.9.3", file + ".tmp"),
            release("v0.9.3", "Setka-0.9.3-013-arm64.zip"), release("v0.09.3", "Setka-0.09.3-13-arm64.zip"),
            release("v0.9.3-beta.20", "Setka-0.9.3-beta.20-arm64.zip"),
            release("v0.9.3-beta.20", "Setka-0.9.3-beta.20-arm64.zip", beta: true, draft: true)
        ]
        #expect(try latest(invalid) == nil)
        #expect(try latest(invalid, beta: true) == nil)
    }

    @Test func malformedAndOversizedPublicDataFailClosed() throws {
        #expect(throws: BetaRelease.FeedError.invalid) {
            try BetaRelease.latestPublic(in: Data("{}".utf8), beta: false)
        }
        #expect(throws: BetaRelease.FeedError.invalid) {
            try BetaRelease.latestPublic(in: Data(repeating: 32, count: BetaRelease.publicBodyLimit + 1), beta: true)
        }
        var entry = release("v1.0.0", "Setka-1.0.0-20-arm64.zip")
        entry["body"] = NSNull()
        #expect(try latest([entry])?.notes == "")
        entry["body"] = String(repeating: "A", count: 400)
        #expect(try latest([entry])?.notes.count == 350)
    }

    @Test func anonymousSessionAndStatusHandling() throws {
        let config = BetaRelease.publicConfiguration()
        #expect(config.urlCache == nil && config.urlCredentialStorage == nil)
        #expect(config.httpCookieStorage == nil && !config.httpShouldSetCookies)
        #expect(config.timeoutIntervalForResource <= 20)
        let endpoint = BetaRelease.publicFeedURL
        #expect(endpoint.absoluteString == "https://api.github.com/repos/ColdPh0eniX/Setka/releases?per_page=100")
        func response(_ code: Int, url: URL = BetaRelease.publicFeedURL, size: Int = 100) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: code, httpVersion: nil,
                            headerFields: ["Content-Type": "application/json", "Content-Length": String(size)])!
        }
        try BetaRelease.validatePublicResponse(response(200))
        #expect(throws: BetaRelease.FeedError.notPublic) {
            try BetaRelease.validatePublicResponse(response(404))
        }
        for code in [302, 401, 403, 429, 500] {
            #expect(throws: BetaRelease.FeedError.unavailable) {
                try BetaRelease.validatePublicResponse(response(code))
            }
        }
        #expect(throws: BetaRelease.FeedError.invalid) {
            try BetaRelease.validatePublicResponse(response(200, size: BetaRelease.publicBodyLimit + 1))
        }
        #expect(throws: BetaRelease.FeedError.invalid) {
            try BetaRelease.validatePublicResponse(response(404, url: URL(string: "https://example.org")!))
        }
    }
}
