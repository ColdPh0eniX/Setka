import Darwin
import Foundation
import Testing
@testable import SetkaCore

@Suite("Workshop bindings")
struct WorkshopBindingsTests {
    private struct Fixture {
        let root: URL
        let id = "org.example.Demo"
        var app: URL { root.appendingPathComponent("Outside/Demo.app") }
        var executable: URL { app.appendingPathComponent("Contents/MacOS/Demo") }
        var info: URL { app.appendingPathComponent("Contents/Info.plist") }
        var policy: URL { root.appendingPathComponent("WorkshopBindings.json") }
        var projects: URL { root.appendingPathComponent("Projects") }
        var card: DevAppManifest { DevAppManifest(path: app.path, appID: id, stage: "development") }
        var grant: [String: String] { ["path": app.path, "bundleID": id] }

        func writeInfo(id: String? = nil, executable: String = "Demo", type: String = "APPL") throws {
            let fields = ["CFBundleIdentifier": id ?? self.id, "CFBundlePackageType": type,
                          "CFBundleExecutable": executable]
            try PropertyListEncoder().encode(fields).write(to: info)
        }

        func writePolicy(_ grants: [[String: String]]? = nil) throws {
            try JSONEncoder().encode(grants ?? [grant]).write(to: policy, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: policy.path)
        }

        func accepted(_ candidate: DevAppManifest? = nil) -> DevAppManifest? {
            try? DevApps.validate(manifest: candidate ?? card, roots: [projects], bindingsFile: policy).get()
        }
    }

    private func isolated(_ test: (Fixture) throws -> Void) throws {
        let fm = FileManager.default
        // Foundation can shorten /private/var/... to the symlink /var/....
        // Place these fixtures inside the isolated workspace on /private/tmp.
        let sandbox = try #require(ProcessInfo.processInfo.environment["SETKA_IPC_TEST_DIRECTORY"])
        let root = URL(fileURLWithPath: sandbox).deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let f = Fixture(root: root)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: f.executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: f.executable)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.executable.path)
        try f.writeInfo()
        try f.writePolicy()
        try test(f)
    }

    @Test("A display family cannot grant or replace a binding")
    func familyIsNotABinding() throws {
        try isolated { f in
            var card = f.card
            card.familyID = "org.demo"
            #expect(f.accepted(card)?.familyID == "org.demo")
            for bad in ["", "one/two", "a b", "a\nb", String(repeating: "a", count: 65)] {
                card.familyID = bad
                #expect(f.accepted(card) == nil)
            }
            card.familyID = f.id
            card.appID = "org.example.Other"
            #expect(f.accepted(card) == nil)
            card.appID = nil
            #expect(f.accepted(card) == nil)
            card.appID = f.id
            try f.writePolicy([])
            #expect(f.accepted(card) == nil)
        }
    }

    @Test("An Applications link cannot replace the approved project or bound path",
          arguments: [false, true])
    func duplicateLinks(useBinding: Bool) throws {
        try isolated { f in
            let fm = FileManager.default
            let apps = f.root.appendingPathComponent("Applications")
            let link = apps.appendingPathComponent("Мираж.app")
            let target = useBinding ? f.app : f.projects.appendingPathComponent("Мираж/Мираж.app")
            if !useBinding {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: f.app, to: target)
            }
            try fm.createDirectory(at: apps, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: link, withDestinationURL: target)
            let card = try #require(f.accepted(DevAppManifest(name: "Мираж", path: target.path,
                appID: f.id, stage: "release", version: "1.26")))
            let scanner = AppScanner()
            let scanned = scanner.scan(roots: [apps, apps], extraManifests: [card])
            #expect(scanned.count == 1)
            let item = try #require(scanned.first)
            #expect(item.isDev && item.name == "Мираж" && item.stage == "release" && item.version == "1.26")
            #expect(item.path == target.path)
            #expect(WorkshopCardQuery.lookup(path: target.path, in: scanned, workshopEnabled: true).loaded)
            #expect(!WorkshopCardQuery.lookup(path: link.path, in: scanned, workshopEnabled: true).loaded)
            let launch = DevAppManifest(path: item.url.path, appID: item.appID)
            #expect(f.accepted(launch) != nil)
            #expect(f.accepted(DevAppManifest(path: link.path, appID: item.appID)) == nil)

            // Redirecting an unrelated shortcut cannot redirect a previously loaded card.
            let other = f.root.appendingPathComponent("Other.app")
            try fm.copyItem(at: f.app, to: other)
            try fm.removeItem(at: link)
            try fm.createSymbolicLink(at: link, withDestinationURL: other)
            #expect(item.url.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path)
            if useBinding {
                try f.writePolicy([])
            } else {
                try fm.removeItem(at: target)
                try fm.createSymbolicLink(at: target, withDestinationURL: other)
            }
            #expect(f.accepted(launch) == nil)
        }
    }

    @Test("An exact binding accepts only its bundle and normalizes stage, without a custom icon")
    func exactIdentity() throws {
        try isolated { f in
            let manifest = try #require(f.accepted())
            #expect(manifest.stage == "dev")
            #expect(manifest.appID == f.id)
            #expect(manifest.icon == nil)
            #expect(f.accepted(DevAppManifest(path: f.app.path)) == nil)
            #expect(f.accepted(DevAppManifest(path: f.app.path, appID: "org.example.Other")) == nil)
            #expect(f.accepted(DevAppManifest(path: f.app.path, icon: f.info.path, appID: f.id)) == nil)
            let other = f.app.deletingLastPathComponent().appendingPathComponent("Other.app")
            try FileManager.default.copyItem(at: f.app, to: other)
            #expect(f.accepted(DevAppManifest(path: other.path, appID: f.id)) == nil)
            try f.writePolicy([])
            #expect(f.accepted() == nil)
        }
    }

    @Test("A missing, ambiguous, oversized or non-private policy never authorizes an external app")
    func invalidPolicies() throws {
        try isolated { f in
            let fm = FileManager.default
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.policy.path)
            #expect(f.accepted() == nil)
            try f.writePolicy([f.grant, f.grant])
            #expect(f.accepted() == nil)
            try f.writePolicy()
            let data = try Data(contentsOf: f.policy)
            try (data + Data(repeating: 32, count: 65536)).write(to: f.policy)
            #expect(f.accepted() == nil)
            try Data("invalid".utf8).write(to: f.policy)
            #expect(f.accepted() == nil)
            try fm.removeItem(at: f.policy)
            #expect(f.accepted() == nil)
            #expect(mkfifo(f.policy.path, 0o600) == 0)
            #expect(f.accepted() == nil)
            let ordinary = f.projects.appendingPathComponent("Local/Demo.app")
            try fm.createDirectory(at: ordinary, withIntermediateDirectories: true)
            #expect(f.accepted(DevAppManifest(path: ordinary.path)) != nil)
        }
    }

    @Test("Rejected aliases include symlinked ancestors and paths into an ordinary root")
    func noAliases() throws {
        try isolated { f in
            let fm = FileManager.default
            let copy = f.root.appendingPathComponent("PolicyCopy")
            try fm.moveItem(at: f.policy, to: copy)
            try fm.createSymbolicLink(at: f.policy, withDestinationURL: copy)
            #expect(f.accepted() == nil)
            try fm.removeItem(at: f.policy)
            try fm.moveItem(at: copy, to: f.policy)
            let alias = f.root.appendingPathComponent("Alias")
            try fm.createSymbolicLink(at: alias, withDestinationURL: f.app.deletingLastPathComponent())
            for path in [alias.appendingPathComponent("Demo.app").path, f.root.path + "/Outside/./Demo.app"] {
                try f.writePolicy([["path": path, "bundleID": f.id]])
                #expect(f.accepted(DevAppManifest(path: path, appID: f.id)) == nil)
            }
            try f.writePolicy()
            let redirected = f.projects.appendingPathComponent("Local/Demo.app")
            try fm.createDirectory(at: redirected.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: f.app, to: redirected)
            try fm.createSymbolicLink(at: f.app, withDestinationURL: redirected)
            #expect(f.accepted() == nil)
        }
    }

    @Test("Replacement, missing or linked executables and a changed Info.plist invalidate the card")
    func replacement() throws {
        try isolated { f in
            let fm = FileManager.default
            #expect(f.accepted() != nil)
            try f.writeInfo(id: "org.example.Other")
            #expect(f.accepted() == nil)
            try f.writeInfo(type: "BNDL")
            #expect(f.accepted() == nil)
            try f.writeInfo(executable: "../MacOS/Demo")
            #expect(f.accepted() == nil)
            try f.writeInfo()
            #expect(f.accepted() != nil)
            let other = f.root.appendingPathComponent("Demo")
            try fm.moveItem(at: f.executable, to: other)
            #expect(f.accepted() == nil)
            try fm.createSymbolicLink(at: f.executable, withDestinationURL: other)
            #expect(f.accepted() == nil)
            try fm.removeItem(at: f.executable)
            try fm.moveItem(at: other, to: f.executable)
            try fm.moveItem(at: f.info, to: other)
            try fm.createSymbolicLink(at: f.info, withDestinationURL: other)
            #expect(f.accepted() == nil)
        }
    }
}
