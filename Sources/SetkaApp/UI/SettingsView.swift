import SwiftUI
import SetkaCore

/// Окно настроек (⌘,). Все параметры дублируются в settings.json —
/// файл можно править руками, изменения применяются на лету.
struct SettingsView: View {
    @ObservedObject private var state = AppState.shared
    @State private var confirmRebuild: RebuildKind?

    private enum RebuildKind: String, Identifiable {
        case alphabetical, categories
        var id: String { rawValue }
    }

    var body: some View {
        Form {
            Section("Сетка") {
                Stepper("Колонок: \(state.settings.columns)",
                        value: binding(\.columns), in: 3 ... 12)
                Stepper("Строк: \(state.settings.rows)",
                        value: binding(\.rows), in: 2 ... 10)
                VStack(alignment: .leading) {
                    Text("Размер иконок: \(Int(state.settings.iconSize)) пт")
                    Slider(value: binding(\.iconSize), in: 48 ... 192, step: 4)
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
                        Button("Выбрать…") { pickImage() }
                    }
                }
                Toggle("Отключить анимации", isOn: binding(\.reduceMotion))
            }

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
                Button("Перестроить по алфавиту") { confirmRebuild = .alphabetical }
                Button("Перестроить по категориям") { confirmRebuild = .categories }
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
        .frame(width: 440)
        // Квитанция перечитывается по счётчику записей журнала, а не по таймеру:
        // файл читается ровно тогда, когда в нём что-то появилось.
        .task(id: state.journalRevision) { await state.loadReceipts() }
        .alert(item: $confirmRebuild) { kind in
            Alert(
                title: Text("Перестроить раскладку?"),
                message: Text("Текущий порядок страниц и группы будут потеряны."),
                primaryButton: .destructive(Text("Перестроить")) {
                    switch kind {
                    case .alphabetical: state.rebuildAlphabetical()
                    case .categories: state.rebuildByCategories()
                    }
                },
                secondaryButton: .cancel(Text("Отмена"))
            )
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

    // MARK: - Байндинги в applySettings (с сохранением в файл)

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
                var settings = state.settings
                switch kind {
                case .gradient:
                    settings.background = .gradient
                case .image:
                    settings.background = .image(path: "")
                }
                state.applySettings(settings, persist: true)
                if kind == .image { pickImage() }
            }
        )
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Выберите фоновое изображение"
        panel.prompt = "Выбрать"
        if panel.runModal() == .OK, let url = panel.url {
            var settings = state.settings
            settings.background = .image(path: url.path)
            state.applySettings(settings, persist: true)
        }
    }
}
