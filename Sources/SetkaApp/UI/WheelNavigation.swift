import AppKit

/// One wheel movement can deliver many unphased packets, even with no momentum flag.
/// Measure quiet time from the *last* packet so a long tail can't skip another page.
struct PageWheel {
    static let pause: TimeInterval = 0.30
    private var lastPacket: TimeInterval?
    private var travel: CGFloat = 0
    private var issued = 0

    mutating func step(delta: CGFloat, time: TimeInterval, precise: Bool) -> Int {
        guard delta.isFinite, delta != 0, time.isFinite else { return 0 }
        if let lastPacket, time < lastPacket || time - lastPacket >= Self.pause {
            self = Self()
        }
        lastPacket = time
        let direction = delta < 0 ? 1 : -1
        guard direction != issued else {
            travel = 0
            return 0
        }
        if travel.sign != delta.sign { travel = 0 }
        travel += delta
        // An intentional reversal is allowed without waiting. Ignore small recoil.
        let threshold: CGFloat = issued == 0 ? (precise ? 3 : 1) : (precise ? 12 : 3)
        guard abs(travel) >= threshold else { return 0 }
        issued = direction
        travel = 0
        return direction
    }

    static func swipeStep(offset: CGFloat, width: CGFloat, lastDelta: CGFloat) -> Int {
        let fraction = offset / max(width, 1)
        if fraction <= -0.5 || (fraction < -0.03 && lastDelta < -8) { return 1 }
        if fraction >= 0.5 || (fraction > 0.03 && lastDelta > 8) { return -1 }
        return 0
    }
}

/// A physical gesture keeps its destination and axis through its momentum.
struct ScrollGestureRouting {
    private var shelf: Bool?
    private var horizontal: Bool?
    private var wheel = PageWheel()
    private var managerTravel: CGFloat = 0
    private var managerStepped = false

    mutating func reset() { self = Self() }

    mutating func routesToShelf(phase: NSEvent.Phase, momentum: NSEvent.Phase,
                               insideShelf: Bool) -> Bool {
        if phase.contains(.began) || (phase.isEmpty && momentum.isEmpty) || shelf == nil {
            shelf = insideShelf
            horizontal = nil
        }
        let result = shelf ?? false
        if phase.contains(.cancelled) || momentum.contains(.ended) || momentum.contains(.cancelled) {
            shelf = nil
        }
        return result
    }

    enum Action: Equatable {
        case handled, native, moveShelf(CGFloat), step(Int), pan(CGFloat), settle, cancel
    }

    mutating func action(x: CGFloat, y: CGFloat, precise: Bool, time: TimeInterval,
                         phase: NSEvent.Phase, momentum: NSEvent.Phase,
                         insideShelf: Bool, pageManager: Bool) -> Action {
        guard x.isFinite, y.isFinite else { return .handled }
        let overShelf = routesToShelf(phase: phase, momentum: momentum, insideShelf: insideShelf)
        if horizontal == nil && (x != 0 || y != 0) { horizontal = abs(x) >= abs(y) }
        let delta = horizontal == true ? x : y
        if overShelf && !pageManager {
            // Keep native horizontal gestures and their inertia. Map vertical wheel lines
            // to points on the same row, including when it has reached an end.
            if horizontal != false { return .native }
            return .moveShelf(-delta * (precise ? 1 : 16))
        }
        guard momentum.isEmpty else { return .handled }
        if phase.isEmpty {
            let step = wheel.step(delta: delta, time: time, precise: precise)
            return step == 0 ? .handled : .step(step)
        }
        if phase.contains(.began) {
            wheel = PageWheel()
            managerTravel = 0
            managerStepped = false
        }
        if pageManager {
            guard !managerStepped, phase.contains(.began) || phase.contains(.changed) else {
                return .handled
            }
            managerTravel += delta
            guard abs(managerTravel) >= 18 else { return .handled }
            managerStepped = true
            return .step(managerTravel < 0 ? 1 : -1)
        }
        if phase.contains(.cancelled) { return .cancel }
        if phase.contains(.ended) { return .settle }
        if phase.contains(.began) || phase.contains(.changed) { return .pan(delta) }
        return .handled
    }
}
