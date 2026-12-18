import SwiftUI
import SetkaCore

/// Only three screens exist at a time, regardless of the total page count.
struct PageStrip {
    let count: Int
    let selected: Int
    let width: CGFloat
    let screen: CGSize

    init(count: Int, selected: Int, viewport: CGSize) {
        self.count = max(count, 0)
        self.selected = min(max(selected, 0), max(count - 1, 0))
        let aspect = min(2, max(viewport.width / max(viewport.height, 1), 1.3))
        let visibleWidth: CGFloat = count > 1 ? 1.68 : 1
        let card = min(528, max(1, viewport.width - 80) / visibleWidth,
                       max(1, viewport.height - 210) * aspect)
        screen = CGSize(width: card, height: card / aspect)
        width = card * visibleWidth
    }

    var visible: Range<Int> {
        max(0, selected - 1) ..< min(count, selected + 2)
    }

    func offset(of index: Int) -> CGFloat {
        CGFloat(index - selected) * (screen.width + 16)
    }

    func neighbor(_ direction: Int) -> Int? {
        let target = selected + direction.signum()
        return target != selected && (0 ..< count).contains(target) ? target : nil
    }

    func dropTarget(_ translation: CGSize) -> Int? {
        let distance = abs(translation.width)
        guard distance >= screen.width * 0.22, distance > abs(translation.height) else { return nil }
        return neighbor(translation.width > 0 ? 1 : -1)
    }
}

/// Preserve each slot (including empty folders) and the same folder order as GroupIconView.
struct PageMiniaturePlan: Equatable {
    enum Tile: Equatable {
        case app(String)
        case folder([String])
    }

    let tiles: [Tile]
    let mini: Int
    let revision: Int

    init(page: Page, settings: AppSettings, revision: Int) {
        self.revision = revision
        let count = settings.groupMiniGrid
        mini = count
        tiles = page.nodes.map { node in
            switch node {
            case .app(let path): .app(path)
            case .group(let group): .folder(Array(group.allAppPaths.prefix(count * count)))
            }
        }
    }
}

/// One canvas per preview, without interactive app views, timers or full-size screenshots.
struct PageMiniature: View {
    let plan: PageMiniaturePlan
    let settings: AppSettings
    let apps: [String: AppItem]
    @Environment(\.setkaPalette) private var theme
    @State private var images: [String: Image] = [:]

    @MainActor
    private static func previewIcon(_ app: AppItem, size: CGFloat) async -> Image {
        let image = await IconCache.shared.icon(for: app.path, pixelSize: size,
                                                customIconFile: app.customIconPath)
        return Image(nsImage: image)
    }

    var body: some View {
        Canvas { context, size in
            let field = CGRect(origin: .zero, size: size).insetBy(dx: 0, dy: size.height * 0.07)
            let metrics = GridMetrics(frame: field, columns: settings.columns, rows: settings.rows)
            let side = min(metrics.cellSize.width * 0.72, metrics.cellSize.height * 0.62, 48)
            for (index, tile) in plan.tiles.enumerated() {
                let center = metrics.center(of: index)
                let rect = CGRect(x: center.x - side / 2, y: center.y - side / 2,
                                  width: side, height: side)
                switch tile {
                case .app(let path):
                    if let image = images[path] {
                        context.draw(image, in: rect)
                    } else {
                        context.fill(Path(roundedRect: rect, cornerRadius: side * 0.23),
                                     with: .color(theme.raised))
                    }
                case .folder(let paths):
                    let frame = Path(roundedRect: rect, cornerRadius: side * 0.22)
                    context.fill(frame, with: .color(theme.raised))
                    context.stroke(frame, with: .color(theme.textDim.opacity(0.5)), lineWidth: 0.6)
                    let cell = side * 0.84 / CGFloat(plan.mini)
                    for (i, path) in paths.enumerated() {
                        guard let icon = images[path] else { continue }
                        let x = rect.minX + side * 0.08 + cell * CGFloat(i % plan.mini)
                        let y = rect.minY + side * 0.08 + cell * CGFloat(i / plan.mini)
                        context.draw(icon, in: CGRect(x: x, y: y, width: cell, height: cell))
                    }
                }
            }
        }
        .task(id: plan) {
            var jobs: [(AppItem, CGFloat)] = []
            var seen = Set<String>()
            for tile in plan.tiles {
                let paths: [String]
                let size: CGFloat
                switch tile {
                case .app(let path):
                    paths = [path]
                    size = 64
                case .folder(let children):
                    paths = children
                    size = 32
                }
                for path in paths {
                    guard !Task.isCancelled else { return }
                    guard let app = apps[path], seen.insert(path).inserted else { continue }
                    jobs.append((app, size))
                }
            }

            // At most two outstanding requests per miniature, sharing IconCache's
            // bounded queue. A slow bundle must not blank the rest of the preview.
            await withTaskGroup(of: (String, Image).self) { group in
                var next = 0
                var icons: [String: Image] = [:]
                var lastPaint = ContinuousClock.now
                while !Task.isCancelled {
                    while next < jobs.count && next - icons.count < 2 {
                        let (app, size) = jobs[next]
                        next += 1
                        group.addTask { (app.path, await Self.previewIcon(app, size: size)) }
                    }
                    guard let (path, image) = await group.next(), !Task.isCancelled else { break }
                    icons[path] = image
                    if icons.count >= jobs.count - 1 || lastPaint.duration(to: .now) >= .milliseconds(50) {
                        images = icons
                        lastPaint = .now
                    }
                }
                if !Task.isCancelled && jobs.isEmpty { images = [:] }
            }
        }
    }
}
