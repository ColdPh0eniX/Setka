import AppKit
import SwiftUI
import Testing
@testable import SetkaApp

@Suite("Навигация колесом и тачпадом")
struct WheelNavigationTests {
    @Test("Серия сигналов бокового колеса открывает соседнюю страницу в обе стороны")
    func wheelBurst() {
        for sign: CGFloat in [-1, 1] {
            var wheel = PageWheel()
            let steps = (0..<30).map { index in
                wheel.step(delta: sign * 12, time: Double(index) * 0.04, precise: false)
            }
            #expect(steps.first == -Int(sign))
            #expect(steps.dropFirst().allSatisfy { $0 == 0 })
            let afterPause = wheel.step(delta: sign * 3, time: 1.6, precise: false)
            #expect(afterPause == -Int(sign))
        }
    }

    @Test("Плавное колесо накапливает малые импульсы, отскок не отменяет переход")
    func precisionWheel() {
        var wheel = PageWheel()
        let packets: [CGFloat] = [-1, -1, -1, -4, 1, -2, 6, 6, 8]
        let steps = packets.enumerated().map { index, delta in
            wheel.step(delta: delta, time: Double(index) / 100, precise: true)
        }
        #expect(steps == [0, 0, 1, 0, 0, 0, 0, -1, 0])
        let invalid = wheel.step(delta: .infinity, time: 0.25, precise: true)
        #expect(invalid == 0)
    }

    @Test("Большая дельта и короткий взмах не перескакивают через страницу")
    func swipeLimits() {
        #expect(PageWheel.swipeStep(offset: -6_000, width: 1200, lastDelta: -100) == 1)
        #expect(PageWheel.swipeStep(offset: 6_000, width: 1200, lastDelta: 100) == -1)
        #expect(PageWheel.swipeStep(offset: -90, width: 1200, lastDelta: -12) == 1)
        #expect(PageWheel.swipeStep(offset: 90, width: 1200, lastDelta: 2) == 0)
    }

    @Test("На сетке ось сохраняется до отпускания, отмена и инерция не листают")
    func trackpad() {
        var route = ScrollGestureRouting()
        func send(_ x: CGFloat, _ y: CGFloat, _ phase: NSEvent.Phase,
                  momentum: NSEvent.Phase = []) -> ScrollGestureRouting.Action {
            route.action(x: x, y: y, precise: true, time: 0, phase: phase,
                         momentum: momentum, insideShelf: false, pageManager: false)
        }
        let actions = [send(-4, 1, .began), send(-3, 5, .changed), send(0, 0, .ended),
                       send(-10, 0, [], momentum: .began), send(-5, 0, [], momentum: .ended),
                       send(0, 2, .began), send(0, 30, .changed), send(0, 0, .cancelled)]
        #expect(actions == [.pan(-4), .pan(-3), .settle, .handled, .handled,
                            .pan(2), .pan(30), .cancel])
    }

    @Test("На полке горизонтальный жест остаётся нативным, вертикальный двигает только ряд")
    func shelfRoute() {
        var route = ScrollGestureRouting()
        func send(_ x: CGFloat, _ y: CGFloat, phase: NSEvent.Phase = [],
                  momentum: NSEvent.Phase = [], inside: Bool = true) -> ScrollGestureRouting.Action {
            route.action(x: x, y: y, precise: !phase.isEmpty || !momentum.isEmpty, time: 0,
                         phase: phase, momentum: momentum, insideShelf: inside, pageManager: false)
        }
        let actions = [send(-3, 0), send(0, -3), send(0, 3), send(0, -12, phase: .began),
                       send(4, -2, phase: .changed, inside: false), send(0, 0, phase: .ended),
                       send(0, -6, momentum: .began, inside: false),
                       send(0, -3, momentum: .ended, inside: false), send(-3, 0, inside: false)]
        #expect(actions == [.native, .moveShelf(48), .moveShelf(-48), .moveShelf(12),
                            .moveShelf(2), .moveShelf(0), .moveShelf(6), .moveShelf(3), .step(1)])
    }

    @MainActor
    @Test("Полка ограничивает прокрутку содержимым и учитывает изменение ширины")
    func shelfExtent() {
        let offset = ShelfWheelOffset()
        func update(_ width: CGFloat, _ x: CGFloat = 0) {
            offset.update(ScrollGeometry(contentOffset: CGPoint(x: x, y: 0),
                                         contentSize: CGSize(width: width, height: 100),
                                         contentInsets: EdgeInsets(),
                                         containerSize: CGSize(width: 600, height: 100)))
        }
        update(580)
        #expect(offset.advance(by: 100) == nil)
        update(900)
        #expect(offset.advance(by: 100) == 100)
        #expect(offset.advance(by: 100) == 200)
        #expect(offset.advance(by: 200) == 300)
        #expect(offset.advance(by: 1) == nil)
        update(750, 150)
        #expect(offset.advance(by: -30) == 120)
        #expect(offset.advance(by: -400) == 0)
    }

    @Test("В миниатюрах страниц один шаг на жест даже над областью полки")
    func manager() {
        var route = ScrollGestureRouting()
        func send(_ delta: CGFloat, _ phase: NSEvent.Phase) -> ScrollGestureRouting.Action {
            route.action(x: delta, y: 0, precise: true, time: 0, phase: phase,
                         momentum: [], insideShelf: true, pageManager: true)
        }
        let actions = [send(-5, .began), send(-15, .changed), send(-120, .changed),
                       send(0, .ended), send(25, .began), send(0, .ended)]
        #expect(actions == [.handled, .step(1), .handled, .handled, .step(-1), .handled])
    }
}
