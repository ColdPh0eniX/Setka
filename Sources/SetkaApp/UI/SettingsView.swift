import SwiftUI
import SetkaCore

/// Встроенная панель настроек. Размеры сетки сохраняются по кнопке «Применить».
struct SettingsView: View {
    @ObservedObject var state: AppState
    let close: () -> Void
    let chooseBackgroundImage: () -> Void
    @State private var confirmRebuild: RebuildKind?
    @State private var saveFailed = false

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
        VStack(spacing: 0) {
            header
            Divider()
            settingsForm
            Divider()
            footer
        }
        .environment(\.colorScheme, .dark)
        .background(Theme.surface)
        // Квитанция перечитывается при появлении записи в журнале.
        .task(id: state.journalRevision) { await state.loadReceipts() }
    }

    private var header: some View {
        HStack {
            Text("Настройки")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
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
        .padding(.vertical, 8)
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
                Spacer()
                Button("Сбросить") {
                    state.resetGridSettingsPreview()
                    saveFailed = false
                }
                .help("Вернуть сохранённые размеры сетки")
                Button("Применить") {
                    saveFailed = !state.applyGridSettingsPreview()
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(!state.hasGridSettingsChanges)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var settingsForm: some View {
        Form {
            Section("Сетка") {
                Stepper("Колонок: \(gridDraft.columns)",
                        value: previewBinding(\.columns), in: 3 ... 12)
                Stepper("Строк: \(gridDraft.rows)",
                        value: previewBinding(\.rows), in: 2 ... 10)
                VStack(alignment: .leading) {
                    Text("Размер иконок: \(Int(gridDraft.iconSize)) пт")
                        .accessibilityHidden(true)
                    Slider(value: previewBinding(\.iconSize), in: 48 ... 192, step: 4)
                        .accessibilityLabel("Размер иконок")
                        .accessibilityValue("\(Int(gridDraft.iconSize)) пт")
                }
                Picker("Мини-иконки в папке", selection: binding(\.groupMiniGrid)) {
                    Text("2 × 2").tag(2)
                    Text("3 × 3").tag(3)
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Перелистывание у края при переносе: %.1f с",
                                state.settings.edgeFlipDelay))
                    Slider(value: binding(\.edgeFlipDelay), in: 0.3 ... 3.0, step: 0.1)
                }
            }

            Section("Фон") {
                Picker("Тип фона", selection: backgroundKindBinding) {
                    Text("Живой градиент").tag(BackgroundKind.gradient)
                    Text("Изображение").tag(BackgroundKind.image)
                }
                if case .image(let path) = state.settings.background {
                    HStack {
                        Text((path as NSString).lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Выбрать…", action: chooseBackgroundImage)
                    }
                }
                Toggle("Отключить анимации", isOn: binding(\.reduceMotion))
            }

            BetaUpdateSection()

            Section("Поведение") {
                Toggle("Иконка в меню-баре", isOn: binding(\.showMenuBarIcon))
                Toggle("Показывать полку мастерской", isOn: binding(\.showWorkshop))
            }

            // Единственное место, где режим 2 включается и выключается.
            // Ни IPC, ни URL-схема, ни правка settings.json этого не умеют:
            // глагола, расширяющего собственные права, у модели нет.
            Section("Связка с Ланой") {
                Toggle("Лана за пультом", isOn: controlModeBinding)
                Text(state.controlMode
                     ? "Изменяющие команды снаружи (пересканирование, перечтение "
                       + "настроек и раскладки) разрешены. В углу сетки виден признак."
                     : "Сетка — обычный лаунчер: изменяющие команды снаружи "
                       + "отклоняются. Показ и скрытие работают всегда.")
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
                    NSWorkspace.shared.activateFileViewerSelecting(
                        [SetkaPaths.settingsFile, SetkaPaths.layoutFile])
                }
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
                            Text("Модель объяснила так: «\(reason)»")
                                .font(.caption)
                                .foregroundColor(Theme.textDim)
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
                    state.undo()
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
