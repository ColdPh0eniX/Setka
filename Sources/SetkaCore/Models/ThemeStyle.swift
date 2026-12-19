import Foundation

/// Shared by the editor and IPC. Only literal, opaque sRGB colours are accepted.
public struct ThemeStyle: Codable, Equatable, Sendable {
    public var background, surface, accent, text: String
    public var shadow: Int

    public init(background: String, surface: String, accent: String, text: String, shadow: Int = 50) {
        self.background = background
        self.surface = surface
        self.accent = accent
        self.text = text
        self.shadow = shadow
    }

    public static func preset(_ appearance: Settings.Appearance) -> ThemeStyle {
        switch appearance {
        case .graphite:
            ThemeStyle(background: "#15181B", surface: "#1B1D1F", accent: "#D8C292", text: "#F2F1EE")
        case .orchestra:
            ThemeStyle(background: "#0E0E11", surface: "#1B1A21", accent: "#CFA9FA", text: "#F9F7F3")
        }
    }

    public var normalized: ThemeStyle {
        ThemeStyle(background: background.uppercased(), surface: surface.uppercased(),
                   accent: accent.uppercased(), text: text.uppercased(), shadow: shadow)
    }

    public var validationError: String? {
        guard (0...100).contains(shadow) else { return "Выбери интенсивность теней от 0 до 100." }
        guard let bg = Self.luminance(background), let panel = Self.luminance(surface),
              let fg = Self.luminance(text), let tint = Self.luminance(accent) else {
            return "Для цвета нужны # и шесть цифр или букв A–F, например #CFA9FA."
        }
        let brightest = max(bg, panel)
        guard brightest <= 0.12 else { return "Затемни фон и панели для тёмной темы." }
        guard (fg + 0.05) / (brightest + 0.05) >= 4.5 else {
            return "Текст плохо виден. Сделай его светлее или затемни фон и панели."
        }
        guard tint >= 0.18, (tint + 0.05) / (brightest + 0.05) >= 4.5 else {
            return "Акцент плохо виден. Выбери более светлый оттенок или затемни фон и панели."
        }
        return nil
    }

    private static func luminance(_ hex: String) -> Double? {
        guard hex.utf8.count == 7, hex.first == "#",
              hex.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        func linear(_ byte: UInt32) -> Double {
            let channel = Double(byte & 255) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(value >> 16) + 0.7152 * linear(value >> 8) + 0.0722 * linear(value)
    }
}
