import Testing
@testable import SetkaApp
@testable import SetkaCore

@Suite("Автоматическая проверка бета-выпусков")
struct BetaCheckTests {
    private let newer = BetaRelease(tag: "v1.0.0-beta.9", build: 9, notes: "Обновление")

    @Test("Первая ошибка разрешает повтор при открытии через пять минут")
    func retryAfterFailure() {
        var state = BetaCheckState()
        let start = ContinuousClock.now
        #expect(state.isDue(at: start))
        state.complete(.failure(BetaRelease.FeedError.unavailable), installedBuild: 8, at: start)
        #expect(state.offer == nil)
        #expect(!state.isDue(at: start.advanced(by: .seconds(299))))
        #expect(state.isDue(at: start.advanced(by: .seconds(300))))
    }

    @Test("Ошибка сохраняет известное предложение и успешный повтор сбрасывает интервал")
    func retainOfferUntilSuccess() {
        var state = BetaCheckState()
        let start = ContinuousClock.now
        state.complete(.success(newer), installedBuild: 8, at: start)
        #expect(state.offer == newer)
        #expect(!state.isDue(at: start.advanced(by: .seconds(21_599))))
        let retry = start.advanced(by: .seconds(21_600))
        #expect(state.isDue(at: retry))
        state.complete(.failure(BetaRelease.FeedError.unavailable), installedBuild: 8, at: retry)
        #expect(state.offer == newer)
        #expect(state.status.contains("9"))
        #expect(!state.isDue(at: retry.advanced(by: .seconds(299))))
        let recovery = retry.advanced(by: .seconds(300))
        #expect(state.isDue(at: recovery))
        state.complete(.success(nil), installedBuild: 8, at: recovery)
        #expect(state.offer == nil)
        #expect(!state.isDue(at: recovery.advanced(by: .seconds(21_599))))
        #expect(state.isDue(at: recovery.advanced(by: .seconds(21_600))))
    }

    @Test("Успешная проверка убирает предложение при равном или меньшем номере", arguments: [7, 8])
    func removeObsoleteOffer(build: Int) {
        var state = BetaCheckState()
        let start = ContinuousClock.now
        state.complete(.success(newer), installedBuild: 8, at: start)
        let latest = BetaRelease(tag: "v1.0.0-beta.\(build)", build: build, notes: "")
        state.complete(.success(latest), installedBuild: 8, at: start.advanced(by: .seconds(3)))
        #expect(state.offer == nil)
        #expect(state.status == "Новых бета-сборок нет.")
    }
}
