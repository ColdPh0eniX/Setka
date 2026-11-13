import AppKit
import CoreText

/// Регистрация бандлированных OFL-шрифтов (Manrope, Spectral) на процесс.
enum FontLoader {
    static func registerBundledFonts() {
        for url in Resources.fontURLs() {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                let description = (error?.takeRetainedValue()).map(String.init(describing:)) ?? "?"
                NSLog("Сетка: не удалось зарегистрировать шрифт %@: %@",
                      url.lastPathComponent, description)
            }
        }
    }
}
