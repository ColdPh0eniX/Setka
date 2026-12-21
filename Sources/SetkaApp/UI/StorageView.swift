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
    @State private var issue: LocalizedNotice?
    @State private var receipt: LocalizedNotice?
    @AccessibilityFocusState private var focused: Bool

    private enum Change {
        case move(parent: URL?, destination: URL)
        case restore
        case projects(URL?)
        case load(URL, ProfileProposal)

        var action: String {
            switch self {
            case .move: L10n.text("Перенести", "Move")
            case .restore: L10n.text("Восстановить", "Restore")
            case .projects(let url):
                url == nil ? L10n.text("Отключить", "Disconnect") : L10n.text("Разрешить", "Allow")
            case .load: L10n.text("Применить", "Apply")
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
                .accessibilityLabel(L10n.text("Назад", "Back"))
                .help(state.welcomeStorage
                    ? L10n.text("Вернуться к знакомству", "Back to Welcome")
                    : L10n.text("Вернуться к настройкам", "Back to Settings"))
                Text(L10n.text("Хранение данных", "Data Storage"))
                    .font(.ui(17, .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let message = issue ?? receipt {
                        notice(message.message, warning: issue != nil)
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
            .id(pending?.action ?? issue?.message ?? receipt?.message ?? "")
            if busy {
                Divider()
                ProgressView(L10n.text("Проверяю данные…", "Checking data…"))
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
        card(L10n.text("Размеры не сохранены", "Unsaved Size Changes"), symbol: "square.grid.3x3") {
            detail(L10n.text("Перед работой с данными примени изменения размеров сетки и полки или верни прежние размеры.",
                             "Apply or discard your grid and shelf size changes before managing your data."))
            HStack {
                Button(L10n.text("Вернуть прежние", "Revert")) {
                    state.resetGridSettingsPreview()
                    issue = nil
                }
                Button(L10n.text("Применить", "Apply")) {
                    issue = state.applyGridSettingsPreview() ? nil :
                        LocalizedNotice("Не удалось сохранить размеры.", "Couldn’t save the new sizes.")
                }
            }
        }
    }

    private var profile: some View {
        card(L10n.text("Папка профиля", "Profile Folder"), symbol: "folder") {
            if let error = state.storageError {
                notice(error, warning: true)
                Button(L10n.text("Повторить подключение", "Reconnect")) {
                    run {
                        try await state.reconnectProfile()
                        receipt = LocalizedNotice("Профиль снова доступен.", "Your profile is available again.")
                    }
                }
                Button(L10n.text("Восстановить локальную копию…", "Restore Local Copy…")) {
                    clearMessages()
                    pending = .restore
                }
            } else {
                path(state.storageDirectory)
                detail(L10n.text("Здесь хранятся настройки и раскладка. Полка, журнал, резервные копии и права доступа остаются на этом Mac.",
                                 "This folder stores your settings and layout. Your shelf, activity log, backups, and permissions stay on this Mac."))
                HStack {
                    Button(L10n.text("Сменить папку…", "Change Folder…")) { chooseFolder(projects: false) }
                    if !isLocal {
                        Button(L10n.text("По умолчанию…", "Use Default…")) { previewMove(to: nil) }
                    }
                }
            }
        }
    }

    private var projects: some View {
        card(L10n.text("Папка проектов", "Projects Folder"), symbol: "folder.badge.plus") {
            if let url = state.workshopLocation { path(url) }
            if let error = state.workshopLocationError { notice(error, warning: true) }
            detail(L10n.text("Выбери папку с подпапками проектов для .app и HTML. Приложения останутся на месте. Ярлыки на полку добавляются отдельно.",
                             "Choose a folder with a subfolder for each .app or HTML project. Apps stay where they are. Add shelf shortcuts separately."))
            HStack {
                Button(state.workshopLocation == nil
                       ? L10n.text("Выбрать папку…", "Choose Folder…")
                       : L10n.text("Сменить папку…", "Change Folder…")) {
                    chooseFolder(projects: true)
                }
                .accessibilityLabel(L10n.text("Выбрать папку проектов", "Choose a projects folder"))
                if state.workshopLocation != nil || state.workshopLocationError != nil {
                    Button(L10n.text("Отключить…", "Disconnect…")) {
                        clearMessages()
                        pending = .projects(nil)
                    }
                }
            }
            .disabled(state.storageError != nil)
        }
    }

    private var transfer: some View {
        card(L10n.text("Перенос между Mac", "Transfer Between Macs"), symbol: "arrow.left.arrow.right") {
            detail(L10n.text("В JSON попадут тема, размеры, раскладка, названия папок и страниц. Приложения, ярлыки полки, фоновая картинка и разрешения не переносятся.",
                             "The JSON file includes your theme, grid and icon sizes, layout, and the names of folders and pages. Apps, shelf shortcuts, the background image, and permissions stay on this Mac."))
            HStack {
                Button(L10n.text("Экспорт…", "Export…"), action: selectExport)
                Button(L10n.text("Импорт…", "Import…"), action: selectImport)
            }
            .disabled(state.storageError != nil)
        }
    }

    @ViewBuilder private func confirmation(_ change: Change) -> some View {
        switch change {
        case .move(let parent, let destination):
            card(L10n.text("Перенести профиль?", "Move your profile?"), symbol: "folder") {
                detail(parent == nil ? L10n.text("Сетка вернётся в стандартную папку.",
                                                 "Setka will switch back to the default folder.") :
                    L10n.text("Сетка сохранит настройки и раскладку в подпапке Setka и будет читать их оттуда.",
                              "Setka will save your settings and layout in the Setka subfolder and use that copy from now on."))
                path(destination)
                detail(L10n.text("Прежняя копия останется на месте. В файлах профиля могут быть личные пути. Выбирай только свою папку.",
                                 "The original copy will stay where it is. Profile files may contain personal file paths. Choose a private folder."))
            }
        case .restore:
            card(L10n.text("Вернуться к локальной копии?", "Restore the local copy?"), symbol: "clock.arrow.circlepath") {
                detail(L10n.text("Сетка вернёт в стандартную папку настройки и раскладку на момент последней смены папки профиля.",
                                 "Setka will restore your settings and layout to the default folder as they were when you last moved your profile."))
                path(state.storageHome)
                detail(L10n.text("Более поздние изменения на диске не восстановятся из этого резерва. Файлы на самом диске останутся без изменений.",
                                 "This backup doesn’t include later changes. Files on the drive will stay as they are."))
            }
        case .projects(let url):
            if let url {
                card(L10n.text("Доверять этой папке?", "Trust this folder?"), symbol: "folder.badge.plus") {
                    path(url)
                    detail(L10n.text("Ярлыки полки смогут открывать приложения и файлы index.html из подпапок проектов. Разрешай доступ только к проверенным проектам.",
                                     "Shelf shortcuts will be able to open apps and index.html files in project subfolders. Only allow access to projects you trust."))
                    if state.workshopLocation != nil {
                        detail(L10n.text("Новая папка заменит прежнюю. Часть ярлыков может перестать работать.",
                                         "Setka will use the new folder instead. Some shortcuts may stop working."))
                    }
                }
            } else {
                card(L10n.text("Отключить папку проектов?",
                               "Disconnect the projects folder?"), symbol: "folder.badge.minus") {
                    if let url = state.workshopLocation { path(url) }
                    detail(L10n.text("Файлы останутся на месте. Ярлыки, которым нужно это разрешение, перестанут работать.",
                                     "Your files will stay where they are. Shortcuts that need this permission will stop working."))
                }
            }
        case .load(let url, let proposal):
            card(L10n.text("Применить профиль?", "Apply this profile?"), symbol: "square.and.arrow.down") {
                path(url)
                detail(L10n.text("Сетка применит оформление и раскладку из файла к приложениям на этом Mac.",
                                 "Setka will apply the appearance and layout from this file to the apps on this Mac."))
                LabeledContent(L10n.text("Совпало", "Matched"), value: String(proposal.matched))
                LabeledContent(L10n.text("Будет пропущено", "Skipped"), value: String(proposal.missing))
                LabeledContent(L10n.text("Добавится с этого Mac", "Added from this Mac"), value: String(proposal.added))
                detail(L10n.text("Сетка пропустит приложения без точного совпадения. Остальные приложения этого Mac появятся после импортированных страниц.",
                                 "Setka will skip apps without an exact match. Other apps on this Mac will appear after the imported pages."))
            }
        }
        HStack {
            Button(L10n.text("Отмена", "Cancel")) { pending = nil }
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
                receipt = LocalizedNotice("Профиль уже в этой папке.", "Your profile is already in this folder.")
            } else {
                pending = .move(parent: parent, destination: destination)
            }
        } catch { issue = .failure(error) }
    }

    private func chooseFolder(projects: Bool) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.message = projects ? L10n.text("Выбери доверенную папку проектов для полки",
                                              "Choose a trusted projects folder for the shelf") :
            L10n.text("Выбери личную папку для профиля. Внутри неё Сетка создаст папку Setka.",
                      "Choose a private folder for your profile. Setka will create a subfolder named Setka.")
        picker.prompt = L10n.text("Выбрать", "Choose")
        OverlayController.shared.presentFilePicker(picker) { url in
            if projects {
                clearMessages()
                do {
                    try state.validateWorkshopFolder(url)
                    pending = .projects(url)
                } catch { issue = .failure(error) }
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
        picker.message = L10n.text("Сохрани профиль в новый файл. Сетка не заменяет существующие файлы.",
                                   "Save your profile to a new file. Setka won’t replace an existing file.")
        picker.prompt = L10n.text("Сохранить", "Save")
        OverlayController.shared.presentFilePicker(picker) { url in
            run {
                try await state.exportProfile(to: url)
                receipt = LocalizedNotice("Профиль сохранён в «\(url.lastPathComponent)».",
                                    "Profile saved as “\(url.lastPathComponent)”.")
            }
        }
    }

    private func selectImport() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.message = L10n.text("Выбери профиль Сетки в формате JSON для предварительной проверки",
                                   "Choose a Setka profile in JSON format to preview the import")
        picker.prompt = L10n.text("Проверить", "Preview")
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
                receipt = LocalizedNotice("Папка профиля изменена.", "Profile folder changed.")
            case .restore:
                try await state.restoreLocalProfile()
                receipt = LocalizedNotice("Локальная копия восстановлена.", "Local copy restored.")
            case .projects(let url):
                try await state.chooseWorkshopFolder(url)
                receipt = url == nil
                    ? LocalizedNotice("Папка проектов отключена.", "Projects folder disconnected.")
                    : LocalizedNotice("Папка проектов подключена.", "Projects folder connected.")
            case .load(_, let proposal):
                try await state.applyImport(proposal)
                receipt = LocalizedNotice("Настройки и раскладка применены.", "Settings and layout applied.")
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
            catch { issue = .failure(error) }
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
