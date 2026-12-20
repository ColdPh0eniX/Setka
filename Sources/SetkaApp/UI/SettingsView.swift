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
            case .alphabetical: "Перестроить по алфавиту?"
            case .categories: "Перестроить по категориям?"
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
            Picker("Настройки", selection: $detailed) {
                Text("Основные").tag(false)
                Text("Подробнее").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: detailed) { confirmRebuild = nil }
            Spacer(minLength: 0)
            if state.settingsFileMentionsControlMode {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("В разделе «Подробнее» есть предупреждение о правах управления")
            }
            Button { state.showWelcome() } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 16))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Знакомство с Сеткой")
            .help("Как пользоваться Сеткой")
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Закрыть настройки")
            .help("Закрыть настройки")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let message = state.persistenceError ?? (saveFailed ? "Не удалось сохранить размеры сетки." : nil) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text("Размеры")
                    .font(.ui(12, .medium))
                    .foregroundStyle(theme.textDim)
                Spacer()
                Button("Отменить") {
                    state.resetGridSettingsPreview()
                    saveFailed = false
                }
                .help("Вернуть сохранённые размеры сетки")
                Button {
                    saveFailed = !state.applyGridSettingsPreview()
                } label: {
                    Text("Применить")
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
            UpdateChannelSection()

            Section("Мастерская") {
                Toggle("Показывать полку", isOn: binding(\.showWorkshop))
                    .help("Если скрыть полку, все ярлыки сохранятся")
                if state.settings.showWorkshop {
                    sizeControl("Значки полки", value: previewBinding(\.workshopIconSize), limits: 32 ... 96)
                }
                AgentPromptButton()
            }

            Section("Оформление") {
                HStack(spacing: 10) {
                    themeButton(.graphite, label: "Графит")
                    themeButton(.orchestra, label: "Лана Оркестра")
                }
                Button { editingTheme = true } label: {
                    HStack(spacing: 8) {
                        Text("Цвета и тени")
                        Spacer()
                        if state.settings.customTheme != nil {
                            Text("Свои").font(.ui(12)).foregroundStyle(theme.textDim)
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
                .accessibilityHint("Настроить тему с предпросмотром")
                Picker("Фон", selection: backgroundKindBinding) {
                    Text("Градиент").tag(BackgroundKind.gradient)
                    Text("Изображение").tag(BackgroundKind.image)
                }
                if case .image(let path) = state.settings.background {
                    HStack {
                        Text((path as NSString).lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(theme.textDim)
                        Spacer()
                        Button("Выбрать…", action: chooseBackgroundImage)
                    }
                }
            }

            Section("Сетка") {
                Stepper("Столбцы  \(gridDraft.columns)", value: previewBinding(\.columns), in: 3 ... 12)
                Stepper("Строки  \(gridDraft.rows)", value: previewBinding(\.rows), in: 2 ... 10)
                sizeControl("Значки сетки", value: previewBinding(\.iconSize), limits: 48 ... 192)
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
        .help("Применить тему «\(label)» и её штатные цвета")
        .accessibilityLabel("Тема \(label)")
        .accessibilityHint("Применить сразу и сбросить свои цвета и тени")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sizeControl(_ name: String, value: Binding<Double>,
                             limits: ClosedRange<Double>) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(name)
                Spacer()
                Text("\(Int(value.wrappedValue)) пт")
                    .monospacedDigit()
                    .foregroundStyle(theme.textDim)
            }
            .accessibilityHidden(true)
            Slider(value: value, in: limits, step: 4)
                .labelsHidden()
                .accessibilityLabel(name)
                .accessibilityValue("\(Int(value.wrappedValue)) пт")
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
                        Text("Хранение данных")
                        Spacer()
                        if state.storageError != nil || state.workshopLocationError != nil {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).accessibilityLabel("Папка недоступна")
                        }
                        Image(systemName: "chevron.right").foregroundStyle(theme.textDim)
                    }
                    .frame(minHeight: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Папки профиля и проектов, экспорт и импорт")
            }

            Section("Поведение") {
                Toggle("Уменьшить движение", isOn: binding(\.reduceMotion))
                Toggle("Значок в строке меню", isOn: binding(\.showMenuBarIcon))
                Picker("Мини-иконки в папке", selection: binding(\.groupMiniGrid)) {
                    Text("2 × 2").tag(2)
                    Text("3 × 3").tag(3)
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Задержка у края при переносе  %.1f с",
                                state.settings.edgeFlipDelay))
                    Slider(value: binding(\.edgeFlipDelay), in: 0.3 ... 3.0, step: 0.1)
                }
            }

            // Единственное место, где режим 2 включается и выключается.
            // Ни IPC, ни URL-схема, ни правка settings.json этого не умеют:
            // глагола, расширяющего собственные права, у модели нет.
            Section("Управление агентом") {
                Toggle("Лана за пультом", isOn: controlModeBinding)
                Text(state.controlMode
                     ? "Агент может управлять полкой, обновлять список приложений, менять тему, другие настройки и раскладку. Чтобы он сохранил тему, закрой настройки."
                     : "Включи, чтобы разрешить агенту управлять полкой, обновлять список приложений, менять тему, другие настройки и раскладку.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                // Попытка поднять режим правкой settings.json. Значение
                // проигнорировано — но не молча: тихий обход хуже изменённого
                // правила, поэтому Антон видит это здесь, а не только в логах.
                if state.settingsFileMentionsControlMode {
                    Label {
                        Text("В settings.json встретился ключ «controlMode» — "
                             + "значение проигнорировано. Режим хранится отдельно "
                             + "и включается только этим тумблером. Ключ в файле "
                             + "означает, что кто-то пробовал включить режим "
                             + "мимо тебя — стоит посмотреть, кто правил файл.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.footnote)
                    .foregroundStyle(.orange)
                }

                receipt
            }

            Section("Раскладка") {
                Button("Пересканировать приложения") { state.rescan() }
                if let kind = confirmRebuild {
                    rebuildConfirmation(kind)
                } else {
                    Button("Перестроить по алфавиту") { confirmRebuild = .alphabetical }
                    Button("Перестроить по категориям") { confirmRebuild = .categories }
                }
            }

            Section("Файлы") {
                LabeledContent("Настройки", value: "settings.json")
                LabeledContent("Раскладка", value: "layout.json")
                Button("Показать в Finder") {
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
            Text("Текущий порядок страниц и группы будут потеряны.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button("Отмена") { confirmRebuild = nil }
                Button("Перестроить", role: .destructive) {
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
                Text("Действий не от тебя пока не было.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Последние действия не от тебя")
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
                            Text(entry.actor.rawValue)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(entry.result.title)
                                .font(.footnote)
                        }
                        if let reason = entry.reasonSelfReported {
                            // Приглушённо и с подписью: это самоотчёт модели,
                            // проверить его нечем. Показываем — но не как факт.
                            Text("По словам модели, «\(reason)»")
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
                Button("Отменить: \(target.operation.title.lowercased())") {
                    state.undo(entryID: target.id)
                }
            } else {
                Text("Отменять нечего: снимка под текущее состояние нет.")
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
