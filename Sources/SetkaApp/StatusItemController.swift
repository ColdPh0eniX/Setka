import AppKit
import SetkaCore

/// Иконка в меню-баре (NSStatusItem): сцена MenuBarExtra с биндингом в AppState
/// душила обслуживание главной очереди, поэтому классический AppKit.
@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()

    private var statusItem: NSStatusItem?
    private var usesEnglish = false

    func update(visible: Bool) {
        if visible {
            guard statusItem == nil || usesEnglish != L10n.isEnglish else { return }
            usesEnglish = L10n.isEnglish
            let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "square.grid.3x3",
                                         accessibilityDescription: L10n.text("Сетка", "Setka"))

            let menu = NSMenu()
            menu.addItem(makeItem(L10n.text("Показать / скрыть", "Show or Hide"), #selector(toggleOverlay)))
            menu.addItem(makeItem(L10n.text("Настройки…", "Settings…"), #selector(openSettings), key: ","))
            menu.addItem(.separator())
            menu.addItem(makeItem(L10n.text("Завершить Сетку", "Quit Setka"), #selector(quit), key: "q"))
            item.menu = menu
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func makeItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleOverlay() {
        OverlayController.shared.toggle()
    }

    @objc private func openSettings() {
        OverlayController.shared.openSettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
