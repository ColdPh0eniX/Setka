import SwiftUI
import SetkaCore

struct Theme: Equatable, Sendable {
    // Geometry and hover behavior belong to the base theme, independently of the colors.
    let isOrchestra: Bool
    private(set) var background, surface, raised, line, text, textDim, accent, accentLight, champagne, glow: Color
    private var shadowScale = 1.0
    private var useBlackInk = false
    var onAccent: Color { useBlackInk ? .black : background }
    var panel: Color { surface }
    var border: Color { line }

    static let graphite = Theme(isOrchestra: false,
        background: rgb(0x15181B), surface: rgb(0x1B1D1F), raised: rgb(0x24272A), line: rgb(0x2F3337),
        text: rgb(0xF2F1EE), textDim: rgb(0xA8A6A0), accent: rgb(0xD8C292),
        accentLight: rgb(0xE3D2A8), champagne: rgb(0xD8C292), glow: rgb(0x2E2A22))
    static let orchestra = Theme(isOrchestra: true,
        background: rgb(0x0E0E11), surface: rgb(0x1B1A21), raised: rgb(0x29272F), line: rgb(0x403B49),
        text: rgb(0xF9F7F3), textDim: rgb(0xCEC9D3), accent: rgb(0xCFA9FA),
        accentLight: rgb(0xE7D4FF), champagne: rgb(0xE2C48F), glow: rgb(0x292237))

    static func palette(for appearance: AppSettings.Appearance) -> Theme {
        switch appearance {
        case .graphite: .graphite
        case .orchestra: .orchestra
        }
    }

    static func palette(for settings: AppSettings) -> Theme {
        var result = palette(for: settings.appearance)
        guard let style = settings.customTheme,
              let background = swatch(style.background), let panel = swatch(style.surface),
              let accent = swatch(style.accent), let text = swatch(style.text) else { return result }

        // A shadow-only change should leave every secondary color untouched.
        let preset = ThemeStyle.preset(settings.appearance)
        result.shadowScale = Double(style.shadow) / 50
        result.useBlackInk = style.accent != preset.accent || style.background != preset.background
        if style.accent != preset.accent {
            result.accent = accent
            result.accentLight = accent.mix(with: .white, by: 0.4)
        }
        let darksChanged = style.background != preset.background || style.surface != preset.surface
        if darksChanged || style.text != preset.text {
            // Use the full validated foreground for small labels. Generated
            // backgrounds must not lighten a borderline text/background pair.
            result.text = text
            result.textDim = text
            result.line = panel.mix(with: text, by: 0.2)
            result.background = background
            result.surface = panel
            result.raised = panel.mix(with: .black, by: 0.15)
            result.glow = panel.mix(with: background, by: 0.45)
        }
        return result
    }

    func shadow(_ opacity: Double) -> Color {
        .black.opacity(min(1, max(0, opacity * shadowScale)))
    }

    static func swatch(_ hex: String) -> Color? {
        guard hex.utf8.count == 7, hex.first == "#",
              hex.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt32(hex.dropFirst(), radix: 16) else {
            return nil
        }
        return rgb(value)
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }
}

extension EnvironmentValues {
    @Entry var setkaPalette = Theme.graphite
}

// Типографика Lana Orchestra: Manrope — интерфейс, Spectral — дисплейные надписи.
extension Font {
    /// Интерфейсный шрифт (Manrope с фолбэком на системный).
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Manrope", size: size).weight(weight)
    }

    /// Дисплейный шрифт (Spectral) — заголовки, имена страниц и групп.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Spectral", size: size).weight(weight)
    }
}
