import AppKit
import Combine

/// Кто сейчас запущен — для точки «работает» на полке мастерской.
///
/// Обновляется ПО СОБЫТИЯМ запуска и завершения (NSWorkspace), а не таймером:
/// опрос раз в секунду будил бы приложение впустую всё время, пока оверлей
/// скрыт, а событий за день — единицы.
@MainActor
final class RunningAppsMonitor: ObservableObject {
    static let shared = RunningAppsMonitor()

    /// Пути бандлов запущенных приложений — после разрешения симлинков.
    @Published private(set) var runningPaths: Set<String> = []

    private var observers: [NSObjectProtocol] = []

    private init() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { RunningAppsMonitor.shared.refresh() }
            }
            observers.append(token)
        }
    }

    /// Сверка идёт по пути бандла: bundleID у свежесобранного .app часто
    /// совпадает с установленной копией, и по нему мастерская светилась бы
    /// запущенной, когда работает совсем другой файл.
    func isRunning(bundlePath: String) -> Bool {
        runningPaths.contains(URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().path)
    }

    private func refresh() {
        runningPaths = Set(NSWorkspace.shared.runningApplications.compactMap {
            $0.bundleURL?.resolvingSymlinksInPath().path
        })
    }
}
