import SwiftUI

/// Палитра Lana Orchestra (источник истины — Палитра_Lana-Orchestra_v1.md).
enum Theme {
    /// Фон · графит стальной #15181B
    static let background = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1B / 255)
    /// Поверхность · графит #1B1D1F
    static let surface = Color(red: 0x1B / 255, green: 0x1D / 255, blue: 0x1F / 255)
    /// Приподнятая поверхность #24272A
    static let raised = Color(red: 0x24 / 255, green: 0x27 / 255, blue: 0x2A / 255)
    /// Линия / граница #2F3337
    static let line = Color(red: 0x2F / 255, green: 0x33 / 255, blue: 0x37 / 255)
    /// Текст основной · off-white #F2F1EE
    static let text = Color(red: 0xF2 / 255, green: 0xF1 / 255, blue: 0xEE / 255)
    /// Текст второстепенный #A8A6A0
    static let textDim = Color(red: 0xA8 / 255, green: 0xA6 / 255, blue: 0xA0 / 255)
    /// Акцент · шампань #D8C292 — только линии и тонкие акценты, не заливка.
    static let accent = Color(red: 0xD8 / 255, green: 0xC2 / 255, blue: 0x92 / 255)
    /// Акцент глубже #B89A5A — ховер/нажатие.
    static let accentDeep = Color(red: 0xB8 / 255, green: 0x9A / 255, blue: 0x5A / 255)
    /// Светлая ступень акцента #E3D2A8
    static let accentLight = Color(red: 0xE3 / 255, green: 0xD2 / 255, blue: 0xA8 / 255)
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
