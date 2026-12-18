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
