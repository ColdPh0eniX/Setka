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
        let chosen = WorkshopPresentation.visible(items + [items[0]])
        #expect(chosen.count == 3)
        #expect(Set(chosen.compactMap(\.stage)) == Set(["production", "beta", "alpha"]))
        #expect(WorkshopPresentation.visible([items[0], items[0]]) == [items[0]])
        #expect(WorkshopStage(manifestValue: "pre-alpha") == .dev)
        #expect(WorkshopStage(manifestValue: "typo") == nil)
    }

    @Test func missingFamilyFallsBackToBundleThenPath() {
        let items = (0..<5).map {
            AppItem(path: "/legacy/\($0).app", name: "Legacy", bundleID: "same.bundle")
        }
        let explicit = AppItem(path: "/release.app", name: "Release", bundleID: nil,
                               appID: "same.bundle", stage: "release")
        let independent = AppItem(path: "/other.app", name: "Other", bundleID: "same.bundle", appID: "other")
        let noID = (0..<5).map { AppItem(path: "/unknown/\($0).app", name: "Unknown", bundleID: nil) }
        let all = items + [explicit, independent] + noID
        #expect(WorkshopPresentation.visible(all) == Array(items.prefix(2)) + [explicit, independent] + noID)
        #expect(WorkshopPresentation.visible(all).count == 9)
    }

    @Test func repeatedStagesNeverDisplaceOtherChannels() {
        let items = ["production", "release", "release", "release", "beta", "alpha"].enumerated().map {
            AppItem(path: "/\($0.offset).app", name: "Demo", bundleID: "demo", stage: $0.element)
        }
        for order in [items, Array(items.reversed())] {
            #expect(Set(WorkshopPresentation.visible(order).map(\.path)) == Set(["/0.app", "/4.app", "/5.app"]))
        }
        #expect(WorkshopPresentation.visible(Array(items.prefix(4))) == [items[0]])
        #expect(WorkshopPresentation.visible(Array(items.prefix(5))) == [items[0], items[4]])
    }

    @Test func receiptSeparatesLoadedSelectedAndEnabledForDifferentBundleIDs() {
        let items = ["release", "beta", "alpha", "rc", "beta"].enumerated().map { i, stage in
            AppItem(path: "/\(i).app", name: "Demo", bundleID: "org.demo.\(i)", isDev: true,
                    appID: "org.demo.\(i)", stage: stage, familyID: "org.demo")
        }
        #expect(WorkshopPresentation.visible(items) == Array(items.prefix(3)))
        #expect(WorkshopPresentation.visible([items[4], items[1]]) == [items[1]])
        for i in items.indices {
            let receipt = WorkshopCardQuery.lookup(path: items[i].path, in: items, workshopEnabled: false)
            #expect(receipt.loaded && !receipt.workshopEnabled)
            #expect(receipt.familyID == "org.demo")
            #expect(receipt.selectedForShelf == (i < 3))
        }
        #expect(WorkshopCardQuery.lookup(path: "/missing.app", in: items,
                                         workshopEnabled: true).selectedForShelf == nil)
    }

    @Test func limitsApplyIndependentlyToEveryFamily() {
        let items = (0..<40).flatMap { family in
            (0..<8).map { build in
                AppItem(path: "/\(family)-\(build).app", name: "Demo", bundleID: nil,
                        appID: "org.demo.\(family)", stage: ["release", "beta", "alpha"][build % 3], version: "1.\(build)")
            }
        }
        let shown = WorkshopPresentation.visible(items)
        let families = Dictionary(grouping: shown, by: WorkshopPresentation.family(of:))
        #expect(families.count == 40)
        #expect(families.values.allSatisfy { $0.count == 3 })
        #expect(WorkshopPresentation.visible(shown) == shown)
    }
}
