import Combine
import SwiftUI
import SetkaCore

/// The panel owns navigation while it is visible. Never activate a selection on the grid behind it.
@MainActor
enum PageManagerInput {
    enum Command: Equatable {
        case turn(Int)
        case open
        case close
    }

    fileprivate static let commands = PassthroughSubject<Command, Never>()

    static func turn(by step: Int) {
        commands.send(.turn(step.signum()))
    }

    static func handleKey(_ event: NSEvent, editing: Bool) -> Bool {
        guard let command = command(for: event.keyCode, flags: event.modifierFlags, editing: editing)
        else { return false }
        commands.send(command)
        return true
    }

    nonisolated static func command(for key: UInt16, flags: NSEvent.ModifierFlags, editing: Bool) -> Command? {
        guard !editing, flags.isDisjoint(with: [.command, .control]) else { return nil }
        switch key {
        case 53: return .close
        case 36, 76: return .open
        case 123, 116: return .turn(-1)
        case 124, 121: return .turn(1)
        default: return nil
        }
    }
}

struct PageManagerView: View {
    @ObservedObject private var state = AppState.shared
    @Environment(\.setkaPalette) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: Int?
    @State private var editing: Int?
    @State private var draft = ""
    @FocusState private var nameFocused: Bool
    @GestureState private var translation: CGFloat = 0

    private var pages: [Page] { state.layout.pages }
    private var animation: Animation? {
        reduceMotion || state.settings.reduceMotion ? nil : .easeInOut(duration: 0.2)
    }

    var body: some View {
        GeometryReader { proxy in
            let strip = PageStrip(count: pages.count, selected: selection ?? state.currentPage,
                                  viewport: proxy.size)
            VStack(spacing: 18) {
                HStack(spacing: 12) {
                    Text(L10n.text("Страницы", "Pages")).font(.display(21, .semibold)).foregroundStyle(theme.text)
                    if !pages.isEmpty {
                        Text(L10n.text("\(strip.selected + 1) из \(strip.count)",
                                       "\(strip.selected + 1) of \(strip.count)"))
                            .font(.ui(13)).monospacedDigit().foregroundStyle(theme.textDim)
                    }
                    Spacer()
                    iconButton("xmark", label: L10n.text("Закрыть страницы", "Close pages")) { close() }
                }
                if pages.isEmpty {
                    Text(L10n.text("Пока нет страниц", "No pages yet")).font(.ui(14)).foregroundStyle(theme.textDim)
                } else {
                    screens(strip)
                    controls(strip)
                }
            }
            .frame(width: strip.width)
            .padding(22)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1))
            .shadow(color: theme.shadow(0.35), radius: 32, y: 12)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.text("Страницы", "Pages"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onReceive(PageManagerInput.commands) { command in
                guard state.showPageManager, editing == nil else { return }
                switch command {
                case .turn(let step): turn(step, strip)
                case .open: open(strip.selected)
                case .close: close()
                }
            }
            .onChange(of: pages.count) {
                if let editing, !pages.indices.contains(editing) { finishEditing(save: false) }
                selection = strip.selected
            }
        }
        .onDisappear { finishEditing() }
    }

    private func screens(_ strip: PageStrip) -> some View {
        let pages = self.pages
        return ZStack {
            ForEach(strip.visible, id: \.self) { index in
                let selected = index == strip.selected
                let frame = RoundedRectangle(cornerRadius: 16, style: .continuous)
                let page = pages[index]
                PageMiniature(plan: PageMiniaturePlan(page: page, settings: state.settings,
                                                      revision: state.iconRevision),
                              settings: state.settings, apps: state.appsByPath)
                    .frame(width: strip.screen.width, height: strip.screen.height)
                    .background(LinearGradient(colors: [theme.background, theme.raised.opacity(0.65)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                    .clipShape(frame)
                    .overlay(frame.strokeBorder(selected ? theme.accent : theme.border,
                                                lineWidth: selected ? 2 : 1))
                    .contentShape(frame)
                    .scaleEffect(selected ? 1 : 0.94)
                    .opacity(selected ? 1 : 0.62)
                    .offset(x: strip.offset(of: index) + (selected ? translation : 0))
                    .zIndex(selected ? 1 : 0)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(pageLabel(index, page: page))
                    .accessibilityValue(iconCount(page.nodes.count))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { open(index) }
                    .help(pageHint(selected: selected))
                    .onTapGesture { open(index) }
                    .gesture(reorderGesture(strip, enabled: selected))
            }
        }
        .frame(width: strip.width, height: strip.screen.height)
        .clipped()
        .contentShape(Rectangle())
        .animation(animation, value: strip.selected)
        .overlay {
            if strip.count > 1 {
                HStack {
                    iconButton("chevron.left", label: L10n.text("Предыдущая страница", "Previous page"),
                               disabled: strip.neighbor(-1) == nil) { turn(-1, strip) }
                    Spacer()
                    iconButton("chevron.right", label: L10n.text("Следующая страница", "Next page"),
                               disabled: strip.neighbor(1) == nil) { turn(1, strip) }
                }
                .padding(.horizontal, 12)
            }
        }
    }

    private func controls(_ strip: PageStrip) -> some View {
        let index = strip.selected
        let home = state.settings.homePage == index
        let page = pages[index]
        return HStack(spacing: 8) {
            iconButton(home ? "star.fill" : "star",
                       label: home ? L10n.text("Главная страница", "Home page")
                                   : L10n.text("Сделать главной", "Set as home page"),
                       highlighted: home) {
                finishEditing()
                if !home { state.setHomePage(index) }
            }
            if editing == index {
                TextField(L10n.text("Название страницы", "Page name"), text: $draft)
                    .textFieldStyle(.plain)
                    .font(.ui(14, .medium))
                    .foregroundStyle(theme.text)
                    .tint(theme.accent)
                    .focused($nameFocused)
                    .onSubmit { finishEditing() }
                    .onExitCommand { finishEditing(save: false) }
                    .onAppear { nameFocused = true }
                    .onChange(of: nameFocused) { if !nameFocused { finishEditing() } }
                iconButton("checkmark", label: L10n.text("Сохранить название", "Save name")) { finishEditing() }
            } else {
                Button {
                    draft = page.name ?? ""
                    editing = index
                    state.textEditingIsActive = true
                } label: {
                    HStack(spacing: 8) {
                        Text(page.name ?? L10n.text("Страница \(index + 1)", "Page \(index + 1)"))
                            .font(.ui(14, .medium)).foregroundStyle(theme.text)
                            .lineLimit(1).truncationMode(.tail)
                        Image(systemName: "pencil").foregroundStyle(theme.textDim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.text("Переименовать страницу", "Rename page"))
                .accessibilityLabel(L10n.text("Переименовать страницу \(index + 1)", "Rename page \(index + 1)"))
                .accessibilityValue(page.name ?? L10n.text("Без названия", "Untitled"))
                Spacer(minLength: 4)
                if strip.width > 450 {
                    Text(itemCount(page.nodes.count)).font(.ui(12)).foregroundStyle(theme.textDim)
                }
                if strip.count > 1 {
                    iconButton("arrow.left", label: L10n.text("Переместить страницу влево", "Move page left"),
                               disabled: strip.neighbor(-1) == nil) { move(strip, to: index - 1) }
                    iconButton("arrow.right", label: L10n.text("Переместить страницу вправо", "Move page right"),
                               disabled: strip.neighbor(1) == nil) { move(strip, to: index + 1) }
                }
            }
        }
        .frame(height: 32)
    }

    private func iconButton(_ symbol: String, label: String, disabled: Bool = false,
                            highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(highlighted ? theme.champagne : theme.text)
                .frame(width: 32, height: 32)
                .background(theme.raised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.32 : 1)
        .accessibilityLabel(label)
        .help(label)
    }

    private func pageHint(selected: Bool) -> String {
        guard selected else { return L10n.text("Открыть страницу", "Open page") }
        return L10n.text("Нажми, чтобы открыть. Перетащи на соседний экран, чтобы поменять порядок.",
                         "Click to open. Drag onto an adjacent page to reorder.")
    }

    private func iconCount(_ count: Int) -> String {
        L10n.text("Количество значков \(count)", count == 1 ? "1 icon" : "\(count) icons")
    }

    private func itemCount(_ count: Int) -> String {
        L10n.text("\(count) эл.", count == 1 ? "1 item" : "\(count) items")
    }

    private func pageLabel(_ index: Int, page: Page) -> String {
        var label = L10n.text("Открыть страницу \(index + 1)", "Open page \(index + 1)")
        if let name = page.name { label += ", \(name)" }
        if state.settings.homePage == index { label += L10n.text(", главная", ", home") }
        return label
    }

    private func finishEditing(save: Bool = true) {
        guard let index = editing else { return }
        editing = nil
        nameFocused = false
        state.textEditingIsActive = false
        if save, pages.indices.contains(index), draft != (pages[index].name ?? "") {
            state.renamePage(index, to: draft)
        }
    }

    private func close() {
        finishEditing()
        state.showPageManager = false
    }

    private func open(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        finishEditing()
        state.searchQuery = ""
        state.goToPage(index)
        state.showPageManager = false
    }

    private func turn(_ step: Int, _ strip: PageStrip) {
        guard let next = strip.neighbor(step) else { return }
        finishEditing()
        selection = next
    }

    private func move(_ strip: PageStrip, to target: Int) {
        guard pages.indices.contains(target), pages.indices.contains(strip.selected) else { return }
        finishEditing()
        if state.movePage(from: strip.selected, to: target) { selection = target }
    }

    private func reorderGesture(_ strip: PageStrip, enabled: Bool) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($translation) { value, offset, _ in
                let x = value.translation.width
                guard enabled, abs(x) > abs(value.translation.height),
                      strip.neighbor(x > 0 ? 1 : -1) != nil else { return }
                offset = min(max(x, -strip.screen.width * 0.42), strip.screen.width * 0.42)
            }
            .onEnded { value in
                if enabled, let target = strip.dropTarget(value.translation) { move(strip, to: target) }
            }
    }
}
