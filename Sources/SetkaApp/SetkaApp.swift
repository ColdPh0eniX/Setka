import SwiftUI
import SetkaCore

@main
struct SetkaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Главное окно — свой NSPanel в OverlayController;
        // сцена Settings даёт окно настроек (⌘,) и меню приложения.
        // Иконка меню-бара — StatusItemController (не MenuBarExtra: см. комментарий там).
        Settings { SettingsView() }
    }
}
