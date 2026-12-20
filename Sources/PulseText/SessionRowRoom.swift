#if canImport(AppKit)
import AppKit
import PulseCore

/// What a Claude Code session's row in My jobs keeps before its buttons go under it: its icon, name, the least of its tag,
/// its state at its usual longest and its facts, measured in the language with the fonts the row draws. One number for
/// every language failed both ways: 420 pt cut the memory and age in 15 languages at the 820 pt window, and no larger one
/// kept English on one line and Hmong whole (2026-12-20). A typical time, so a minute that passes never moves the row.
@MainActor public enum SessionRowRoom {
    private static var known: [Language: Double] = [:]

    public static func minimum(_ language: Language = .current) -> Double {
        if let room = known[language] { return room }
        let chip = NSFont.systemFont(ofSize: 10, weight: .semibold)
        let rounded = chip.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 10) } ?? chip
        func width(_ text: String, _ font: NSFont) -> Double {
            Double((text as NSString).size(withAttributes: [.font: font]).width.rounded(.up))
        }
        let idle = width(Strings.format(.sessionIdle, ["time": Format.shortDuration(8_640)], language: language), rounded) + 16
        let facts = width(Strings.format(.workCPU, ["percent": Format.percent(101)], language: language) + " · " + Format.bytes(143 << 20)
            + " · " + Format.shortDuration(45_720), .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
        // The icon's 28 pt, the tag's padding and "…", five 10 pt gaps and the spacer's own 8.
        let room = 28 + width("Claude Code", .systemFont(ofSize: 13, weight: .semibold)) + 24 + idle + facts + 50 + 8  // not words: a product's name
        known[language] = room
        return room
    }
}
#endif
