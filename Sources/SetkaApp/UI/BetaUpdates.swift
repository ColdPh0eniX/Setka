import SwiftUI
import SetkaCore

@MainActor
final class BetaUpdates: ObservableObject {
    static let shared = BetaUpdates()

    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    @Published private(set) var checking = false
    @Published private(set) var status = "Источник выпусков · GitHub"
    @Published private(set) var offer: BetaRelease?
    @Published var automatic = UserDefaults.standard.object(forKey: "automaticBetaChecks") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "automaticBetaChecks")
            if automatic { check() }
        }
    }

    private var lastAttempt: Date?

    func checkIfDue() {
        guard automatic else { return }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 6 * 3600 { return }
        check()
    }

    func check() {
        guard !checking else { return }
        checking = true
        lastAttempt = Date()
        offer = nil
        Task {
            defer { checking = false }
            do {
                let latest = try await Task.detached(priority: .utility) {
                    try BetaRelease.fetch()
                }.value
                guard let latest else {
                    status = "В канале пока нет бета-сборок для этого Mac."
                    return
                }
                if latest.build > Self.build {
                    status = "Доступна бета-сборка \(latest.build)"
                    offer = latest
                } else {
                    status = "Новых бета-сборок нет."
                }
            } catch {
                status = (error as? BetaRelease.FeedError)?.localizedDescription
                    ?? "Не удалось связаться с GitHub."
            }
        }
    }
}

struct BetaUpdateSection: View {
    @ObservedObject private var updates = BetaUpdates.shared

    var body: some View {
        Section("Обновления") {
            LabeledContent("Канал", value: "Бета · \(BetaUpdates.version) (\(BetaUpdates.build))")
            Toggle("Проверять при открытии", isOn: $updates.automatic)
                .help("Сетка обращается к закрытым выпускам GitHub при открытии, раз в шесть часов или реже.")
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
