import Foundation
import PulseCore

/// Settings → Language's choices (T20 on the Mac, T51 on Windows): following the system first, then every language
/// spoken in full in the list's order, each written in its own name so whoever reads it finds it.
public enum LanguageMenu {
    /// nil is "Same as the Mac" / "Same as Windows".
    public static var choices: [Language?] { [nil] + Language.offered }

    /// What a choice reads as on `host`: its own name, or following the system with the language that gives now.
    public static func title(_ choice: Language?, host: HostSystem = .current) -> String {
        if let choice { return choice.ownName }
        // `Language.mac` is the first of the system's own languages Steinra speaks, on either system.
        return tf(host == .windows ? .languageWindows : .languageMac, ["language": Language.mac.ownName])
    }

    /// The stored line for a choice: its code, or an empty line for following the system - Windows keeps one file per
    /// value and writes, never removes, so "no pick" has to be a value of its own.
    public static func stored(_ choice: Language?) -> String { choice?.rawValue ?? "" }

    /// A stored line back as a choice: an empty, missing or unspoken code (a language taken out since) follows the system.
    public static func choice(stored: String?) -> Language? {
        stored.flatMap(Language.init(rawValue:)).flatMap { Language.offered.contains($0) ? $0 : nil }
    }

    /// How many columns of choices fit in `width` points, each at least `minimum` wide with `gap` between: at least one.
    public static func columns(width: Double, minimum: Double, gap: Double) -> Int {
        wholeNumber(((width + gap) / (minimum + gap)).rounded(.down)).map { max(1, $0) } ?? 1
    }
}
