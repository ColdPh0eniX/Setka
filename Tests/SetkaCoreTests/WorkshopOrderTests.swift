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
        #expect(ordered.map(\.path) == ["z", "c", "a", "b"])
        #expect(WorkshopPresentation.visible(ordered, expanded: false).map(\.path) == ["z", "c", "a"])
    }
}
