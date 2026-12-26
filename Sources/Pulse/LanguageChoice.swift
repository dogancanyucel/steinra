import Foundation
import SwiftUI
import PulseCore
import PulseText

/// The owner's language pick (Settings → Language; T20). nil follows the Mac's own list. Stored under `language` in the
/// app's defaults; `Language.choice` carries it to every sentence, and `language` is what the windows observe so they
/// are drawn again in the new words.
@MainActor @Observable final class LanguageChoice {
    static let shared = LanguageChoice()
    static let storageKey = "language"

    /// The language every sentence is written in now.
    private(set) var language: Language
    private(set) var picked: Language?

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.storageKey).flatMap(Language.init(rawValue:))
        let own = UserDefaults.standard.persistentDomain(forName: ThisApp.bundleID)?["AppleLanguages"] as? [String]
        Language.choice = Language.startingPick(kept: stored, list: own)
        picked = Language.choice   // an unspoken stored code (a language taken out) reads as "the Mac's"
        language = Language.current
        // Changed in System Settings since: kept here as it is now, or a later start would find the old one.
        if picked?.rawValue != UserDefaults.standard.string(forKey: Self.storageKey) { Self.keep(picked) }
        Self.tellDirection(language)
    }

    /// The side macOS's own questions and menus begin at. AppKit does not take it from the language: with the app's list naming Arabic an alert and a menu ran from the left
    /// (measured on macOS 26, 2026-12-26). It reads this key once, as the app starts, and only from the app's own domain: neither a registered nor a volatile value turned them.
    static let directionKey = "AppleTextDirection"
    private static func tellDirection(_ language: Language) {
        let isSet = UserDefaults.standard.persistentDomain(forName: ThisApp.bundleID)?[directionKey] != nil
        if language.writesRightToLeft { UserDefaults.standard.set(true, forKey: directionKey) } else if isSet { UserDefaults.standard.removeObject(forKey: directionKey) }
    }

    private static func keep(_ pick: Language?) {
        if let pick { UserDefaults.standard.set(pick.rawValue, forKey: storageKey) } else { UserDefaults.standard.removeObject(forKey: storageKey) }
    }

    func pick(_ choice: Language?) {
        Language.choice = choice
        picked = Language.choice
        language = Language.current
        Self.keep(picked)
        Self.tellAppKit(picked)
        Self.tellDirection(language)
    }

    /// The menus macOS draws itself (Edit, Window, Quit, the services) follow the process's `AppleLanguages`, read once
    /// at launch: the app's own domain carries the pick from the next launch, and nothing when it follows the Mac, so
    /// the Mac's list is read again. `Language.systemLanguages` reads the global domain, never this one.
    static func tellAppKit(_ picked: Language?) {
        if let picked { UserDefaults.standard.set([picked.rawValue], forKey: "AppleLanguages") }
        else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
    }
}

/// Draws a window in the app's language: its words (rebuilt when the language changes — `t()` reads a global the
/// views cannot observe, so the tree is rebuilt by identity), numbers and dates (`locale`) and direction (right to left
/// for Arabic, Hebrew, Persian… from the root, by the app's language, not the Mac's — shared-brain §8).
/// The rebuild resets a page's own state (a disk scan's result on screen) — a language change is rare and deliberate.
struct Spoken: ViewModifier {
    private let choice = LanguageChoice.shared
    func body(content: Content) -> some View {
        let language = choice.language
        content
            .environment(\.locale, language.interfaceLocale)
            .environment(\.layoutDirection, language.writesRightToLeft ? .rightToLeft : .leftToRight)
            .id(language)
    }
}

extension View {
    func spoken() -> some View { modifier(Spoken()) }
}

/// Settings → Language: "Same as the Mac" and every language Steinra speaks in full (owner, 2026-11-14: the list holds
/// only languages whose every sentence is translated). Each row is its own name, so whoever reads it finds it.
struct LanguagePicker: View {
    private let choice = LanguageChoice.shared
    var body: some View {
        let mac = Language.mac
        VStack(alignment: .leading, spacing: 6) {
            Picker(t(.languageTitle), selection: Binding(get: { choice.picked }, set: { choice.pick($0) })) {
                Text(tf(.languageMac, ["language": mac.ownName])).tag(Language?.none)
                ForEach(Language.offered) { Text($0.ownName).tag(Optional($0)) }
            }
            Text(tf(.languageMenusNote, ["app": ThisApp.name]))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
