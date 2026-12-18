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
