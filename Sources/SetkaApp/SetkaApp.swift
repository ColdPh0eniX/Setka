import SwiftUI
import SetkaCore

@main
struct SetkaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Сетка и настройки живут в общей панели OverlayController.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Настройки…") { OverlayController.shared.openSettings() }
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}
