import Observation
import SwiftUI

/// A fixed coordinate system: zoom never alters the measured cells or scroll extent.
struct ShelfLensGeometry: Equatable {
    let metrics: WorkshopShelfMetrics
    let count: Int

    static let headroom: CGFloat = 20
    static let inset: CGFloat = 14
    var pitch: CGFloat { metrics.cellWidth + metrics.spacing }
    var firstX: CGFloat { Self.inset + metrics.cellWidth / 2 }
    var centerY: CGFloat { Self.headroom + metrics.verticalInset + metrics.side / 2 }

    struct Effect: Equatable {
        var scale: CGFloat = 1
        var shift: CGFloat = 0
        var lift: CGFloat = 0
        static let rest = Self()
    }

    /// The ellipse is narrower vertically. Diagonal approach varies both scale and lift.
    /// Two cell pitches in either direction are enough, even on very long shelves.
    func effect(at index: Int, pointer: CGPoint) -> Effect {
        let dx = (firstX + CGFloat(index) * pitch - pointer.x) / pitch
        let dy = (centerY - pointer.y) / (metrics.side / 2 + 68)
        let falloff = 1 - dx * dx / 4 - dy * dy
        guard falloff > 0 else { return .rest }
        let strength = falloff * falloff
        return Effect(scale: 1 + metrics.zoomGrowth * strength / metrics.side,
                      shift: 12 * dx * strength, lift: 2 * strength)
    }

    func neighbors(_ pointer: CGPoint) -> Range<Int> {
        guard count > 0, pointer.x.isFinite, pointer.y.isFinite else { return 0..<0 }
        let slot = (pointer.x - firstX) / pitch
        guard slot > -2, slot < CGFloat(count) + 1 else { return 0..<0 }
        let mid = Int(slot.rounded())
        return max(0, mid - 2)..<min(count, mid + 3)
    }
}

/// Each visible artwork observes only its own effect. Motion does not re-run the
/// shelf selection, fetch icons, invalidate AppState or supply a clock at rest.
@MainActor
final class ShelfLens {
    @Observable final class Cell {
        fileprivate(set) var effect = ShelfLensGeometry.Effect.rest
    }

    private var cells: [Int: Cell] = [:]
    private var active = 0..<0
    private var last: CGPoint?
    private var offset: CGFloat = 0
    var isTracking: Bool { last != nil }

    func cell(_ index: Int) -> Cell {
        if let cell = cells[index] { return cell }
        let slot = Cell()
        cells[index] = slot
        return slot
    }

    /// Animate entry and exit only. The spatial curve handles continuous motion
    /// without starting another animation for every sample.
    func hover(_ phase: HoverPhase, in geometry: ShelfLensGeometry) {
        switch phase {
        case .active(let point):
            if isTracking {
                move(to: point, in: geometry)
            } else {
                withAnimation(.easeOut(duration: 0.12)) { move(to: point, in: geometry) }
            }
        case .ended:
            withAnimation(.easeOut(duration: 0.14)) { end() }
        }
    }

    func move(to point: CGPoint, in geometry: ShelfLensGeometry) {
        guard point.x.isFinite && point.y.isFinite else { end(); return }
        let rounded = CGPoint(x: point.x.rounded(), y: point.y.rounded())
        guard rounded != last else { return }
        last = rounded
        update(rounded, in: geometry)
    }

    func scrolled(to x: CGFloat, in geometry: ShelfLensGeometry) {
        guard x.isFinite, offset != x else { return }
        offset = x
        if let last { update(last, in: geometry) }
    }

    private func update(_ location: CGPoint, in geometry: ShelfLensGeometry) {
        let pointer = CGPoint(x: location.x + offset, y: location.y)
        let next = geometry.neighbors(pointer)
        for i in active where !next.contains(i) { reset(i) }
        for i in next {
            let effect = geometry.effect(at: i, pointer: pointer)
            let slot = cell(i)
            if effect != slot.effect { slot.effect = effect }
        }
        active = next
    }

    private func reset(_ i: Int) {
        if let slot = cells[i], slot.effect != .rest { slot.effect = .rest }
    }

    func end() {
        for i in active { reset(i) }
        active = 0..<0
        last = nil
    }
}
