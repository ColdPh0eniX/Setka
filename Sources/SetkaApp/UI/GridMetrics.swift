import AppKit

struct GridMetrics: Equatable {
    var frame: CGRect = .zero // в координатном пространстве "root"
    var columns: Int = 1
    var rows: Int = 1
    /// Доля ширины на боковые поля (у страницы 8%, у панели группы 0).
    var insetRatio: CGFloat = 0.08

    var insetX: CGFloat { frame.width * insetRatio }
    var cellSize: CGSize {
        CGSize(width: (frame.width - insetX * 2) / CGFloat(max(columns, 1)),
               height: frame.height / CGFloat(max(rows, 1)))
    }

    func indexAt(_ point: CGPoint) -> Int? {
        guard frame.width > 0 else { return nil }
        let x = point.x - frame.minX - insetX
        let y = point.y - frame.minY
        guard x >= 0, y >= 0, cellSize.width > 0, cellSize.height > 0 else { return nil }
        let col = Int(x / cellSize.width)
        let row = Int(y / cellSize.height)
        guard col >= 0, col < columns, row >= 0, row < rows else { return nil }
        return row * columns + col
    }

    func edgeDirection(at point: CGPoint) -> Int? {
        guard frame.width > 0, frame.height > 0, insetX > 0,
              frame.contains(point) else { return nil }
        if point.x < frame.minX + insetX * 0.6 { return -1 }
        if point.x > frame.maxX - insetX * 0.6 { return 1 }
        return nil
    }

    func center(of index: Int) -> CGPoint {
        let col = index % max(columns, 1)
        let row = index / max(columns, 1)
        return CGPoint(x: frame.minX + insetX + (CGFloat(col) + 0.5) * cellSize.width,
                       y: frame.minY + (CGFloat(row) + 0.5) * cellSize.height)
    }
}

