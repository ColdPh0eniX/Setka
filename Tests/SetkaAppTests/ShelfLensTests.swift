import SwiftUI
import Testing
@testable import SetkaApp

@Suite("Полка Лана Оркестра")
@MainActor struct ShelfLensTests {
    private let g = ShelfLensGeometry(metrics: WorkshopShelfMetrics(side: 56), count: 9)

    @Test func centerAndDiagonal() {
        let center = CGPoint(x: g.firstX + g.pitch * 3, y: g.centerY)
        let peak = g.effect(at: 3, pointer: center)
        let left = g.effect(at: 2, pointer: center)
        let right = g.effect(at: 4, pointer: center)
        #expect(peak.scale * 56 == 80)
        #expect(peak.shift == 0)
        #expect(left.scale == right.scale && left.scale < peak.scale)
        #expect(left.shift == -right.shift && left.shift < 0)
        #expect(g.effect(at: 5, pointer: center) == .rest)
        let middle = CGPoint(x: center.x + g.pitch / 2, y: center.y)
        let diagonal = CGPoint(x: middle.x, y: middle.y - 36)
        let near = g.effect(at: 3, pointer: middle)
        let far = g.effect(at: 3, pointer: diagonal)
        #expect(near.scale == g.effect(at: 4, pointer: middle).scale)
        #expect(far.scale == g.effect(at: 4, pointer: diagonal).scale)
        #expect(near.scale > far.scale && far.scale > 1)
        #expect(near.lift > far.lift && far.lift > 0)
    }

    @Test(arguments: [32, 40, 56, 64, 72, 96])
    func boundsAndSeparation(side: Int) {
        let metrics = WorkshopShelfMetrics(side: CGFloat(side))
        let row = ShelfLensGeometry(metrics: metrics, count: 2)
        for x in stride(from: CGFloat.zero, through: 2 * row.firstX + row.pitch, by: 1) {
            let point = CGPoint(x: x, y: row.centerY)
            let a = row.effect(at: 0, pointer: point)
            let b = row.effect(at: 1, pointer: point)
            let halfA = a.scale * metrics.side / 2
            let halfB = b.scale * metrics.side / 2
            let left = row.firstX + a.shift
            let right = row.firstX + row.pitch + b.shift
            #expect(left - halfA > 3)
            #expect(right + halfB + 3 < 2 * row.firstX + row.pitch)
            #expect(left + halfA + 3 < right - halfB)
            #expect(row.centerY + metrics.side / 2 - 2 * halfA - a.lift >= 3)
        }
    }

    @Test func boundedWork() {
        let long = ShelfLensGeometry(metrics: g.metrics, count: 10_000)
        for i in [-2, 0, 1, 200, 9999, 10001] {
            let point = CGPoint(x: long.firstX + long.pitch * CGFloat(i), y: long.centerY)
            let range = long.neighbors(point)
            #expect(range.count <= 5 && range.lowerBound >= 0 && range.upperBound <= long.count)
            if (0..<long.count).contains(i) { #expect(range.contains(i)) }
        }
        #expect(long.neighbors(CGPoint(x: CGFloat.infinity, y: 1)).isEmpty)
        #expect(long.neighbors(CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 1)).isEmpty)
    }

    @Test func stationaryPointerFollowsScrollAndClears() {
        let lens = ShelfLens()
        let first = lens.cell(0), last = lens.cell(8)
        let center = CGPoint(x: g.firstX, y: g.centerY)
        lens.hover(.active(center), in: g)
        #expect(lens.isTracking)
        let peak = first.effect
        #expect(peak.scale > 1 && last.effect == .rest)
        lens.scrolled(to: 8 * g.pitch, in: g)
        #expect(last.effect == peak && first.effect == .rest)
        lens.hover(.ended, in: g)
        #expect(!lens.isTracking)
        lens.scrolled(to: 0, in: g)
        #expect(last.effect == .rest && first.effect == .rest)
        lens.hover(.active(center), in: g)
        #expect(first.effect == peak)
        lens.move(to: CGPoint(x: CGFloat.nan, y: 5), in: g)
        #expect(first.effect == .rest)
    }
}
