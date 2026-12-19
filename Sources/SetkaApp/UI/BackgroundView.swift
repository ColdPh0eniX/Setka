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
                                  || state.showingWelcome || state.showingInfo
                                  || state.settingsPreview != nil
                                  || !state.overlayIsVisible)
        case .image(let path):
            ImageBackground(path: path, revision: state.backgroundImageRevision)
        }
    }
}

/// Медленные графитовые волны с едва тёплым отсветом шампани по центру.
private struct AnimatedGraphiteWaves: View {
    @Environment(\.setkaPalette) private var theme
    let frozen: Bool

    @State private var instant = Date.timeIntervalSinceReferenceDate

    var body: some View {
        // A minute-long wave only needs a few samples per second. No display-link
        // subscription or wakeups while the overlay is hidden or motion is reduced.
        mesh(at: frozen ? 0 : instant)
            .task(id: frozen) {
                guard !frozen else { return }
                while !Task.isCancelled {
                    instant = Date.timeIntervalSinceReferenceDate
                    do { try await Task.sleep(for: .milliseconds(250), tolerance: .milliseconds(30)) }
                    catch { return }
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
                theme.background, theme.surface, theme.background,
                theme.surface, theme.glow, theme.raised,
                theme.background, theme.surface, theme.background,
            ]
        )
        .ignoresSafeArea()
    }

}

/// Пользовательское изображение: aspect fill + лёгкое затемнение для читаемости.
private struct ImageBackground: View {
    @Environment(\.setkaPalette) private var theme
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
                theme.background
            }
        }
        .onAppear { image = NSImage(contentsOfFile: path) }
        .onChange(of: path) { image = NSImage(contentsOfFile: path) }
        .onChange(of: revision) { image = NSImage(contentsOfFile: path) }
        .ignoresSafeArea()
    }
}
