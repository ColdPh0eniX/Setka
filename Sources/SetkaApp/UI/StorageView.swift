import AppKit
import SetkaCore
import SwiftUI
import UniformTypeIdentifiers

/// Shared by the optional welcome link and the settings panel. A destination
/// or decoded import lives only in this view until explicitly confirmed.
struct StorageView: View {
    @Environment(\.setkaPalette) private var theme
    @ObservedObject var state: AppState
    let close: () -> Void
    @State private var pending: Change?
    @State private var working = false
    @State private var issue: String?
    @State private var receipt: String?
    @AccessibilityFocusState private var focused: Bool

    private enum Change {
        case move(parent: URL?, destination: URL)
        case restore
        case projects(URL?)
        case load(URL, ProfileProposal)

        var action: String {
            switch self {
            case .move: "Перенести"
            case .restore: "Восстановить"
            case .projects(let url): url == nil ? "Отключить" : "Разрешить"
            case .load: "Применить"
            }
        }
    }

    private var busy: Bool { state.storageBusy || working }
    private var isLocal: Bool { state.storageDirectory.path == state.storageHome.path }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: close) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Назад")
                .help(state.welcomeStorage ? "Вернуться к знакомству" : "Вернуться к настройкам")
                Text("Хранение данных")
                    .font(.ui(17, .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let message = issue ?? receipt {
                        notice(message, warning: issue != nil)
                            .accessibilityFocused($focused)
                            .onAppear { focused = true }
                    }
                    if state.hasGridSettingsChanges {
                        gridDraft
                    } else if let pending {
                        confirmation(pending)
                    } else {
                        profile
                        projects
                        transfer
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .id(pending?.action ?? issue ?? receipt ?? "")
            if busy {
                Divider()
                ProgressView("Проверяю данные…")
                    .controlSize(.small)
                    .padding(16)
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(theme.text)
        .disabled(busy)
        .onAppear { state.refreshStorageStatus() }
    }

    private var gridDraft: some View {
        card("Размеры не сохранены", symbol: "square.grid.3x3") {
            detail("Перед работой с данными примени изменения размеров сетки и полки или верни прежние размеры.")
            HStack {
                Button("Вернуть прежние") {
                    state.resetGridSettingsPreview()
                    issue = nil
                }
                Button("Применить") {
                    issue = state.applyGridSettingsPreview() ? nil :
                        state.persistenceError ?? "Не удалось сохранить размеры."
                }
            }
        }
    }

    private var profile: some View {
        card("Папка профиля", symbol: "folder") {
            if let error = state.storageError {
                notice(error, warning: true)
                Button("Повторить подключение") {
                    run {
                        try await state.reconnectProfile()
                        receipt = "Профиль снова доступен."
                    }
                }
                Button("Восстановить локальную копию…") {
                    clearMessages()
                    pending = .restore
                }
            } else {
                path(state.storageDirectory)
                detail("Здесь хранятся настройки и раскладка. Полка, журнал, резервные копии и права доступа остаются на этом Mac.")
                HStack {
                    Button("Сменить папку…") { chooseFolder(projects: false) }
                    if !isLocal {
                        Button("По умолчанию…") { previewMove(to: nil) }
                    }
                }
            }
        }
    }

    private var projects: some View {
        card("Папка проектов", symbol: "folder.badge.plus") {
            if let url = state.workshopLocation { path(url) }
            if let error = state.workshopLocationError { notice(error, warning: true) }
            detail("Выбери папку с подпапками проектов для .app и HTML. Приложения останутся на месте. Ярлыки на полку добавляются отдельно.")
            HStack {
                Button(state.workshopLocation == nil ? "Выбрать папку…" : "Сменить папку…") {
                    chooseFolder(projects: true)
                }
                .accessibilityLabel("Выбрать папку проектов")
                if state.workshopLocation != nil || state.workshopLocationError != nil {
                    Button("Отключить…") {
                        clearMessages()
                        pending = .projects(nil)
                    }
                }
            }
            .disabled(state.storageError != nil)
        }
    }

    private var transfer: some View {
        card("Перенос между Mac", symbol: "arrow.left.arrow.right") {
            detail("В JSON попадут тема, размеры, раскладка, названия папок и страниц. Приложения, ярлыки полки, фоновая картинка и разрешения не переносятся.")
            HStack {
                Button("Экспорт…", action: selectExport)
                Button("Импорт…", action: selectImport)
            }
            .disabled(state.storageError != nil)
        }
    }

    @ViewBuilder private func confirmation(_ change: Change) -> some View {
        switch change {
        case .move(let parent, let destination):
            card("Перенести профиль?", symbol: "folder") {
                detail(parent == nil ? "Сетка вернётся в стандартную папку." :
                    "Сетка сохранит настройки и раскладку в подпапке Setka и будет читать их оттуда.")
                path(destination)
                detail("Прежняя копия останется на месте. В файлах профиля могут быть личные пути. Выбирай только свою папку.")
            }
        case .restore:
            card("Вернуться к локальной копии?", symbol: "clock.arrow.circlepath") {
                detail("Сетка вернёт в стандартную папку настройки и раскладку на момент последней смены папки профиля.")
                path(state.storageHome)
                detail("Более поздние изменения на диске не восстановятся из этого резерва. Файлы на самом диске останутся без изменений.")
            }
        case .projects(let url):
            if let url {
                card("Доверять этой папке?", symbol: "folder.badge.plus") {
                    path(url)
                    detail("Ярлыки полки смогут открывать приложения и файлы index.html из подпапок проектов. Разрешай доступ только к проверенным проектам.")
                    if state.workshopLocation != nil {
                        detail("Новая папка заменит прежнюю. Часть ярлыков может перестать работать.")
                    }
                }
            } else {
                card("Отключить папку проектов?", symbol: "folder.badge.minus") {
                    if let url = state.workshopLocation { path(url) }
                    detail("Файлы останутся на месте. Ярлыки, которым нужно это разрешение, перестанут работать.")
                }
            }
        case .load(let url, let proposal):
            card("Применить профиль?", symbol: "square.and.arrow.down") {
                path(url)
                detail("Сетка применит оформление и раскладку из файла к приложениям на этом Mac.")
                LabeledContent("Совпало", value: String(proposal.matched))
                LabeledContent("Будет пропущено", value: String(proposal.missing))
                LabeledContent("Добавится с этого Mac", value: String(proposal.added))
                detail("Сетка пропустит приложения без точного совпадения. Остальные приложения этого Mac появятся после импортированных страниц.")
            }
        }
        HStack {
            Button("Отмена") { pending = nil }
            Spacer(minLength: 8)
            Button { confirm(change) } label: {
                Text(change.action)
                    .font(.ui(13, .semibold))
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 16).frame(height: 32)
                    .background(theme.accent, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func card<Content: View>(_ title: String, symbol: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(theme.accent).accessibilityHidden(true)
                Text(title).font(.ui(14, .semibold)).accessibilityAddTraits(.isHeader)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(theme.raised, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
    }

    private func path(_ url: URL) -> some View {
        Text(verbatim: url.path)
            .font(.system(size: 12, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func detail(_ message: String) -> some View {
        Text(message)
            .font(.ui(12)).foregroundStyle(theme.textDim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func notice(_ message: String, warning: Bool) -> some View {
        Label(message, systemImage: warning ? "exclamationmark.triangle" : "checkmark.circle")
            .font(.ui(13, .medium))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func clearMessages() {
        issue = nil
        receipt = nil
    }

    private func previewMove(to parent: URL?) {
        clearMessages()
        do {
            let destination = try state.storageDestination(parent: parent)
            if destination.path == state.storageDirectory.path {
                receipt = "Профиль уже в этой папке."
            } else {
                pending = .move(parent: parent, destination: destination)
            }
        } catch { issue = error.localizedDescription }
    }

    private func chooseFolder(projects: Bool) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.message = projects ? "Выбери доверенную папку проектов для полки" :
            "Выбери личную папку для профиля. Внутри неё Сетка создаст папку Setka."
        picker.prompt = "Выбрать"
        OverlayController.shared.presentFilePicker(picker) { url in
            if projects {
                clearMessages()
                do {
                    try state.validateWorkshopFolder(url)
                    pending = .projects(url)
                } catch { issue = error.localizedDescription }
            } else {
                previewMove(to: url)
            }
        }
    }

    private func selectExport() {
        let picker = NSSavePanel()
        picker.allowedContentTypes = [.json]
        picker.canCreateDirectories = true
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        picker.nameFieldStringValue = "Setka-\(stamp.string(from: Date())).json"
        picker.delegate = NewProfileFile.shared
        picker.message = "Сохрани профиль в новый файл. Сетка не заменяет существующие файлы."
        picker.prompt = "Сохранить"
        OverlayController.shared.presentFilePicker(picker) { url in
            run {
                try await state.exportProfile(to: url)
                receipt = "Профиль сохранён в «\(url.lastPathComponent)»."
            }
        }
    }

    private func selectImport() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.message = "Выбери профиль Сетки в формате JSON для предварительной проверки"
        picker.prompt = "Проверить"
        OverlayController.shared.presentFilePicker(picker) { url in
            run {
                let proposal = try await state.prepareImport(from: url)
                pending = .load(url, proposal)
            }
        }
    }

    private func confirm(_ change: Change) {
        run {
            defer { pending = nil }
            switch change {
            case .move(let parent, _):
                try await state.moveProfile(to: parent)
                receipt = "Папка профиля изменена."
            case .restore:
                try await state.restoreLocalProfile()
                receipt = "Локальная копия восстановлена."
            case .projects(let url):
                try await state.chooseWorkshopFolder(url)
                receipt = url == nil ? "Папка проектов отключена." : "Папка проектов подключена."
            case .load(_, let proposal):
                try await state.applyImport(proposal)
                receipt = "Настройки и раскладка применены."
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy, !state.hasGridSettingsChanges else { return }
        clearMessages()
        working = true
        Task { @MainActor in
            defer { working = false }
            do { try await operation() }
            catch { issue = error.localizedDescription }
        }
    }
}

/// Give immediate feedback inside the save sheet. ProfileTransfer.write also
/// requires exclusive creation in case the destination changes after this check.
@MainActor
private final class NewProfileFile: NSObject, NSOpenSavePanelDelegate {
    static let shared = NewProfileFile()

    func panel(_ sender: Any, validate url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { throw TransferError.exists }
    }
}
