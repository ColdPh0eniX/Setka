import Foundation
import Observation
import Synchronization

/// Only an explicit override is saved. The system preference belongs to this Mac.
public enum InterfaceLanguage: String, Codable, CaseIterable, Sendable {
    case system, ru, en

    public var resolved: Self {
        self == .system ? Self.preferred(in: Locale.preferredLanguages) : self
    }

    static func preferred(in languages: [String]) -> Self {
        for tag in languages {
            let code = tag.prefix { $0 != "-" && $0 != "_" }.lowercased()
            if code == "ru" { return .ru }
            if code == "en" { return .en }
        }
        return .en
    }
}

/// SwiftUI observes each view that reads a translation. Keep view identity,
/// selection, focus and unsaved controls intact when switching languages.
/// Non-UI readers (including the scanner) can resolve messages on other threads.
public enum L10n {
    private final class Selection: Observable, Sendable {
        private let registrar = ObservationRegistrar()
        private let value = Mutex<InterfaceLanguage>(.ru)

        var language: InterfaceLanguage {
            registrar.access(self, keyPath: \.language)
            return value.withLock { $0 }
        }

        func set(_ language: InterfaceLanguage) {
            guard value.withLock({ $0 != language }) else { return }
            registrar.withMutation(of: self, keyPath: \.language) {
                value.withLock { $0 = language }
            }
        }
    }

    private static let selection = Selection()
    // Tests and static rendering can override the language without racing the app.
    @TaskLocal static var override: InterfaceLanguage?

    public static func activate(_ choice: InterfaceLanguage) {
        selection.set(choice.resolved)
    }

    public static var isEnglish: Bool { (override ?? selection.language) == .en }

    public static func text(_ ru: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
        isEnglish ? en() : ru()
    }
}
