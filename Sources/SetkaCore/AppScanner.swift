import Foundation

/// Сканер установленных приложений: три корневых каталога + подпапки первого уровня.
public struct AppScanner: Sendable {
    public static let defaultRoots: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/System/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    public init() {}

    /// `extraManifests` — дополнительные манифесты (для тестов); в обычной работе
    /// читаются из папки DevApps.
    public func scan(roots: [URL] = AppScanner.defaultRoots,
                     extraManifests: [DevAppManifest]? = nil) -> [AppItem] {
        var seen = Set<String>()
        var items: [AppItem] = []
        for root in roots {
            scanDirectory(root, depth: 0, seen: &seen, into: &items)
        }

        // Приложения в разработке — из манифестов DevApps.
        for manifest in extraManifests ?? DevApps.manifests() {
            let url = URL(fileURLWithPath: manifest.path)
            let resolved = url.resolvingSymlinksInPath().path
            if seen.contains(resolved) {
                // Уже найдено в стандартных папках — только пометить как dev.
                if let index = items.firstIndex(where: {
                    $0.url.resolvingSymlinksInPath().path == resolved
                }) {
                    items[index].isDev = true
                    if let name = manifest.name { items[index].name = name }
                    items[index].customIconPath = manifest.icon
                    items[index].appID = manifest.appID
                    items[index].stage = manifest.stage
                }
                continue
            }
            seen.insert(resolved)
            guard var item = makeItem(url: url) else { continue }
            if let name = manifest.name { item.name = name }
            item.isDev = true
            item.customIconPath = manifest.icon
            item.appID = manifest.appID
            item.stage = manifest.stage
            items.append(item)
        }

        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func scanDirectory(_ dir: URL, depth: Int,
                               seen: inout Set<String>, into items: inout [AppItem]) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .localizedNameKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in children {
            if url.pathExtension == "app" {
                let resolved = url.resolvingSymlinksInPath().path
                guard !seen.contains(resolved) else { continue }
                seen.insert(resolved)
                if let item = makeItem(url: url) {
                    items.append(item)
                }
            } else if depth == 0,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                scanDirectory(url, depth: 1, seen: &seen, into: &items)
            }
        }
    }

    private func makeItem(url: URL) -> AppItem? {
        // Настоящее приложение обязано иметь Contents/Info.plist.
        let infoPlist = url.appendingPathComponent("Contents/Info.plist")
        guard FileManager.default.fileExists(atPath: infoPlist.path) else { return nil }

        var name = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
            ?? url.lastPathComponent
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }

        let bundleID = Bundle(url: url)?.bundleIdentifier
        return AppItem(path: url.path, name: name, bundleID: bundleID)
    }
}
