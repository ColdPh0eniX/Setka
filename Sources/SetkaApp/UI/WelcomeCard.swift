import AppKit
import SwiftUI
import SetkaCore

struct AgentPromptButton: View {
    @Environment(\.setkaPalette) private var theme
    @State private var copied: Bool?

    static func copyPrompt(to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(WorkshopGuide.agentPrompt, forType: .string)
    }

    var body: some View {
        Button {
            copied = Self.copyPrompt(to: .general)
        } label: {
            Label(caption, systemImage: copied == true ? "checkmark" : "doc.on.doc")
                .font(.ui(12, .semibold))
                .foregroundStyle(theme.accentLight)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Скопировать инструкцию для чата с агентом. Доступ к управлению не меняется.")
    }

    private var caption: String {
        switch copied {
        case true: "Скопировано. Вставь в чат"
        case false: "Не скопировано. Повторить"
        case nil: "Скопировать текст для агента"
        }
    }
}

struct WelcomeCard: View {
    @ObservedObject var state: AppState
    @Environment(\.setkaPalette) private var theme

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.62)
                    .contentShape(Rectangle())
                    .onTapGesture { state.closeWelcome() }
                    .accessibilityHidden(true)
                ViewThatFits(in: .vertical) {
                    contents.fixedSize(horizontal: false, vertical: true)
                    ScrollView { contents }
                }
                .frame(width: min(516, max(0, proxy.size.width - 36)))
                .background(theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(theme.accent.opacity(0.2)))
                .shadow(color: .black.opacity(0.34), radius: 25, y: 12)
                .padding(.vertical, 18)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Знакомство с Сеткой")
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                mark
                Spacer()
                Button("Пропустить") { state.closeWelcome() }
                    .font(.ui(13, .medium))
                    .foregroundStyle(theme.textDim)
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Закрыть знакомство (Esc)")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Добро пожаловать в Сетку")
                    .font(.display(31, .medium))
                    .foregroundStyle(theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text("Открывай Сетку из Dock. Чтобы добавить приложение, помести его в папку «Программы».")
                    .font(.ui(14))
                    .foregroundStyle(theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                tip("magnifyingglass", "Найди приложение", "Начни вводить название и нажми Enter.")
                tip("folder", "Собери папку", "Перетащи значок на другой и немного подержи.")
                tip("rectangle.stack", "Листай страницы", "Смахни вбок или нажми на точку под значками.")
            }
            workshop
            HStack {
                Label("Открыть снова в настройках по кнопке «?»", systemImage: "gearshape")
                    .font(.ui(12)).foregroundStyle(theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button { state.closeWelcome() } label: {
                    Text(state.settingsPreview == nil ? "Начать" : "Готово")
                        .font(.ui(14, .semibold))
                        .padding(.horizontal, 22)
                        .frame(height: 36)
                        .foregroundStyle(theme.background)
                        .background(theme.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
    }

    private var mark: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { col in
                        let center = row == 1 && col == 1
                        RoundedRectangle(cornerRadius: 3.2, style: .continuous)
                            .fill(center ? theme.accent : theme.champagne.opacity(0.34 + 0.12 * Double(row + col)))
                            .frame(width: 11, height: 11)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func tip(_ symbol: String, _ title: String, _ body: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(theme.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(14, .semibold)).foregroundStyle(theme.text)
                Text(body).font(.ui(13)).foregroundStyle(theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var workshop: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { state.settings.showWorkshop }, set: { enabled in
                var settings = state.settings
                settings.showWorkshop = enabled
                state.applySettings(settings, persist: true)
            })) {
                Text("Полка «Мастерская»")
                    .font(.ui(15, .semibold))
                    .foregroundStyle(theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            Text(state.settings.showWorkshop
                 ? (state.workshopApps.isEmpty
                    ? "Место для своих сборок и веб-прототипов. Полка появится внизу, когда ты добавишь первый ярлык."
                    : "Здесь собраны твои сборки и веб-прототипы. Если скрыть полку, ярлыки сохранятся.")
                 : "Полка скрыта. Ярлыки сохранятся, и ты сможешь вернуть их в настройках.")
                .font(.ui(13))
                .foregroundStyle(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
            if let error = state.persistenceError {
                Text(error).font(.ui(12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AgentPromptButton()
            Text("Вставь текст в чат с агентом, у которого есть доступ к Mac.")
                .font(.ui(12)).foregroundStyle(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
    }
}
