import Combine
import SwiftUI

/// Keep high-frequency scrolling local to the row. AppState and the grid do not
/// observe either the scroll position or the size of the row.
@MainActor
enum WorkshopWheel {
    fileprivate static let movement = PassthroughSubject<CGFloat, Never>()

    static func move(by distance: CGFloat) {
        guard distance.isFinite, distance != 0 else { return }
        movement.send(distance)
    }
}

@MainActor
final class ShelfWheelOffset {
    private(set) var current: CGFloat = 0
    private var limit: CGFloat = 0

    func update(_ geometry: ScrollGeometry) {
        let insets = geometry.contentInsets
        limit = max(0, geometry.contentSize.width + insets.leading + insets.trailing
                    - geometry.containerSize.width)
        current = min(max(geometry.contentOffset.x + insets.leading, 0), limit)
    }

    func advance(by distance: CGFloat) -> CGFloat? {
        let next = min(max(current + distance, 0), limit)
        guard next != current else { return nil }
        // More than one packet can arrive before SwiftUI reports the new geometry.
        current = next
        return next
    }
}

private struct WorkshopWheelScrolling: ViewModifier {
    let onOffset: (CGFloat) -> Void
    @State private var position = ScrollPosition()
    @State private var offset = ShelfWheelOffset()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in
                offset.update(geometry)
                onOffset(offset.current)
            }
            .onReceive(WorkshopWheel.movement) { distance in
                if let x = offset.advance(by: distance) { position.scrollTo(x: x) }
            }
    }
}

extension View {
    func workshopWheelScrolling(onOffset: @escaping (CGFloat) -> Void) -> some View {
        modifier(WorkshopWheelScrolling(onOffset: onOffset))
    }
}
