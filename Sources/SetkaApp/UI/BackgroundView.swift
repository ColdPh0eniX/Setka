import SwiftUI
import SetkaCore

/// Фон Floating Glass: живой переливающийся градиент либо изображение пользователя.
struct BackgroundView: View {
    @ObservedObject private var state = AppState.shared
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        switch state.settings.background {
        case .gradient:
            AnimatedGraphiteWaves(frozen: state.settings.reduceMotion
                                  || systemReduceMotion
                                  || state.settingsPreview != nil
                                  || !state.overlayIsVisible)
        case .image(let path):
            ImageBackground(path: path, revision: state.backgroundImageRevision)
        }
    }
}

/// Медленные графитовые волны с едва тёплым отсветом шампани по центру.
private struct AnimatedGraphiteWaves: View {
    let frozen: Bool

    var body: some View {
        if frozen {
            mesh(at: 0)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                mesh(at: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func mesh(at t: TimeInterval) -> some View {
        // Очень медленное дыхание: полный цикл — около минуты.
        let s = Float(sin(t * 0.11))
        let c = Float(cos(t * 0.083))

        return MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5 + 0.10 * s],
                [0.5 + 0.09 * c, 0.5 - 0.07 * s],
                [1, 0.5 - 0.10 * c],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: [
                graphite(0x15181B), graphite(0x1B1D1F), graphite(0x15181B),
                graphite(0x1B1D1F), warmGlow, graphite(0x24272A),
                graphite(0x15181B), graphite(0x1B1D1F), graphite(0x15181B),
            ]
        )
        .ignoresSafeArea()
    }

    private func graphite(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }

    /// Графит с примесью шампани — тёплое пятно в центре, ~10% по правилу 60-30-10.
    private var warmGlow: Color {
        Color(red: 0x2E / 255, green: 0x2A / 255, blue: 0x22 / 255)
    }
}

/// Пользовательское изображение: aspect fill + лёгкое затемнение для читаемости.
private struct ImageBackground: View {
    let path: String
    let revision: Int
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { geo in
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .overlay(Color.black.opacity(0.35))
            } else {
                Theme.background
            }
        }
        .onAppear { image = NSImage(contentsOfFile: path) }
        .onChange(of: path) { image = NSImage(contentsOfFile: path) }
        .onChange(of: revision) { image = NSImage(contentsOfFile: path) }
        .ignoresSafeArea()
    }
}
