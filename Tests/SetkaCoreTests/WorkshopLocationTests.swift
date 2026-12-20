import Foundation
import Testing
@testable import SetkaCore

@Suite("Дополнительная папка проектов Мастерской")
struct WorkshopLocationTests {
    private struct Fixture {
        let base: URL
        var home: URL { base.appendingPathComponent("Локальная Сетка", isDirectory: true) }
        var location: WorkshopLocation { WorkshopLocation(home: home) }
        var marker: URL { home.appendingPathComponent("WorkshopLocation.json") }
        var projects: URL { base.appendingPathComponent("Мои проекты", isDirectory: true) }
        var project: URL { projects.appendingPathComponent("Пример", isDirectory: true) }
        var page: URL { project.appendingPathComponent("index.html") }
        var icon: URL { project.appendingPathComponent("icon.png") }
        var app: URL { project.appendingPathComponent("dist/Пример.app", isDirectory: true) }
        var binary: URL { app.appendingPathComponent("Contents/MacOS/Demo") }
        var legacy: URL { base.appendingPathComponent("Штатная") }
        var web: DevAppManifest { DevAppManifest(name: "Сайт", path: page.path, icon: icon.path, kind: "html") }
        var bundle: DevAppManifest { DevAppManifest(name: "Сборка", path: app.path, icon: icon.path) }

        func accepted(_ card: DevAppManifest) -> Bool {
            let result = DevApps.validate(manifest: card, roots: [legacy], bindingsFile: nil,
                                          htmlRoot: legacy, selection: try? location.selection())
            if case .success = result { return true }
            return false
        }
    }

    private func isolated(_ test: (Fixture) throws -> Void) throws {
        let sandbox = try #require(ProcessInfo.processInfo.environment["SETKA_IPC_TEST_DIRECTORY"])
        let base = URL(fileURLWithPath: sandbox, isDirectory: true).deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let f = Fixture(base: base)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: base) }
        for directory in [f.home, f.binary.deletingLastPathComponent()] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        }
        let info = ["CFBundleIdentifier": "org.example.demo", "CFBundlePackageType": "APPL",
                    "CFBundleExecutable": "Demo"]
        try PropertyListEncoder().encode(info).write(to: f.app.appendingPathComponent("Contents/Info.plist"))
        try Data([1]).write(to: f.binary)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.binary.path)
        try Data("<title>Сайт</title>".utf8).write(to: f.page)
        try Data([0x89, 0x50, 0x4e, 0x47]).write(to: f.icon)
        try test(f)
    }

    @Test("Выбор и сброс действуют при валидации, сканировании, адресном статусе и запуске")
    func roundTrip() throws {
        try isolated { f in
            let manifest = f.home.appendingPathComponent("web.json")
            try JSONEncoder().encode(f.web).write(to: manifest)
            try JSONEncoder().encode(["workshopRoot": f.projects.path])
                .write(to: f.home.appendingPathComponent("settings.json"))
            try f.location.validate(f.projects)
            #expect(try f.location.current() == nil)
            #expect(!f.accepted(f.web))
            #expect(!f.accepted(f.bundle))
            #expect(!WorkshopCardQuery.accepts(path: f.page.path, location: f.location))

            try f.location.set(f.projects)
            let selection = try #require(try f.location.selection())
            #expect(try f.location.current()?.path == f.projects.path)
            #expect(f.accepted(f.bundle))
            #expect(f.accepted(f.web))
            let card = try DevApps.validate(file: manifest, bindingsFile: f.home.appendingPathComponent("policy"),
                                             roots: [], htmlRoot: f.legacy, selection: selection).get()
            let items = AppScanner().scan(roots: [], extraManifests: [card, f.bundle],
                                          htmlRoot: f.legacy, selection: selection)
            #expect(items.count == 2)
            for path in [f.app.path, f.page.path] {
                #expect(WorkshopCardQuery.accepts(path: path, location: f.location))
                #expect(WorkshopCardQuery.lookup(path: path, in: items, workshopEnabled: true).loaded)
            }
            #expect(DevApps.permitsHTMLPreview(at: f.page, under: f.legacy, selection: selection))
            #expect(!WorkshopCardQuery.accepts(path: f.projects.path + "/sub/dir/index.html", location: f.location))
            // status не использует существование запрошенного файла как признак разрешения.
            #expect(WorkshopCardQuery.accepts(path: f.projects.path + "/Другой/index.html", location: f.location))

            try f.location.set(nil)
            try f.location.set(nil)
            let afterReset = try f.location.selection()
            #expect(afterReset == nil)
            #expect(!f.accepted(f.bundle))
            #expect(!f.accepted(f.web))
            #expect(!DevApps.permitsHTMLPreview(at: f.page, under: f.legacy, selection: afterReset))
            for url in [manifest, f.page, f.binary, f.icon] { #expect(FileManager.default.fileExists(atPath: url.path)) }
        }
    }

    @Test("Нельзя доверить общую, системную или служебную папку, ссылку и общую запись")
    func rejectsUnsafeRoots() throws {
        try isolated { f in
            let fm = FileManager.default
            let link = f.base.appendingPathComponent("Псевдоним")
            try fm.createSymbolicLink(at: link, withDestinationURL: f.projects)
            let internalFolder = f.home.appendingPathComponent("DevApps")
            try fm.createDirectory(at: internalFolder, withIntermediateDirectories: false)
            let user = fm.homeDirectoryForCurrentUser
            for root in [URL(fileURLWithPath: "/"), URL(fileURLWithPath: "/Applications"),
                         URL(fileURLWithPath: "/Users"), URL(fileURLWithPath: "/private/tmp"),
                         user, user.appendingPathComponent("Applications", isDirectory: true),
                         user.appendingPathComponent("Documents", isDirectory: true),
                         f.base, f.home, internalFolder, link, link.appendingPathComponent("Пример"),
                         f.app, f.binary.deletingLastPathComponent(), f.page] {
                #expect(throws: (any Error).self) { try f.location.validate(root) }
            }
            try fm.setAttributes([.posixPermissions: 0o775], ofItemAtPath: f.projects.path)
            #expect(throws: (any Error).self) { try f.location.set(f.projects) }
            #expect(try f.location.current() == nil)
        }
    }

    @Test("Подмена папки по прежнему адресу блокирует и запомненный путь. Сброс доступен без диска")
    func replacement() throws {
        try isolated { f in
            let fm = FileManager.default
            try f.location.set(f.projects)
            let previous = try #require(try f.location.selection())
            let moved = f.base.appendingPathComponent("Копия")
            try fm.moveItem(at: f.projects, to: moved)
            try fm.copyItem(at: moved, to: f.projects)
            #expect(throws: (any Error).self) { try f.location.current() }
            #expect(!f.accepted(f.bundle))
            #expect(!f.accepted(f.web))
            #expect(previous.project(for: f.page.path, html: true) == nil)
            try fm.removeItem(at: f.projects)
            try f.location.set(nil)
            #expect(try f.location.current() == nil)
            #expect(fm.fileExists(atPath: moved.path))
        }
    }

    @Test("Права хранятся отдельно, служебный файл не может быть ссылкой или общедоступным")
    func markerIntegrity() throws {
        try isolated { f in
            let fm = FileManager.default
            try f.location.set(f.projects)
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.marker.path)
            #expect(!f.accepted(f.web))
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.marker.path)
            let outside = f.base.appendingPathComponent("Разрешение")
            try fm.moveItem(at: f.marker, to: outside)
            try fm.createSymbolicLink(at: f.marker, withDestinationURL: outside)
            #expect(!f.accepted(f.bundle))
            #expect(throws: (any Error).self) { try f.location.set(f.projects) }
            try f.location.set(nil)
            #expect(fm.fileExists(atPath: outside.path))
            try fm.linkItem(at: outside, to: f.marker)
            #expect(!f.accepted(f.web))
        }
    }

    @Test("Старые проекты сохраняются. Соседи, переходы наверх, ссылки и общий доступ исключены")
    func boundaries() throws {
        try isolated { f in
            let fm = FileManager.default
            try f.location.set(f.projects)
            try fm.copyItem(at: f.projects, to: f.legacy)
            let old = DevAppManifest(name: "Другой", path: f.legacy.appendingPathComponent("Пример/index.html").path,
                                     kind: "html")
            #expect(f.accepted(old))
            let other = f.base.appendingPathComponent("Мои проекты 2")
            try fm.copyItem(at: f.projects, to: other)
            var web = f.web
            web.icon = nil
            for path in [other.path + "/Пример/index.html", f.projects.path + "/Пример/../Пример/index.html",
                         f.projects.path + "/Пример//index.html", f.projects.path + "/index.html"] {
                web.path = path
                #expect(!f.accepted(web))
            }
            var app = f.bundle
            app.icon = other.path + "/Пример/icon.png"
            #expect(!f.accepted(app))
            app.icon = nil
            app.path = f.project.path + "/../Пример/dist/Пример.app"
            #expect(!f.accepted(app))
            let link = f.project.appendingPathComponent("alias.app")
            try fm.createSymbolicLink(at: link, withDestinationURL: f.app)
            #expect(!f.accepted(DevAppManifest(path: link.path)))
            try fm.setAttributes([.posixPermissions: 0o775], ofItemAtPath: f.binary.path)
            #expect(!f.accepted(f.bundle))
            try fm.removeItem(at: f.binary)
            try fm.createSymbolicLink(at: f.binary, withDestinationURL:
                other.appendingPathComponent("Пример/dist/Пример.app/Contents/MacOS/Demo"))
            #expect(!f.accepted(f.bundle))
            try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: f.project.path)
            #expect(!f.accepted(f.web))
            try f.location.set(other)
            #expect(f.accepted(old))
            #expect(!f.accepted(f.web))
        }
    }

    @Test("Нельзя дать полке доступ к папке переносимого профиля или её родителю")
    func profileIsolation() throws {
        try isolated { f in
            let store = ProfileStorage(home: f.home)
            let state = SetkaState(layout: Layout(pages: [Page()]), settings: Settings())
            let profile = try store.move(to: f.projects, state: state)
            #expect(throws: (any Error).self) { try f.location.set(profile) }
            #expect(throws: (any Error).self) { try f.location.set(f.projects) }
            _ = try store.move(to: nil, state: state)
            #expect(throws: (any Error).self) { try f.location.set(profile) }
            #expect(throws: (any Error).self) { try f.location.set(f.projects) }
            try f.location.set(f.project)
            #expect(try f.location.current()?.path == f.project.path)
            #expect(throws: (any Error).self) { try store.destination(for: f.project) }
        }
    }
}
