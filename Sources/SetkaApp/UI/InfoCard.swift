import AppKit
import SwiftUI
import SetkaCore

struct SetkaBadge: View {
    private static let installed = Bundle.main.url(forResource: "Setka", withExtension: "icns")
        .flatMap(NSImage.init(contentsOf:))

    var icon: NSImage?
    var body: some View {
        Group {
            if let image = icon ?? Self.installed {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "square.grid.3x3.fill").resizable().scaledToFit()
            }
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }
}

/// A pair of threads from the workshop's masthead.
private struct WorkshopThreads: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for (color, direction) in [(Theme.orchestra.champagne, CGFloat(1)), (Theme.orchestra.accent, -1)] {
                var curve = Path()
                curve.move(to: CGPoint(x: 0, y: h / 2))
                curve.addCurve(to: CGPoint(x: w, y: h / 2),
                               control1: CGPoint(x: w * 0.41, y: h / 2 - h * direction),
                               control2: CGPoint(x: w * 0.54, y: h / 2 + h * direction))
                context.stroke(curve, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.16), color, color.opacity(0.22)]),
                    startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 1)
            }
        }
        .frame(height: 17)
        .accessibilityHidden(true)
    }
}

struct InfoCard: View {
    @Environment(\.setkaPalette) private var theme
    @AccessibilityFocusState private var titleFocused: Bool
    var icon: NSImage?
    var version: String? = nil
    var showTour: () -> Void
    var close: () -> Void

    var body: some View {
        let lana = Text(L10n.text("Лана", "Lana")).foregroundStyle(Theme.orchestra.champagne)
        let orchestra = Text(L10n.text("Оркестра", "Orchestra")).foregroundStyle(Theme.orchestra.accent)
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                SetkaBadge(icon: icon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(SetkaIntroduction.name).font(.ui(24, .semibold)).foregroundStyle(theme.text)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)
                    Text("\(L10n.text("Версия", "Version")) \(version ?? BetaUpdates.installedVersion)")
                        .font(.ui(12)).foregroundStyle(theme.textDim)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 26)
                        .background(theme.raised, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.textDim)
                .accessibilityLabel(L10n.text("Закрыть сведения о Сетке", "Close About Setka"))
                .help(L10n.text("Закрыть (Esc)", "Close (Esc)"))
                .frame(height: 52, alignment: .top)
            }
            Text(SetkaIntroduction.purpose)
                .font(.ui(14, .medium)).foregroundStyle(theme.text)
            WorkshopThreads()
            VStack(alignment: .leading, spacing: 3) {
                Text(SetkaIntroduction.credit)
                    .font(.ui(13, .medium)).foregroundStyle(theme.textDim)
                Text("\(lana) \(orchestra)")
                    .font(.ui(27, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityLabel(SetkaIntroduction.brand)
            }
            .accessibilityElement(children: .combine)
            Text(SetkaIntroduction.principle)
                .font(.ui(13)).lineSpacing(3)
                .foregroundStyle(theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: showTour) {
                Label(L10n.text("Показать, как пользоваться", "Take the tour"), systemImage: "questionmark.circle")
                    .font(.ui(13, .semibold))
                    .foregroundStyle(theme.accentLight)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(theme.accent.opacity(0.09), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            HStack {
                Text(SetkaIntroduction.copyright).foregroundStyle(theme.textDim)
                Spacer(minLength: 4)
                if let url = URL(string: "https://\(SetkaIntroduction.site)/") {
                    Link(destination: url) {
                        HStack(spacing: 4) {
                            Text(verbatim: SetkaIntroduction.site)
                            Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                        }.foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.text("Открыть сайт Мастерской в браузере", "Open the Workshop website in your browser"))
                }
            }.font(.ui(12, .medium))
        }
        .padding(20)
        .frame(maxWidth: 350)
        .background(theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(theme.border))
        .contentShape(Rectangle())
        .shadow(color: theme.shadow(0.3), radius: 24, y: 8)
        .onAppear { titleFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("О Сетке", "About Setka"))
    }
}
