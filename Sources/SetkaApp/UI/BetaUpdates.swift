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
                           at now: ContinuousClock.Instant) {
        switch result {
        case .success(let latest):
            nextCheck = now.advanced(by: .seconds(6 * 3600))
            if let latest, latest.build > installedBuild {
                offer = latest
                status = "Доступна бета-сборка \(latest.build)"
            } else {
                offer = nil
                status = latest == nil
                    ? "В канале пока нет бета-сборок для этого Mac."
                    : "Новых бета-сборок нет."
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

@MainActor
final class BetaUpdates: ObservableObject {
    static let shared = BetaUpdates()

    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    @Published private(set) var checking = false
    @Published private var state = BetaCheckState()
    var status: String { state.status }
    var offer: BetaRelease? { state.offer }
    @Published var automatic = UserDefaults.standard.object(forKey: "automaticBetaChecks") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "automaticBetaChecks")
            if automatic { checkIfDue() }
        }
    }

    func checkIfDue() {
        guard automatic, state.isDue(at: .now) else { return }
        check()
    }

    func check() {
        guard !checking else { return }
        checking = true
        Task {
            let result = await Task.detached(priority: .utility) {
                try BetaRelease.fetch()
            }.result
            state.complete(result, installedBuild: Self.build, at: .now)
            checking = false
        }
    }
}

struct BetaUpdateSection: View {
    @ObservedObject private var updates = BetaUpdates.shared

    var body: some View {
        Section("Обновления") {
            LabeledContent("Канал", value: "Бета · \(BetaUpdates.version) (\(BetaUpdates.build))")
            Toggle("Проверять при открытии", isOn: $updates.automatic)
                .help("При открытии Сетка проверяет выпуски на GitHub, если прошло шесть часов с успешной проверки или пять минут после ошибки.")
            VStack(alignment: .leading, spacing: 6) {
                Text(updates.checking ? "Проверяю выпуски…" : updates.status)
                    .font(.callout)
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
                Button("Проверить обновления") { updates.check() }
                    .disabled(updates.checking)
            }
        }
    }
}
