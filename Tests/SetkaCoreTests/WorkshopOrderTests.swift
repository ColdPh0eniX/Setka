import Testing
import SetkaCore

@Test("Same-name workshop builds retain their order after a rescan")
func stableWorkshopOrder() {
    func item(_ stage: String, _ path: String) -> AppItem {
        AppItem(path: path, name: "Demo", bundleID: nil, isDev: true, appID: "demo", stage: stage)
    }
    let items = [item("beta", "b"), item("beta", "a"), item("release", "z"), item("rc", "c")]
    for input in [items, Array(items.reversed())] {
        let ordered = input.sorted(by: WorkshopPresentation.orderedBefore)
        #expect(ordered.map(\.path) == ["z", "a", "b", "c"])
        #expect(WorkshopPresentation.visible(ordered).map(\.path) == ["z", "a", "c"])
    }
}

@Test("Legacy alpha occupies the same place before RC across rescans")
func stableLegacyAlphaOrder() {
    let items = ["rc", "pre-alpha", "development", "dev", "beta", "release", "alpha"].enumerated().map {
        AppItem(path: "/\($0.offset).app", name: "Demo", bundleID: nil, isDev: true,
                appID: "demo", stage: $0.element)
    }
    for input in [items, Array(items.reversed())] {
        let ordered = input.sorted(by: WorkshopPresentation.orderedBefore)
        #expect(WorkshopPresentation.visible(ordered).compactMap(\.stage) == ["release", "beta", "alpha"])
        let legacy = ordered.filter { $0.stage != "alpha" }
        #expect(WorkshopPresentation.visible(legacy).compactMap(\.stage) == ["release", "beta", "pre-alpha"])
        let early = legacy.filter { $0.stage != "release" && $0.stage != "beta" }
        #expect(WorkshopPresentation.visible(early).compactMap(\.stage) == ["pre-alpha", "rc"])
    }
}
