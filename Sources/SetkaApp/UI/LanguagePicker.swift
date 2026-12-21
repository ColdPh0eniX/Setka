import SwiftUI
import SetkaCore

struct LanguagePicker: View {
    @ObservedObject var state: AppState
    @Environment(\.setkaPalette) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "globe")
                .foregroundStyle(theme.textDim)
                .accessibilityHidden(true)
            Picker(L10n.text("Язык", "Language"), selection: Binding(
                get: { state.settings.interfaceLanguage },
                set: { choice in
                    guard choice != state.settings.interfaceLanguage else { return }
                    var fresh = state.settings
                    fresh.interfaceLanguage = choice
                    state.applySettings(fresh, persist: true)
                }
            )) {
                Text(L10n.text("Как на Mac", "System")).tag(InterfaceLanguage.system)
                Text("Русский").tag(InterfaceLanguage.ru)
                Text("English").tag(InterfaceLanguage.en)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .id(L10n.isEnglish)
            .fixedSize(horizontal: false, vertical: true)
            .tint(theme.accent)
            .accessibilityLabel(L10n.text("Язык интерфейса", "Interface language"))
        }
        .frame(maxWidth: 320, minHeight: 28, alignment: .leading)
        .help(L10n.text("Язык меняется сразу и сохраняется на этом Mac.",
                        "The language changes immediately and is saved on this Mac."))
    }
}
