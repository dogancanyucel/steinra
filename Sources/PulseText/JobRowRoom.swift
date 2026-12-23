#if canImport(AppKit)
import AppKit
import PulseCore

/// What a row and a card's head in My jobs keep for their words before their buttons go under them, measured in the language with the fonts they are
/// drawn in: no one number held English on one line and Hmong whole (2026-12-20). Typical words, so a minute that passes never moves a row.
@MainActor public enum JobRowRoom {
    private static var rows: [Language: Double] = [:], heads: [Language: Double] = [:]

    private static func width(_ text: String, _ font: NSFont) -> Double { Double((text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)) }
    private static let small = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    /// The icon's 22 pt and the gap after it.
    static let icon = 32.0

    /// "CPU 108% · 10.2 GB · 2h 5m so far" and its end at its usual longest, 8 between them and 10 before the buttons.
    public static func row(_ language: Language = .current) -> Double {
        if let room = rows[language] { return room }
        let time = Format.shortDuration(7_500, language: language)
        let facts = factLine([Strings.format(.workCPU, ["percent": Format.percent(108, language: language)], language: language), Format.bytes(10_950 << 20, language: language),
                              Strings.format(.jobsElapsed, ["time": time], language: language)], language: language)
        let ends = [Strings.format(.jobLeftAbout, ["time": time], language: language), Strings.text(.jobEndUnknown, language: language)]
        let room = icon + width(facts, small) + 8 + (ends.map { width($0, small) }.max() ?? 0) + 10
        rows[language] = room
        return room
    }

    /// The least of a chat's name, and "idle since 21:20 · CPU 343% · 8.0 GB".
    public static var head: Double { head(.current) }
    static func head(_ language: Language) -> Double {
        if let room = heads[language] { return room }
        let since = Strings.format(.sessionIdleSince, ["time": Format.clock(Date(timeIntervalSince1970: 1_797_970_800), language: language)], language: language)
        let facts = factLine([since, Strings.format(.workCPU, ["percent": Format.percent(343, language: language)], language: language), Format.bytes(8_400 << 20, language: language)], language: language)
        let room = icon + 110 + 10 + width(facts, small) + 10
        heads[language] = room
        return room
    }
}
#endif
