import SwiftUI
import SetkaCore

@main
struct SetkaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() { L10n.activate(.system) }

    var body: some Scene {
        // Сетка и настройки живут в общей панели OverlayController.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(L10n.text("Настройки…", "Settings…")) { OverlayController.shared.openSettings() }
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}
