import Foundation
import Testing
@testable import SetkaCore

@Suite("Workshop version labels")
struct WorkshopVersionTests {
    // Keep roots local to the test. No production paths, IPC or global scanner overrides.
    private func isolatedApp(_ body: (URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        // Foundation normalizes /private/var when it enumerates a directory.
        // Match the exact path contract of status --path under the isolated test root.
        let sandbox = try #require(ProcessInfo.processInfo.environment["SETKA_IPC_TEST_DIRECTORY"])
        let root = URL(fileURLWithPath: sandbox).deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Example/Example.app")
        let contents = app.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "org.example.demo", "CFBundleShortVersionString": "9.0"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        try body(root, app)
    }

    @Test("Only short, single-line version labels are accepted")
    func labels() throws {
        try isolatedApp { root, app in
            let policy = root.appendingPathComponent("WorkshopBindings.json")
            for value in ["1", "0.9.3", "1.0-rc.2", "2.3+14", "1234567890123456"] {
                let raw = DevAppManifest(path: app.path, version: value)
                let card = try DevApps.validate(manifest: raw, roots: [root], bindingsFile: policy).get()
                #expect(card.version == value)
                #expect(card.stage == nil)
            }
            for value in ["", " 1", "1 ", "1.0\n", "a", "1.0\t", "1.0\u{202E}", "1..2",
                          "1.", "1/2", "1-β", "1+-rc", "1-beta+", "12345678901234567"] {
                let raw = DevAppManifest(path: app.path, stage: "beta", version: value)
                guard case .failure(.badMetadata) = DevApps.validate(
                    manifest: raw, roots: [root], bindingsFile: policy) else {
                    Issue.record("Accepted invalid version or reported the wrong reason")
                    continue
                }
            }
        }
        let number = Data(#"{"path":"/Example.app","version":1.2}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(DevAppManifest.self, from: number) }
    }

    @Test("One loaded version for a standalone or previously installed package")
    func scanAndLookup() throws {
        try isolatedApp { root, app in
            let manifest = DevAppManifest(name: "Example", path: app.path, appID: "org.example.demo",
                                          stage: "beta", version: "1.2.3", familyID: "org.example")
            let bytes = try JSONEncoder().encode(manifest)
            let decoded = try JSONDecoder().decode(DevAppManifest.self, from: bytes)
            let card = try DevApps.validate(manifest: decoded, roots: [root],
                                            bindingsFile: root.appendingPathComponent("WorkshopBindings.json")).get()
            let installed = app.deletingLastPathComponent()
            let rootSets: [[URL]] = [[], [installed], [installed, installed]]
            for roots in rootSets {
                let items = AppScanner().scan(roots: roots, extraManifests: [card, card])
                #expect(items.count == 1)
                let item = try #require(items.first)
                #expect(item.isDev && item.version == "1.2.3")
                #expect(item.path == app.path)
                let result = WorkshopCardQuery.lookup(path: app.path, in: items, workshopEnabled: true)
                #expect(result.selectedForShelf == true && result.familyID == "org.example")
                #expect(result.loaded && result.version == "1.2.3" && result.stage == "beta")
                let encoded = try JSONEncoder().encode(IPCResponse(ok: true, workshopCard: result))
                let reply = try JSONDecoder().decode(IPCResponse.self, from: encoded)
                #expect(reply.workshopCard == result)
            }
            let unversioned = DevAppManifest(path: app.path, stage: "alpha")
            let items = AppScanner().scan(roots: [installed], extraManifests: [unversioned])
            #expect(items.first?.stage == "alpha")
            #expect(items.first?.version == nil)
        }
    }

    @Test("Old manifests and status receipts remain valid and omit an absent version")
    func legacy() throws {
        let raw = Data(#"{"path":"/Demo.app","stage":"alpha"}"#.utf8)
        let manifest = try JSONDecoder().decode(DevAppManifest.self, from: raw)
        #expect(manifest.version == nil)
        let old = Data(#"{"path":"/Demo.app","loaded":true,"workshopEnabled":true}"#.utf8)
        let status = try JSONDecoder().decode(IPCWorkshopCardStatus.self, from: old)
        #expect(status.version == nil)
        let data = try JSONEncoder().encode(status)
        let keys = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(keys?["version"] == nil)
    }
}
