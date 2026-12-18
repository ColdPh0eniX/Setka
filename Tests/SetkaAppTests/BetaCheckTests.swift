import Foundation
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

@Suite("Канал обновлений")
@MainActor struct UpdateChannelTests {
    @Test("Старая автопроверка сама по себе не включает бету на новой установке")
    func channelMigration() {
        #expect(UpdateChannel.restored(channel: nil, legacyAutomatic: nil) == .release)
        #expect(UpdateChannel.restored(channel: nil, legacyAutomatic: false) == .release)
        #expect(UpdateChannel.restored(channel: nil, legacyAutomatic: true) == .beta)
        #expect(UpdateChannel.restored(channel: "release", legacyAutomatic: true) == .release)
        #expect(UpdateChannel.restored(channel: "beta", legacyAutomatic: false) == .beta)
        #expect(UpdateChannel.restored(channel: "unknown", legacyAutomatic: true) == .release)
    }

    @Test("Релиз по умолчанию не опрашивает бета-канал. Оба выбора сохраняются")
    func persistChannelSeparatelyFromAutomaticChecks() async throws {
        let suite = "setka-checks-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = BetaUpdates(defaults: defaults) { channel in
            #expect(channel == .release)
            return BetaRelease(tag: "v1.0.0", build: 999, notes: "")
        }
        #expect(updates.channel == .release)
        let request = try #require(updates.check())
        await request.value
        #expect(updates.offer?.tag == "v1.0.0")
        #expect(updates.status.contains("релиз"))
        updates.checkIfDue()
        #expect(!updates.checking)
        updates.channel = .beta
        updates.automatic = false
        let restored = BetaUpdates(defaults: defaults) { _ in nil }
        #expect(restored.channel == .beta)
        #expect(!restored.automatic)
        restored.checkIfDue()
        #expect(!restored.checking)
        restored.channel = .release
        restored.automatic = true
        #expect(restored.checking)
        let again = BetaUpdates(defaults: defaults) { _ in nil }
        #expect(again.channel == .release)
        #expect(again.automatic)
    }

    @Test("Повторное включение автопроверки не переключает релиз на бету при перезапуске")
    func reenableAutomaticOnNewProfile() throws {
        let suite = "setka-checks-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = BetaUpdates(defaults: defaults) { _ in nil }
        #expect(first.channel == .release)
        first.automatic = false
        first.automatic = true
        let restored = BetaUpdates(defaults: defaults) { _ in nil }
        #expect(restored.channel == .release)
        #expect(restored.automatic)
    }

    @Test("После смены канала скрываются и старое предложение, и запоздалый ответ беты")
    func noBetaOfferOnRelease() async throws {
        let suite = "setka-checks-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let next = BetaRelease(tag: "v1.0.0-beta.99", build: BetaUpdates.build + 1, notes: "")
        let updates = BetaUpdates(defaults: defaults) { _ in next }
        updates.channel = .beta
        updates.automatic = false
        let first = try #require(updates.check())
        await first.value
        #expect(updates.offer == next)
        updates.channel = .release
        #expect(updates.offer == nil)
        updates.channel = .beta
        let pending = try #require(updates.check())
        updates.channel = .release
        #expect(pending.isCancelled)
        #expect(!updates.checking)
        updates.channel = .beta
        await pending.value
        #expect(!updates.checking)
        #expect(updates.offer == nil)
        updates.channel = .beta
        #expect(updates.offer == nil)
    }
}
