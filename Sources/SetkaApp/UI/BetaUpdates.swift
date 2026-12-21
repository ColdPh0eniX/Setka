import SwiftUI
import SetkaCore

/// Проверяем только при открытии. Интервал отсчитывается от ответа, без фонового таймера.
struct BetaCheckState {
    private var nextCheck: ContinuousClock.Instant?
    private(set) var offer: BetaRelease?

    // Changing languages can redraw the last result without clearing
    // an available update or causing another network request.
    private enum LastCheck {
        case none
        case checked(channel: UpdateChannel, empty: Bool)
        case failed(BetaRelease.FeedError?)
    }

    private var lastCheck = LastCheck.none

    var status: String {
        switch lastCheck {
        case .none:
            return L10n.text("Источник выпусков · GitHub", "Update source · GitHub")
        case .checked(let channel, let empty):
            if let offer {
                if channel == .beta {
                    return L10n.text("Доступна бета-сборка \(offer.build)", "Beta build \(offer.build) is available.")
                }
                let version = offer.tag.dropFirst()
                return L10n.text("Доступен релиз \(version) · сборка \(offer.build)",
                                 "Release \(version) (build \(offer.build)) is available.")
            }
            if channel == .release {
                return empty
                    ? L10n.text("Релизов для этого Mac пока нет.", "No releases are available for this Mac yet.")
                    : L10n.text("Новых релизов нет.", "No new releases.")
            }
            return empty
                ? L10n.text("В канале пока нет бета-сборок для этого Mac.", "No beta builds are available for this Mac yet.")
                : L10n.text("Новых бета-сборок нет.", "No new beta builds.")
        case .failed(let error):
            let message = error?.localizedDescription
                ?? L10n.text("Не удалось связаться с GitHub.", "Couldn’t connect to GitHub.")
            guard let offer else { return message }
            return message + L10n.text(" При последней проверке была доступна сборка \(offer.build).",
                                       " Build \(offer.build) was available at the last successful check.")
        }
    }

    func isDue(at now: ContinuousClock.Instant) -> Bool {
        guard let nextCheck else { return true }
        return now >= nextCheck
    }

    mutating func complete(_ result: Result<BetaRelease?, Error>, installedBuild: Int,
                           at now: ContinuousClock.Instant, channel: UpdateChannel = .beta) {
        switch result {
        case .success(let latest):
            nextCheck = now.advanced(by: .seconds(6 * 3600))
            offer = latest.flatMap { $0.build > installedBuild ? $0 : nil }
            lastCheck = .checked(channel: channel, empty: latest == nil)
        case .failure(let error):
            nextCheck = now.advanced(by: .seconds(5 * 60))
            lastCheck = .failed(error as? BetaRelease.FeedError)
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
        case "beta": L10n.text(" · Бета", " · Beta")
        case "release": L10n.text(" · Релиз", " · Release")
        default: ""
        }
        return L10n.text("\(version)\(suffix) · сборка \(build)", "\(version)\(suffix) · build \(build)")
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
        Section(L10n.text("Канал обновлений", "Update channel")) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(L10n.text("Канал обновлений", "Update channel"), selection: $updates.channel) {
                    Text(L10n.text("Релиз", "Release")).tag(UpdateChannel.release)
                    Text(L10n.text("Бета", "Beta")).tag(UpdateChannel.beta)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .help(L10n.text("Выбор канала не меняет установленную сборку.", "Selecting a channel doesn’t change your installed build."))
                Text(L10n.text("Установлена Сетка", "Installed · Setka") + " " + BetaUpdates.installedVersion)
                    .font(.callout)
            }
            HStack {
                Toggle(L10n.text("Проверять при открытии", "Check when opening"), isOn: $updates.automatic)
                    .help(L10n.text(
                        "Проверять на GitHub при открытии Сетки, до одного раза за шесть часов. После ошибки возможен повтор через пять минут.",
                        "Check GitHub when you open Setka, up to once every six hours. If a check fails, Setka can try again after five minutes."
                    ))
                Spacer()
                Button(L10n.text("Проверить", "Check")) { updates.check() }
                    .accessibilityLabel(L10n.text("Проверить обновления", "Check for updates"))
                    .disabled(updates.checking)
            }
            Text(updates.checking ? L10n.text("Проверяю выпуски…", "Checking for updates…") : updates.status)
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
                Link(L10n.text("Открыть выпуск на GitHub", "View release on GitHub"), destination: release.page)
            }
        }
    }
}
