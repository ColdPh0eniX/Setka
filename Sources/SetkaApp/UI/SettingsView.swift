import SwiftUI
import SetkaCore

/// Встроенная панель настроек. Размеры сетки сохраняются по кнопке «Применить».
struct SettingsView: View {
    @Environment(\.setkaPalette) private var theme
    @ObservedObject var state: AppState
    let close: () -> Void
    let chooseBackgroundImage: () -> Void
    @State private var confirmRebuild: RebuildKind?
    @State private var saveFailed = false
    @State private var detailed = false
    @State var editingTheme = false
    @State var editingStorage = false

    private var editing: Bool { editingTheme || editingStorage }

    private enum RebuildKind {
        case alphabetical, categories

        var title: String {
            switch self {
            case .alphabetical: L10n.text("Перестроить по алфавиту?", "Rebuild in alphabetical order?")
            case .categories: L10n.text("Перестроить по категориям?", "Rebuild by category?")
            }
        }
    }

    var body: some View {
        ZStack {
            // Keep the main form at its scroll position behind the editor.
            VStack(spacing: 0) {
                header
                Divider()
                if detailed {
                    detailedForm
                        .task(id: state.journalRevision) { await state.loadReceipts() }
                } else {
                    settingsForm
                }
                if state.hasGridSettingsChanges || state.persistenceError != nil || saveFailed {
                    Divider()
                    footer
                }
            }
            .disabled(editing)
            .allowsHitTesting(!editing)
            .accessibilityHidden(editing)
            .opacity(editing ? 0 : 1)
            if editingStorage {
                StorageView(state: state) { editingStorage = false }
            } else if editingTheme {
                ThemeEditor(state: state) {
                    state.previewTheme(nil)
                    editingTheme = false
                }
            }
        }
        .onChange(of: state.storageRequested, initial: true) { _, requested in
            guard requested else { return }
            state.storageRequested = false
            guard !editingTheme else { return }
            detailed = true
            openStorage()
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(theme.text)
        .background(theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(theme.border, lineWidth: 1).allowsHitTesting(false))
        .shadow(color: theme.shadow(0.35), radius: 16, y: 6)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Picker(L10n.text("Настройки", "Settings"), selection: $detailed) {
                Text(L10n.text("Основные", "General")).tag(false)
                Text(L10n.text("Подробнее", "More")).tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .id(L10n.isEnglish)
            .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
            .onChange(of: detailed) { confirmRebuild = nil }
            Spacer(minLength: 0)
            if state.settingsFileMentionsControlMode {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(L10n.text("В разделе «Подробнее» есть предупреждение о правах управления", "See More for a warning about agent permissions"))
            }
            Button { state.showWelcome() } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 16))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.text("Знакомство с Сеткой", "Setka tour"))
            .help(L10n.text("Как пользоваться Сеткой", "How to use Setka"))
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.text("Закрыть настройки", "Close settings"))
            .help(L10n.text("Закрыть настройки", "Close settings"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        VStack(alignment: .trailing, spacing: 6) {
            let failure = saveFailed ? L10n.text("Не удалось сохранить размеры сетки.", "Couldn’t save the grid size.") : nil
            if let message = state.persistenceError ?? failure {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(L10n.text("Размеры", "Grid size"))
                    .font(.ui(12, .medium))
                    .foregroundStyle(theme.textDim)
                Spacer()
                Button(L10n.text("Отменить", "Cancel")) {
                    state.resetGridSettingsPreview()
                    saveFailed = false
                }
                .help(L10n.text("Вернуть сохранённые размеры сетки", "Restore the saved grid size"))
                Button {
                    saveFailed = !state.applyGridSettingsPreview()
                } label: {
                    Text(L10n.text("Применить", "Apply"))
                        .font(.ui(12, .semibold))
                        .foregroundStyle(theme.onAccent)
                        .padding(.horizontal, 12).frame(height: 27)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .disabled(!state.hasGridSettingsChanges)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var settingsForm: some View {
        Form {
            Section {
                LanguagePicker(state: state)
            }

            UpdateChannelSection()

            Section(L10n.text("Мастерская", "Workshop")) {
                Toggle(L10n.text("Показывать полку", "Show shelf"), isOn: binding(\.showWorkshop))
                    .help(L10n.text("Если скрыть полку, все ярлыки сохранятся", "Hiding the shelf keeps all your shortcuts"))
                if state.settings.showWorkshop {
                    sizeControl(L10n.text("Значки полки", "Shelf icons"), value: previewBinding(\.workshopIconSize), limits: 32 ... 96)
                }
                AgentPromptButton()
            }

            Section(L10n.text("Оформление", "Appearance")) {
                HStack(spacing: 10) {
                    themeButton(.graphite, label: L10n.text("Графит", "Graphite"))
                    themeButton(.orchestra, label: L10n.text("Лана Оркестра", "Lana Orchestra"))
                }
                Button { editingTheme = true } label: {
                    HStack(spacing: 8) {
                        Text(L10n.text("Цвета и тени", "Colors and shadows"))
                        Spacer()
                        if state.settings.customTheme != nil {
                            Text(L10n.text("Свои", "Custom")).font(.ui(12)).foregroundStyle(theme.textDim)
                        }
                        HStack(spacing: -3) {
                            let colors = [theme.accent, theme.surface, theme.text]
                            ForEach(colors.indices, id: \.self) { i in
                                Circle().fill(colors[i])
                                    .overlay(Circle().strokeBorder(theme.line))
                                    .frame(width: 14, height: 14)
                            }
                        }
                        .accessibilityHidden(true)
                        Image(systemName: "chevron.right").foregroundStyle(theme.textDim)
                    }
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(L10n.text("Настроить тему с предпросмотром", "Customize your theme with a live preview"))
                Picker(L10n.text("Фон", "Background"), selection: backgroundKindBinding) {
                    Text(L10n.text("Градиент", "Gradient")).tag(BackgroundKind.gradient)
                    Text(L10n.text("Изображение", "Image")).tag(BackgroundKind.image)
                }
                if case .image(let path) = state.settings.background {
                    HStack {
                        Text((path as NSString).lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(theme.textDim)
                        Spacer()
                        Button(L10n.text("Выбрать…", "Choose…"), action: chooseBackgroundImage)
                    }
                }
            }

            Section(L10n.text("Сетка", "Grid")) {
                Stepper(L10n.text("Столбцы  \(gridDraft.columns)", "Columns  \(gridDraft.columns)"),
                        value: previewBinding(\.columns), in: 3 ... 12)
                Stepper(L10n.text("Строки  \(gridDraft.rows)", "Rows  \(gridDraft.rows)"),
                        value: previewBinding(\.rows), in: 2 ... 10)
                sizeControl(L10n.text("Значки сетки", "Grid icons"), value: previewBinding(\.iconSize), limits: 48 ... 192)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func themeButton(_ appearance: AppSettings.Appearance, label: String) -> some View {
        let sample = Theme.palette(for: appearance)
        let selected = state.settings.appearance == appearance && state.settings.customTheme == nil
        return Button {
            state.previewTheme(nil)
            var next = state.settings
            next.appearance = appearance
            next.customTheme = nil
            state.applySettings(next, persist: true)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle.fill")
                    .foregroundStyle(sample.accent)
                Text(label)
                    .font(.ui(12, .semibold))
                    .foregroundStyle(sample.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(LinearGradient(colors: [sample.background, sample.glow],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? sample.accent : sample.border, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.text("Применить тему «\(label)» и её штатные цвета", "Apply \(label) with its default colors"))
        .accessibilityLabel(L10n.text("Тема \(label)", "\(label) theme"))
        .accessibilityHint(L10n.text("Применить сразу и сбросить свои цвета и тени", "Apply now and reset custom colors and shadows"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sizeControl(_ name: String, value: Binding<Double>,
                             limits: ClosedRange<Double>) -> some View {
        let points = Int(value.wrappedValue)
        let size = L10n.text("\(points) пт", "\(points) pt")
        return VStack(spacing: 2) {
            HStack {
                Text(name)
                Spacer()
                Text(size)
                    .monospacedDigit()
                    .foregroundStyle(theme.textDim)
            }
            .accessibilityHidden(true)
            Slider(value: value, in: limits, step: 4)
                .labelsHidden()
                .accessibilityLabel(name)
                .accessibilityValue(size)
        }
    }

    private func openStorage() {
        confirmRebuild = nil
        saveFailed = false
        editingStorage = true
    }

    private var detailedForm: some View {
        Form {
            Section {
                Button(action: openStorage) {
                    HStack(spacing: 10) {
                        Image(systemName: "folder").foregroundStyle(theme.accent)
                        Text(L10n.text("Хранение данных", "Data Storage"))
                        Spacer()
                        if state.storageError != nil || state.workshopLocationError != nil {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).accessibilityLabel(L10n.text("Папка недоступна", "Folder unavailable"))
                        }
                        Image(systemName: "chevron.right").foregroundStyle(theme.textDim)
                    }
                    .frame(minHeight: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(L10n.text("Папки профиля и проектов, экспорт и импорт", "Profile and project folders, export and import"))
            }

            Section(L10n.text("Поведение", "Behavior")) {
                Toggle(L10n.text("Уменьшить движение", "Reduce motion"), isOn: binding(\.reduceMotion))
                Toggle(L10n.text("Значок в строке меню", "Show menu bar icon"), isOn: binding(\.showMenuBarIcon))
                Picker(L10n.text("Мини-иконки в папке", "Folder preview"), selection: binding(\.groupMiniGrid)) {
                    Text("2 × 2").tag(2)
                    Text("3 × 3").tag(3)
                }
                VStack(alignment: .leading) {
                    let delay = L10n.text("Задержка у края при переносе", "Page turn delay at edge")
                    let value = String(format: L10n.text("%.1f с", "%.1f s"), state.settings.edgeFlipDelay)
                    Text("\(delay)  \(value)").accessibilityHidden(true)
                    Slider(value: binding(\.edgeFlipDelay), in: 0.3 ... 3.0, step: 0.1)
                        .accessibilityLabel(delay)
                        .accessibilityValue(value)
                }
            }

            // Единственное место, где режим 2 включается и выключается.
            // Ни IPC, ни URL-схема, ни правка settings.json этого не умеют:
            // глагола, расширяющего собственные права, у модели нет.
            Section(L10n.text("Управление агентом", "Agent control")) {
                Toggle(L10n.text("Лана за пультом", "Lana in Control"), isOn: controlModeBinding)
                Text(state.controlMode
                     ? L10n.text("Агент может управлять полкой, обновлять список приложений, менять тему, другие настройки и раскладку. Чтобы он сохранил тему, закрой настройки.",
                                 "Your agent can manage the shelf, rescan apps, and change your theme, settings and layout. Close Settings to let the agent save a theme.")
                     : L10n.text("Включи, чтобы разрешить агенту управлять полкой, обновлять список приложений, менять тему, другие настройки и раскладку.",
                                 "Allow your agent to manage the shelf, rescan apps, and change your theme, settings and layout."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                // Попытка поднять режим правкой settings.json. Значение
                // проигнорировано — но не молча: тихий обход хуже изменённого
                // правила, поэтому Антон видит это здесь, а не только в логах.
                if state.settingsFileMentionsControlMode {
                    Label {
                        Text(L10n.text(
                            "В settings.json встретился ключ «controlMode» — "
                                + "значение проигнорировано. Режим хранится отдельно "
                                + "и включается только этим тумблером. Ключ в файле "
                                + "означает, что кто-то пробовал включить режим "
                                + "мимо тебя — стоит посмотреть, кто правил файл.",
                            "Setka ignored the controlMode key in settings.json. Only this switch can grant access. Check who edited the file."
                        ))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.footnote)
                    .foregroundStyle(.orange)
                }

                receipt
            }

            Section(L10n.text("Раскладка", "Layout")) {
                Button(L10n.text("Пересканировать приложения", "Rescan apps")) { state.rescan() }
                if let kind = confirmRebuild {
                    rebuildConfirmation(kind)
                } else {
                    Button(L10n.text("Перестроить по алфавиту", "Rebuild alphabetically")) { confirmRebuild = .alphabetical }
                    Button(L10n.text("Перестроить по категориям", "Rebuild by category")) { confirmRebuild = .categories }
                }
            }

            Section(L10n.text("Файлы", "Files")) {
                LabeledContent(L10n.text("Настройки", "Settings"), value: "settings.json")
                LabeledContent(L10n.text("Раскладка", "Layout"), value: "layout.json")
                Button(L10n.text("Показать в Finder", "Show in Finder")) {
                    let directory = state.storageDirectory
                    NSWorkspace.shared.activateFileViewerSelecting(
                        [directory.appendingPathComponent("settings.json"),
                         directory.appendingPathComponent("layout.json")])
                }
                .disabled(state.storageError != nil || state.storageBusy)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func rebuildConfirmation(_ kind: RebuildKind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kind.title)
                .font(.headline)
            Text(L10n.text("Текущий порядок страниц и группы будут потеряны.", "You’ll lose your current page order and folders."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button(L10n.text("Отмена", "Cancel")) { confirmRebuild = nil }
                Button(L10n.text("Перестроить", "Rebuild"), role: .destructive) {
                    confirmRebuild = nil
                    switch kind {
                    case .alphabetical: state.rebuildAlphabetical()
                    case .categories: state.rebuildByCategories()
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Квитанция: последние действия не от Антона

    /// Правило 8: квитанцию собирает приложение из СВОИХ полей. Название
    /// операции, актор и результат берутся из наших перечислений, а не из
    /// строки, пришедшей в запросе. Единственный кусок чужого текста —
    /// объяснение модели, и он подписан как слова модели, а не как факт.
    @ViewBuilder
    private var receipt: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.receipts.isEmpty {
                Text(L10n.text("Действий не от тебя пока не было.", "No actions from other sources yet."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(L10n.text("Последние действия не от тебя", "Recent actions from other sources"))
                    .font(.footnote.weight(.semibold))
                ForEach(state.receipts) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(Self.timeFormatter.string(from: entry.time))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(entry.operation.title)
                                .font(.footnote)
                            Spacer(minLength: 8)
                            Text(entry.actor.receiptLabel)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(entry.result.title)
                                .font(.footnote)
                        }
                        if let reason = entry.reasonSelfReported {
                            // Приглушённо и с подписью: это самоотчёт модели,
                            // проверить его нечем. Показываем — но не как факт.
                            Text(L10n.text("По словам модели, «\(reason)»", "The model reported “\(reason)”"))
                                .font(.caption)
                                .foregroundColor(theme.textDim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            // Кнопка отката — для последней изменяющей операции, чьей бы она
            // ни была: откат нужен и Антону. Показывается, только пока снимок
            // подходит к текущему состоянию.
            if let target = state.undoTarget {
                Button(L10n.text("Отменить: \(target.operation.title.lowercased())", "Undo “\(target.operation.title)”")) {
                    state.undo(entryID: target.id)
                }
            } else {
                Text(L10n.text("Отменять нечего: снимка под текущее состояние нет.", "Nothing to undo. No snapshot matches the current state."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM HH:mm"
        return formatter
    }()

    private var gridDraft: GridSettingsDraft {
        GridSettingsDraft(state.settingsForPresentation)
    }

    private func previewBinding<T>(_ keyPath: WritableKeyPath<GridSettingsDraft, T>) -> Binding<T> {
        Binding(
            get: { gridDraft[keyPath: keyPath] },
            set: { newValue in
                guard state.settingsPreview != nil else { return }
                var draft = gridDraft
                draft[keyPath: keyPath] = newValue
                state.changeGridSettingsPreview(draft)
                saveFailed = false
            }
        )
    }

    // MARK: - Настройки, которые сохраняются сразу

    private func binding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { state.settings[keyPath: keyPath] },
            set: { newValue in
                var settings = state.settings
                settings[keyPath: keyPath] = newValue
                state.applySettings(settings, persist: true)
            }
        )
    }

    /// Режим 2 идёт мимо applySettings и мимо settings.json: он живёт в
    /// отдельном файле `control-mode`, и этот тумблер — единственное, что в
    /// него пишет.
    private var controlModeBinding: Binding<Bool> {
        Binding(
            get: { state.controlMode },
            set: { state.setControlMode($0) }
        )
    }

    private enum BackgroundKind: Hashable { case gradient, image }

    private var backgroundKindBinding: Binding<BackgroundKind> {
        Binding(
            get: {
                if case .image = state.settings.background { return .image }
                return .gradient
            },
            set: { kind in
                switch kind {
                case .gradient:
                    var settings = state.settings
                    settings.background = .gradient
                    state.applySettings(settings, persist: true)
                case .image:
                    chooseBackgroundImage()
                }
            }
        )
    }
}

private extension SetkaActor {
    // Keep the journal’s serialized identifiers independent of the display language.
    var receiptLabel: String {
        switch self {
        case .human: L10n.text(rawValue, "user")
        case .agent: L10n.text(rawValue, "agent")
        case .lana: L10n.text(rawValue, "Lana")
        case .file: L10n.text(rawValue, "file")
        case .unknown: L10n.text(rawValue, "unknown")
        }
    }
}
