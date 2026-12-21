import AppKit
import SwiftUI
import SetkaCore

struct AgentPromptButton: View {
    @Environment(\.setkaPalette) private var theme
    @State private var copied: Bool?
    @State private var attempt = 0

    static func copyPrompt(to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(WorkshopGuide.agentPrompt, forType: .string)
    }

    var body: some View {
        Button {
            copied = Self.copyPrompt(to: .general)
            attempt &+= 1
        } label: {
            ZStack {
                Label(copyLabel, systemImage: "doc.on.doc").hidden()
                Label(caption, systemImage: copied == true ? "checkmark" : "doc.on.doc")
            }
                .font(.ui(12, .semibold))
                .foregroundStyle(theme.accentLight)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(theme.accent.opacity(0.10), in: Capsule(style: .circular))
                .overlay(Capsule(style: .circular).strokeBorder(theme.accent.opacity(0.3)))
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .help(L10n.text("Копирует текст в буфер обмена. Права агента не меняются.", "Copies the prompt to the clipboard. Your agent’s permissions stay the same."))
        .onChange(of: L10n.isEnglish) { copied = nil }
        .task(id: attempt) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            copied = nil
        }
    }

    private var copyLabel: String {
        L10n.text("Скопировать текст для агента", "Copy prompt for your agent")
    }

    private var caption: String {
        switch copied {
        case true: L10n.text("Скопировано. Вставь в чат", "Copied. Paste in chat")
        case false: L10n.text("Не скопировано. Повторить", "Copy failed. Try again")
        case nil: copyLabel
        }
    }
}

enum TourTarget: Hashable {
    case search, dots, pages, shelf, settings, shelfPrompt
}

struct TourAnchors: PreferenceKey {
    static var defaultValue: [TourTarget: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [TourTarget: Anchor<CGRect>], nextValue: () -> [TourTarget: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

extension View {
    func tourTarget(_ target: TourTarget, visible: Bool = true) -> some View {
        transformAnchorPreference(key: TourAnchors.self, value: .bounds) { anchors, frame in
            if visible { anchors[target] = frame }
        }
    }
}

/// All coordinates belong to the overlay, including when a display has a negative origin.
struct TourPlacement {
    let target: TourTarget
    let ring: CGRect
    let panel: CGRect
    let below: Bool

    static func resolve(_ step: WelcomeStep, anchors: [TourTarget: CGRect], size: CGSize) -> Self? {
        let options: [TourTarget] = switch step {
        case .intro: []
        case .search: [.search]
        case .pages: [.dots, .pages]
        case .workshop: [.shelf, .settings]
        }
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
        for key in options {
            guard let frame = anchors[key], !frame.isEmpty, screen.contains(frame) else { continue }
            let ring = frame.insetBy(dx: -6, dy: -6).intersection(screen)
            let below = ring.midY < size.height / 2
            let width = min(392, size.width - 32)
            let x = min(max(16, ring.midX - width / 2), size.width - width - 16)
            let y = below ? ring.maxY + 36 : 16
            let height = (below ? size.height - 16 : ring.minY - 36) - y
            guard width > 0, height > 130 else { continue }
            return Self(target: key, ring: ring,
                        panel: CGRect(x: x, y: y, width: width, height: height), below: below)
        }
        return nil
    }
}

private struct TourShade: Shape {
    let ring: CGRect
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let radius = min(23, ring.height / 2)
        path.addRoundedRect(in: ring, cornerSize: CGSize(width: radius, height: radius), style: .circular)
        return path
    }
}

struct WelcomeCard: View {
    @ObservedObject var state: AppState
    let targets: [TourTarget: CGRect]
    var icon: NSImage?
    @Environment(\.setkaPalette) private var theme
    @AccessibilityFocusState private var focusedStep: WelcomeStep?

    var body: some View {
        GeometryReader { proxy in
            let layout = TourPlacement.resolve(state.welcomeStep, anchors: targets, size: proxy.size)
            ZStack {
                if state.welcomeStorage {
                    Color.black.opacity(0.62)
                        .contentShape(Rectangle())
                        .onTapGesture { if !state.storageBusy { state.welcomeStorage = false } }
                        .accessibilityHidden(true)
                    StorageView(state: state) { state.welcomeStorage = false }
                        .frame(width: min(458, max(0, proxy.size.width - 36)),
                               height: min(690, max(0, proxy.size.height - 32)))
                        .background(theme.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(theme.accent.opacity(0.28)).allowsHitTesting(false))
                        .shadow(color: theme.shadow(0.35), radius: 22, y: 8)
                } else if let layout {
                    TourShade(ring: layout.ring)
                        .fill(.black.opacity(0.65), style: FillStyle(eoFill: true))
                        .accessibilityHidden(true)
                    Path(roundedRect: layout.ring, cornerRadius: min(23, layout.ring.height / 2), style: .circular)
                        .stroke(theme.accent, lineWidth: 2)
                        .accessibilityHidden(true)
                    if layout.target == .shelf, let button = targets[.shelfPrompt] {
                        // Only the copy action crosses the modal boundary. Keep app icons inert.
                        AgentPromptButton()
                            .frame(width: button.width, height: button.height)
                            .position(x: button.midX, y: button.midY)
                    }
                    Image(systemName: layout.below ? "arrow.up" : "arrow.down")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .position(x: pointerX(for: layout),
                                  y: layout.below ? layout.ring.maxY + 18 : layout.ring.minY - 18)
                        .accessibilityHidden(true)
                    panel(target: layout.target)
                        .frame(width: layout.panel.width, height: layout.panel.height,
                               alignment: layout.below ? .top : .bottom)
                        .position(x: layout.panel.midX, y: layout.panel.midY)
                } else {
                    Color.black.opacity(0.62).accessibilityHidden(true)
                    panel(target: nil)
                        .frame(width: min(458, max(0, proxy.size.width - 36)))
                        .padding(.vertical, 16)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(state.welcomeStorage
                            ? L10n.text("Хранение данных", "Data Storage")
                            : L10n.text("Знакомство с Сеткой", "Setka tour"))
        .onChange(of: state.welcomeStep, initial: true) { _, step in focusedStep = step }
        .onChange(of: state.welcomeStorage) { _, open in
            focusedStep = open ? nil : state.welcomeStep
        }
    }

    private func pointerX(for layout: TourPlacement) -> CGFloat {
        guard layout.target == .shelf, let copy = targets[.shelfPrompt] else { return layout.ring.midX }
        return min(layout.panel.maxX - 30, max(layout.panel.minX + 30, copy.midX))
    }

    private func panel(target: TourTarget?) -> some View {
        ViewThatFits(in: .vertical) {
            content(target: target).fixedSize(horizontal: false, vertical: true)
            ScrollView { content(target: target) }
        }
        .background(theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(theme.accent.opacity(0.28)))
        .shadow(color: theme.shadow(0.35), radius: 22, y: 8)
    }

    private func content(target: TourTarget?) -> some View {
        let step = state.welcomeStep
        let final = step == .workshop
        let number = L10n.text("Шаг \(step.rawValue) из 3", "Step \(step.rawValue) of 3")
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                if step == .intro {
                    SetkaBadge(icon: icon)
                } else {
                    HStack(spacing: 5) {
                        ForEach(1...3, id: \.self) { i in
                            Capsule(style: .circular).fill(theme.accent.opacity(i <= step.rawValue ? 1 : 0.22))
                                .frame(width: 17, height: 4)
                        }
                        Text(number).font(.ui(12, .medium)).foregroundStyle(theme.textDim).padding(.leading, 6)
                    }.accessibilityHidden(true)
                }
                Spacer()
                if !final {
                    Button(L10n.text("Пропустить", "Skip")) { state.closeWelcome() }
                        .font(.ui(13, .medium)).foregroundStyle(theme.textDim)
                        .buttonStyle(.plain)
                        .help(L10n.text("Закрыть знакомство (Esc)", "Close the tour (Esc)"))
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.ui(step == .intro ? 26 : 21, .semibold)).foregroundStyle(theme.text)
                    .accessibilityLabel(step == .intro ? title : "\(number). \(title)")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($focusedStep, equals: step)
                switch step {
                case .intro:
                    LanguagePicker(state: state)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    paragraph(L10n.text("Открывай Сетку из Dock. ", "Open Setka from the Dock. ") + SetkaIntroduction.add)
                    paragraph(L10n.text("За три шага покажу поиск, страницы и полку для твоих проектов. Попробовать их можно сразу после показа.",
                                        "Explore search, pages and the project shelf in three steps. Then try them yourself."))
                case .search:
                    paragraph(SetkaIntroduction.search)
                    paragraph(L10n.text("Щёлкать по полю поиска не нужно.", "You don’t need to click the search field first."))
                case .pages:
                    paragraph(target == .dots ? SetkaIntroduction.pages : SetkaIntroduction.pageManager)
                    paragraph(SetkaIntroduction.folders)
                case .workshop:
                    paragraph(target == .shelf ? SetkaIntroduction.workshop : SetkaIntroduction.settings)
                    workshopSwitch
                }
            }
            if step == .intro || final {
                Text(SetkaIntroduction.replay)
                    .font(.ui(12)).foregroundStyle(theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if step == .intro {
                    Button { state.welcomeStorage = true } label: {
                        Label(L10n.text("Хранение данных", "Data Storage"), systemImage: "folder")
                            .font(.ui(13, .medium))
                            .foregroundStyle(theme.accentLight)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.text("Выбрать папку или перенести настройки с другого Mac. Можно сделать и позже.",
                                    "Choose a folder or import settings from another Mac. You can do this later."))
                    .accessibilityHint(L10n.text("Можно настроить сейчас или позже в настройках", "You can do this now or later in Settings"))
                } else {
                    Button { state.previousWelcome() } label: {
                        Label(L10n.text("Назад", "Back"), systemImage: "chevron.left").font(.ui(13, .medium))
                            .foregroundStyle(theme.text)
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button { state.advanceWelcome() } label: {
                    HStack(spacing: 8) {
                        Text(nextButtonTitle)
                        if !final { Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)) }
                    }
                    .font(.ui(14, .semibold))
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .foregroundStyle(theme.onAccent)
                    .background(theme.accent, in: Capsule(style: .circular))
                    .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(step == .intro ? 24 : 20)
    }

    private var nextButtonTitle: String {
        switch state.welcomeStep {
        case .intro: L10n.text("Показать за 3 шага", "Take the 3-step tour")
        case .workshop: L10n.text("Готово", "Done")
        case .search, .pages: L10n.text("Далее", "Next")
        }
    }

    private var title: String {
        switch state.welcomeStep {
        case .intro: L10n.text("Добро пожаловать в Сетку", "Welcome to Setka")
        case .search: L10n.text("Поиск приложений", "Find apps")
        case .pages: L10n.text("Страницы и папки", "Pages and folders")
        case .workshop: L10n.text("Полка «Мастерская»", "Workshop shelf")
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text).font(.ui(14)).lineSpacing(2).foregroundStyle(theme.textDim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var workshopSwitch: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { state.settings.showWorkshop }, set: { enabled in
                var settings = state.settings
                settings.showWorkshop = enabled
                state.applySettings(settings, persist: true)
            })) {
                Text(L10n.text("Показывать полку", "Show shelf")).font(.ui(14, .semibold))
                    .foregroundStyle(theme.text).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            if let error = state.persistenceError {
                Text(error).font(.ui(12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.settings.showWorkshop && targets[.shelfPrompt] == nil { AgentPromptButton() }
        }
        .padding(.top, 4)
    }
}
