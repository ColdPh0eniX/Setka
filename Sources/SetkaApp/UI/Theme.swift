import SwiftUI
import SetkaCore

struct Theme: Equatable, Sendable {
    let background, surface, raised, line, text, textDim, accent, accentDeep, accentLight, champagne, glow: Color
    var panel: Color { surface }
    var border: Color { line }

    static let graphite = Theme(
        background: rgb(0x15181B), surface: rgb(0x1B1D1F), raised: rgb(0x24272A), line: rgb(0x2F3337),
        text: rgb(0xF2F1EE), textDim: rgb(0xA8A6A0), accent: rgb(0xD8C292), accentDeep: rgb(0xB89A5A),
        accentLight: rgb(0xE3D2A8), champagne: rgb(0xD8C292), glow: rgb(0x2E2A22))
    static let orchestra = Theme(
        background: rgb(0x0E0E11), surface: rgb(0x1B1A21), raised: rgb(0x29272F), line: rgb(0x403B49),
        text: rgb(0xF9F7F3), textDim: rgb(0xCEC9D3), accent: rgb(0xCFA9FA), accentDeep: rgb(0xAC87D6),
        accentLight: rgb(0xE7D4FF), champagne: rgb(0xE2C48F), glow: rgb(0x292237))

    static func palette(for appearance: AppSettings.Appearance) -> Theme {
        switch appearance {
        case .graphite: .graphite
        case .orchestra: .orchestra
        }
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
