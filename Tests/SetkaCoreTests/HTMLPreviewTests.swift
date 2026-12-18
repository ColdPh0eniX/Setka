import Foundation
import Testing
@testable import SetkaCore

@Suite("Workshop local HTML documents")
struct HTMLPreviewTests {
    private struct Fixture {
        let base: URL
        var root: URL { base.appendingPathComponent("Developer/Setka", isDirectory: true) }
        var project: URL { root.appendingPathComponent("Мой проект", isDirectory: true) }
        var page: URL { project.appendingPathComponent("index.html", isDirectory: false) }
        var card: DevAppManifest {
            DevAppManifest(name: "Пример", path: page.path, appID: "org.example.demo",
                           stage: "beta", version: "1.2", familyID: "demo", kind: "html")
        }
        func accepted(_ candidate: DevAppManifest) -> Bool {
            if case .success = DevApps.validate(manifest: candidate, roots: [],
                                                bindingsFile: nil, htmlRoot: root) { return true }
            return false
        }
        func scan(_ cards: [DevAppManifest]) -> [AppItem] {
            AppScanner().scan(roots: [], extraManifests: cards, htmlRoot: root)
        }
    }

    private func isolated(_ test: (Fixture) throws -> Void) throws {
        let fm = FileManager.default
        let sandbox = try #require(ProcessInfo.processInfo.environment["SETKA_IPC_TEST_DIRECTORY"])
        let base = URL(fileURLWithPath: sandbox).deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let f = Fixture(base: base)
        defer { try? fm.removeItem(at: base) }
        try fm.createDirectory(at: f.project, withIntermediateDirectories: true)
        try Data("<!doctype html><title>Пример</title>".utf8).write(to: f.page)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.page.path)
        try test(f)
    }

    @Test("An explicit document scans once, has no bundle and gets an ordinary status receipt")
    func scanAndLookup() throws {
        try isolated { f in
            let file = f.base.appendingPathComponent("card.json")
            let bindings = f.base.appendingPathComponent("bindings.json")
            try JSONEncoder().encode(f.card).write(to: file)
            let card = try DevApps.validate(file: file, bindingsFile: bindings, roots: [], htmlRoot: f.root).get()
            let items = f.scan([card, card])
            #expect(items.count == 1)
            let item = try #require(items.first)
            #expect(item.isDev && item.bundleID == nil)
            #expect(DevApps.permitsHTMLPreview(at: item.url, under: f.root))
            let status = WorkshopCardQuery.lookup(path: f.page.path, in: items, workshopEnabled: true)
            #expect(status.loaded && status.selectedForShelf == true)
            #expect(status.name == card.name && status.stage == "beta" && status.version == "1.2")
            #expect(status.appID == card.appID && status.familyID == card.familyID)
            for key in ["command", "url", "arguments"] {
                let object = ["kind": "html", "name": "Пример", "path": f.page.path, key: "ignored"]
                try JSONEncoder().encode(object).write(to: file)
                let result = DevApps.validate(file: file, bindingsFile: bindings, roots: [], htmlRoot: f.root)
                if case .success = result { Issue.record("Accepted an extra action field") }
            }
        }
    }

    @Test("Status parsing recognizes only the exact preview path, never as a bundle binding")
    func statusGrammar() throws {
        let root = HTMLPreview.root.path
        let path = root + "/Мой проект/index.html"
        #expect(try StatusArguments.path(in: ["--path", path]) == path)
        #expect(!WorkshopCardQuery.acceptsApplication(path: path))
        for bad in ["/tmp/index.html", root + "/index.html", root + "/../index.html",
                    root + "/.hidden/index.html", root + "/Demo.app/index.html", root + "/p//index.html",
                    root + "/p/\u{0301}child/index.html", root + "/p/sub/index.html",
                    path + "#section", path + "?q=1", "file://" + path] {
            #expect(!WorkshopCardQuery.accepts(path: bad))
        }
    }

    @Test("No inference from extension, no new application root, names and actions are constrained")
    func explicitDocument() throws {
        try isolated { f in
            for kind in [nil, "url", "shell", "app"] as [String?] {
                var card = f.card
                card.kind = kind
                #expect(!f.accepted(card))
                #expect(f.scan([card]).isEmpty)
            }
            for name in [nil, "", " ", "x\ny", String(repeating: "a", count: 65)] as [String?] {
                var card = f.card
                card.name = name
                #expect(!f.accepted(card))
            }
            let app = f.project.appendingPathComponent("Preview.app")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            #expect(!f.accepted(DevAppManifest(path: app.path)))
            for value in [app.path, f.page.absoluteString, f.page.path + "/..", "https://example.org",
                          "javascript:void(0)", f.project.path + "/../Мой проект/index.html"] {
                var card = f.card
                card.path = value
                #expect(!f.accepted(card))
            }
            let query = try #require(URL(string: f.page.absoluteString + "?next=other"))
            #expect(!DevApps.permitsHTMLPreview(at: query, under: f.root))
        }
    }

    @Test("Recheck a loaded URL after substitution of its file or its enclosing directory")
    func substitution() throws {
        try isolated { f in
            let fm = FileManager.default
            let loaded = try #require(f.scan([f.card]).first)
            let other = f.base.appendingPathComponent("other.html")
            try fm.moveItem(at: f.page, to: other)
            try fm.createSymbolicLink(at: f.page, withDestinationURL: other)
            #expect(!DevApps.permitsHTMLPreview(at: loaded.url, under: f.root))
            #expect(f.scan([f.card]).isEmpty)
            try fm.removeItem(at: f.page)
            try fm.linkItem(at: other, to: f.page)
            #expect(!f.accepted(f.card))
            try fm.removeItem(at: f.page)
            try fm.moveItem(at: other, to: f.page)
            let moved = f.base.appendingPathComponent("moved")
            try fm.moveItem(at: f.project, to: moved)
            try fm.createSymbolicLink(at: f.project, withDestinationURL: moved)
            #expect(!DevApps.permitsHTMLPreview(at: loaded.url, under: f.root))
            #expect(!f.accepted(f.card))
        }
    }

    @Test("Reject empty, executable, writable-by-others and directory targets")
    func rejectFileType() throws {
        try isolated { f in
            let fm = FileManager.default
            for mode in [0o755, 0o666, 0o664] {
                try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: f.page.path)
                #expect(!f.accepted(f.card))
            }
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.page.path)
            try Data().write(to: f.page)
            #expect(!f.accepted(f.card))
            try fm.removeItem(at: f.page)
            try fm.createDirectory(at: f.page, withIntermediateDirectories: false)
            #expect(!f.accepted(f.card))
        }
    }

    @Test("Custom PNG paths stay in the preview project without aliases")
    func iconLocation() throws {
        try isolated { f in
            let icon = f.project.appendingPathComponent("icon.png")
            let outside = f.base.appendingPathComponent("icon.png")
            let fm = FileManager.default
            try Data([0x89, 0x50, 0x4e, 0x47]).write(to: icon)
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: icon.path)
            var card = f.card
            card.icon = icon.path
            #expect(f.accepted(card))
            #expect(f.scan([card]).first?.customIconPath == icon.path)
            try fm.moveItem(at: icon, to: outside)
            try fm.createSymbolicLink(at: icon, withDestinationURL: outside)
            #expect(!f.accepted(card))
            card.icon = outside.path
            #expect(!f.accepted(card))
            card.icon = f.page.path
            #expect(!f.accepted(card))
        }
    }
}
