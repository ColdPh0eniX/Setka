import Testing
import Foundation
import SetkaCore
@testable import SetkaApp

@Suite("Guided tour placement")
struct TourPlacementTests {
    @Test func resolvesRealTargetsAndKeepsCalloutsOnScreen() throws {
        for size in [CGSize(width: 1024, height: 600), CGSize(width: 1280, height: 720),
                     CGSize(width: 2560, height: 1440), CGSize(width: 512, height: 600)] {
            let frame = CGRect(origin: .zero, size: size)
            let targets: [TourTarget: CGRect] = [
                .search: CGRect(x: size.width / 2 - 142, y: 48, width: 284, height: 34),
                .pages: CGRect(x: size.width - 62, y: size.height - 62, width: 34, height: 34),
                .settings: CGRect(x: size.width - 62, y: 44, width: 34, height: 34)
            ]
            #expect(TourPlacement.resolve(.intro, anchors: targets, size: size) == nil)
            for (step, key) in [(WelcomeStep.search, TourTarget.search), (.pages, .pages), (.workshop, .settings)] {
                let plan = try #require(TourPlacement.resolve(step, anchors: targets, size: size))
                #expect(plan.target == key)
                #expect(frame.contains(plan.panel))
                #expect(frame.contains(plan.ring))
                #expect(!plan.panel.intersects(plan.ring))
                #expect(plan.ring.midX == targets[key]?.midX)
                #expect(plan.below == (step != .pages))
            }
            var withShelf = targets
            withShelf[.dots] = CGRect(x: size.width / 2 - 30, y: size.height - 140, width: 60, height: 20)
            withShelf[.shelf] = CGRect(x: 76, y: size.height - 102, width: size.width - 152, height: 78)
            #expect(TourPlacement.resolve(.pages, anchors: withShelf, size: size)?.target == .dots)
            #expect(TourPlacement.resolve(.workshop, anchors: withShelf, size: size)?.target == .shelf)
            withShelf[.dots] = .zero
            withShelf[.shelf] = CGRect(x: -1, y: 200, width: 380, height: 78)
            #expect(TourPlacement.resolve(.pages, anchors: withShelf, size: size)?.target == .pages)
            #expect(TourPlacement.resolve(.workshop, anchors: withShelf, size: size)?.target == .settings)
        }
    }

    @Test func sharedHelpUsesTheSameGuidanceAndBrand() {
        for part in [SetkaIntroduction.search, SetkaIntroduction.add, SetkaIntroduction.folders,
                     SetkaIntroduction.settings, SetkaIntroduction.workshop, SetkaIntroduction.replay] {
            #expect(SetkaIntroduction.tourText.contains(part))
        }
        #expect(SetkaIntroduction.aboutText.contains("Сделано в Мастерской Лана Оркестра"))
        #expect(SetkaIntroduction.aboutText.contains("https://lanaorchestra.com/"))
        #expect(!SetkaIntroduction.aboutText.contains("/Users/"))
    }
}
