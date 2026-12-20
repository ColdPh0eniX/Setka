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
        scan(roots: roots, extraManifests: extraManifests, htmlRoot: HTMLPreview.root,
             selection: WorkshopLocation.active)
    }

    func scan(roots: [URL], extraManifests: [DevAppManifest]?, htmlRoot: URL,
              selection: WorkshopLocation.Selection? = nil) -> [AppItem] {
        // Индекс живёт один скан. Для уже установленной программы используем
        // найденный путь без повторного обхода всех пакетов и их симлинков.
        var indexByPath: [String: Int] = [:]
        var items: [AppItem] = []
        for root in roots {
            scanDirectory(root, depth: 0, indexByPath: &indexByPath, into: &items)
        }

        // Приложения в разработке — из манифестов DevApps.
        for manifest in extraManifests ?? DevApps.manifests(in: DevApps.directory, selection: selection) {
            if manifest.kind == "html" {
                // A browser document has no bundle or executable. Never resolve a
                // link here or let an application binding validate its target.
                guard indexByPath[manifest.path] == nil,
                      case .success(let card) = DevApps.validate(
                        manifest: manifest, roots: [], bindingsFile: nil, htmlRoot: htmlRoot, selection: selection),
                      let name = card.name else { continue }
                indexByPath[card.path] = items.count
                items.append(AppItem(path: card.path, name: name, bundleID: nil, isDev: true,
                                     customIconPath: card.icon, appID: card.appID, stage: card.stage,
                                     version: card.version, familyID: card.familyID))
                continue
            }
            guard manifest.kind == nil else { continue }
            let url = URL(fileURLWithPath: manifest.path)
            let resolved = url.resolvingSymlinksInPath().path
            let index: Int
            if let existing = indexByPath[resolved] {
                // A link in Applications can point to the same bundle. Its path
                // is not the path the shelf approved. Keep one item, but use the
                // manifest URL for status, activation and the final permission check.
                if items[existing].path != url.path {
                    guard let approved = makeItem(url: url) else { continue }
                    items[existing] = approved
                }
                index = existing
            } else {
                guard let item = makeItem(url: url) else { continue }
                index = items.count
                indexByPath[resolved] = index
                items.append(item)
            }
            if let name = manifest.name { items[index].name = name }
            items[index].isDev = true
            items[index].customIconPath = manifest.icon
            items[index].appID = manifest.appID
            items[index].familyID = manifest.familyID
            items[index].stage = manifest.stage
            items[index].version = manifest.version
        }

        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func scanDirectory(_ dir: URL, depth: Int,
                               indexByPath: inout [String: Int], into items: inout [AppItem]) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .localizedNameKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in children {
            if url.pathExtension == "app" {
                let resolved = url.resolvingSymlinksInPath().path
                guard indexByPath[resolved] == nil, let item = makeItem(url: url) else { continue }
                indexByPath[resolved] = items.count
                items.append(item)
            } else if depth == 0,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                scanDirectory(url, depth: 1, indexByPath: &indexByPath, into: &items)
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
