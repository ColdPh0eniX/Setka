import AppKit

/// Иконка в меню-баре (NSStatusItem): сцена MenuBarExtra с биндингом в AppState
/// душила обслуживание главной очереди, поэтому классический AppKit.
@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()

    private var statusItem: NSStatusItem?

    func update(visible: Bool) {
        if visible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "square.grid.3x3",
                                         accessibilityDescription: "Сетка")

            let menu = NSMenu()
            menu.addItem(makeItem("Показать / скрыть", #selector(toggleOverlay)))
            menu.addItem(makeItem("Настройки…", #selector(openSettings), key: ","))
            menu.addItem(.separator())
            menu.addItem(makeItem("Завершить Сетку", #selector(quit), key: "q"))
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
        NSApp.activate()
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
