import Foundation
import Testing
@testable import SetkaCore

@Suite("Workshop presentation and compatibility")
struct WorkshopPresentationTests {
    @Test func legacyMetadataAndSettings() throws {
        let manifest = try JSONDecoder().decode(DevAppManifest.self, from: Data(#"{"path":"/tmp/App.app"}"#.utf8))
        #expect(manifest.appID == nil)
        #expect(manifest.stage == nil)
        let settings = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        #expect(settings.showWorkshop)
        var hidden = settings
        hidden.showWorkshop = false
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(hidden)).showWorkshop == false)
    }

    @Test func stagePriorityAndDuplicatePaths() {
        let stages = ["development", "alpha", "beta", "rc", "production"]
        let items = stages.map { AppItem(path: "/tmp/\($0).app", name: $0, bundleID: nil, appID: "demo", stage: $0) }
        let chosen = WorkshopPresentation.visible(items + [items[0]], expanded: false)
        #expect(Set(chosen.compactMap(\.stage)) == Set(["production", "rc", "beta"]))
        #expect(WorkshopPresentation.visible(items + [items[0]], expanded: true).count == 5)
    }

    @Test func allEntriesRetainedAndLegacyFamiliesStaySeparate() {
        let family = (0..<5).map { AppItem(path: "/tmp/\($0).app", name: "Build \($0)", bundleID: "same.bundle", appID: "demo", stage: "beta") }
        let legacy = (5..<7).map { AppItem(path: "/tmp/\($0).app", name: "Legacy", bundleID: "same.bundle") }
        let items = family + legacy
        #expect(WorkshopPresentation.visible(items, expanded: false).count == 5)
        #expect(WorkshopPresentation.visible(items, expanded: true) == items)
        #expect(WorkshopStage(manifestValue: "pre-alpha") == .dev)
        #expect(WorkshopStage(manifestValue: "typo") == nil)
    }
}
