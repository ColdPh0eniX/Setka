import SwiftUI
import SetkaCore

/// Проверяем только при открытии. Интервал отсчитывается от ответа, без фонового таймера.
struct BetaCheckState {
    private var nextCheck: ContinuousClock.Instant?
    private(set) var status = "Источник выпусков · GitHub"
    private(set) var offer: BetaRelease?

    func isDue(at now: ContinuousClock.Instant) -> Bool {
        guard let nextCheck else { return true }
        return now >= nextCheck
    }

    mutating func complete(_ result: Result<BetaRelease?, Error>, installedBuild: Int,
                           at now: ContinuousClock.Instant, channel: UpdateChannel = .beta) {
        switch result {
        case .success(let latest):
            nextCheck = now.advanced(by: .seconds(6 * 3600))
            if let latest, latest.build > installedBuild {
                offer = latest
                status = channel == .beta
                    ? "Доступна бета-сборка \(latest.build)"
                    : "Доступен релиз \(latest.tag.dropFirst()) · сборка \(latest.build)"
            } else {
                offer = nil
                if channel == .release {
                    status = latest == nil ? "Релизов для этого Mac пока нет." : "Новых релизов нет."
                } else {
                    status = latest == nil ? "В канале пока нет бета-сборок для этого Mac." : "Новых бета-сборок нет."
                }
            }
        case .failure(let error):
            nextCheck = now.advanced(by: .seconds(5 * 60))
            status = (error as? BetaRelease.FeedError)?.localizedDescription
                ?? "Не удалось связаться с GitHub."
            if let offer {
                status += " При последней проверке была доступна сборка \(offer.build)."
            }
        }
    }
}

enum UpdateChannel: String, Sendable {
    case release, beta

    /// A missing legacy key is not an opt-in. The old app checked betas by
    /// default, but only wrote this preference after an explicit toggle.
    static func restored(channel: String?, legacyAutomatic: Bool?) -> Self {
        if let channel { return Self(rawValue: channel) ?? .release }
        return legacyAutomatic == true ? .beta : .release
    }
}

@MainActor
final class BetaUpdates: ObservableObject {
    static let shared = BetaUpdates(defaults: .standard)

    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    // The channel is a preference for future updates, independent of this binary.
    static var installedVersion: String {
        versionLabel(version: version, build: build,
                     stage: Bundle.main.object(forInfoDictionaryKey: "SetkaBuildStage") as? String)
    }

    static func versionLabel(version: String, build: Int, stage: String?) -> String {
        let suffix = switch stage {
        case "beta": " · Бета"
        case "release": " · Релиз"
        default: ""
        }
        return "\(version)\(suffix) · сборка \(build)"
    }

    private let defaults: UserDefaults
    private let fetch: @Sendable (UpdateChannel) async throws -> BetaRelease?
    private var revision: UInt = 0
    private var activeCheck: Task<Void, Never>?
    private static let channelKey = "updateChannel"
    private static let automaticKey = "automaticBetaChecks"

    @Published private(set) var checking = false
    @Published private var state = BetaCheckState()
    var status: String { state.status }
    var offer: BetaRelease? { state.offer }

    @Published var channel: UpdateChannel {
        didSet {
            guard oldValue != channel else { return }
            defaults.set(channel.rawValue, forKey: Self.channelKey)
            revision &+= 1
            activeCheck?.cancel()
            activeCheck = nil
            checking = false
            state = BetaCheckState()
        }
    }

    @Published var automatic: Bool {
        didSet {
            defaults.set(automatic, forKey: Self.automaticKey)
            if automatic { checkIfDue() }
        }
    }

    init(defaults: UserDefaults, fetch: @escaping @Sendable (UpdateChannel) async throws -> BetaRelease? = { channel in
        do {
            return try await BetaRelease.fetchPublic(beta: channel == .beta)
        } catch BetaRelease.FeedError.notPublic where channel == .beta {
            // Only an explicit beta opt-in can fall back to the private GitHub CLI.
            try Task.checkCancellation()
            return try await Task.detached(priority: .utility) { try BetaRelease.fetch() }.value
        }
    }) {
        self.defaults = defaults
        self.fetch = fetch
        let saved = defaults.object(forKey: Self.automaticKey) as? Bool
        channel = .restored(channel: defaults.string(forKey: Self.channelKey), legacyAutomatic: saved)
        automatic = saved ?? true
        // Migrate once. A later change of the automatic switch is not a beta opt-in.
        if defaults.string(forKey: Self.channelKey) != channel.rawValue {
            defaults.set(channel.rawValue, forKey: Self.channelKey)
        }
    }

    func checkIfDue() {
        guard automatic, state.isDue(at: .now) else { return }
        check()
    }

    @discardableResult
    func check() -> Task<Void, Never>? {
        guard !checking else { return nil }
        let requested = channel, requestRevision = revision
        checking = true
        let task = Task(priority: .utility) {
            defer {
                if requestRevision == revision {
                    activeCheck = nil
                    checking = false
                }
            }
            guard !Task.isCancelled else { return }
            let result: Result<BetaRelease?, Error>
            do { result = .success(try await fetch(requested)) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, requestRevision == revision, requested == channel else { return }
            state.complete(result, installedBuild: Self.build, at: .now, channel: requested)
        }
        activeCheck = task
        return task
    }
}

struct UpdateChannelSection: View {
    @ObservedObject private var updates = BetaUpdates.shared

    var body: some View {
        Section("Канал обновлений") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Канал обновлений", selection: $updates.channel) {
                    Text("Релиз").tag(UpdateChannel.release)
                    Text("Бета").tag(UpdateChannel.beta)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .help("Выбор канала не меняет установленную сборку.")
                Text("Установлена Сетка \(BetaUpdates.installedVersion)")
                    .font(.callout)
            }
            HStack {
                Toggle("Проверять при открытии", isOn: $updates.automatic)
                    .help("Проверять на GitHub при открытии Сетки, до одного раза за шесть часов. После ошибки возможен повтор через пять минут.")
                Spacer()
                Button("Проверить") { updates.check() }
                    .accessibilityLabel("Проверить обновления")
                    .disabled(updates.checking)
            }
            Text(updates.checking ? "Проверяю выпуски…" : updates.status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let release = updates.offer {
                if !release.notes.isEmpty {
                    Text(verbatim: release.notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(5)
                }
                Link("Открыть выпуск на GitHub", destination: release.page)
            }
        }
    }
}
