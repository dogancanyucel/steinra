import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T186: where CLDR's own words for a language are a placeholder or broken, `CLDRFixes` stands in. The sweep writes every
/// span, count and list the app writes, in every language, and flags English words and a joint word glued to a number;
/// it runs on both platforms, since the data is CLDR's (measured 2026-12-19 on Windows; CLDR's ug.xml holds "{0} and {1}").
@Suite struct CLDRFixTests {
    /// English words a language's own unit or list words never are. A language whose own word is spelled the same
    /// (Afrikaans and Romanian "minute", French "minutes") is listed with it.
    static let english = try! NSRegularExpression(pattern: #"\b(and|months?|hours?|days?|minutes?|seconds?)\b"#, options: [.caseInsensitive])
    static let ownWords: [String: Set<String>] = ["af": ["minute"], "ro": ["minute"], "fr": ["minutes"], "ht": ["minutes"]]

    /// A joint word of two or more letters run into the next number, as Yoruba's "àti6" was. Arabic "و" and Hebrew "ו"
    /// are one-letter prefixes written onto the next word by their grammar.
    static let glued = try! NSRegularExpression(pattern: #"(^|\s)\p{L}{2,}\d"#)

    static func written(_ language: Language) -> [String] {
        let spans: [Double] = [1, 40, 300, 3_600, 3_960, 7_170, 7_200]
        return spans.flatMap { [Format.duration($0, language: language), Format.shortDuration($0, language: language)] }
            + [0, 40, 66, 120, 125].map { Format.minutes($0, language: language) }
            + [7, 14, 30, 35, 90, 120].flatMap { [Format.days($0, language: language), Format.days($0, short: true, language: language)] }
            + [OldFiles.Depth.quick, .deep].map { Format.months(OldFiles.months($0), language: language) }
            + [Format.list(["Xa", "Yb"], language: language), Format.list(["Xa", "Yb", "Zc"], language: language)]
    }

    @Test func noLanguageReadsEnglishOrGluesANumber() {
        var faults: [String] = []
        for language in Language.allCases where language != .en && language != .enGB {
            for text in Self.written(language) {
                let range = NSRange(text.startIndex..., in: text)
                let words = Self.english.matches(in: text, range: range).map { (text as NSString).substring(with: $0.range).lowercased() }
                let foreign = words.filter { !(Self.ownWords[language.rawValue] ?? []).contains($0) }
                if !foreign.isEmpty { faults.append("\(language.rawValue): \(text) (\(foreign.joined(separator: ", ")))") }
                if Self.glued.firstMatch(in: text, range: range) != nil { faults.append("\(language.rawValue): \(text) (glued)") }
            }
        }
        #expect(faults.isEmpty, "\(faults.count) texts: \(faults.prefix(12).joined(separator: " | "))")
    }

    @Test func brokenLanguagesReadTheirOwnWords() {
        #expect(Format.duration(3_960, language: .ug) == "1 سائەت 6 مىنۇت")
        #expect(Format.shortDuration(3_960, language: .ug) == "1 سائەت 6 مىنۇت", "Uyghur's narrow units are Latin placeholders")
        #expect(Format.list(["Xa", "Yb"], language: .ug) == "\u{2068}Xa\u{2069} ۋە \u{2068}Yb\u{2069}")
        #expect(Format.list(["Xa", "Yb", "Zc"], language: .ug) == "\u{2068}Xa\u{2069}، \u{2068}Yb\u{2069} ۋە \u{2068}Zc\u{2069}")
        #expect(Format.duration(3_960, language: .la) == "1 h, 6 min" && Format.days(7, language: .la) == "7 d")
        #expect(Format.list(["Xa", "Yb", "Zc"], language: .la) == "Xa, Yb et Zc")
        #expect(Format.months(3, language: .la) == "3 menses" && Format.months(12, language: .la) == "12 menses")
        #expect(Format.duration(3_960, language: .yo) == "1 wkt àti 6 ìṣ" && Format.list(["Xa", "Yb"], language: .yo) == "Xa àti Yb")
        #expect(Format.days(7, short: true, language: .yo) == "7 ọj", "Yoruba's narrow day put the number after the word")
    }

    /// A span joined by Steinra counts the same hours and minutes Foundation's own two-unit span does: the rounding at
    /// half a minute, which goes to the even minute (3,630 s is one hour, 4,230 s is 1 h 10 min), and at the top of the
    /// hour (7,170 s is two hours).
    @Test func joinedSpansCountAsFoundationDoes() {
        func numbers(_ text: String) -> [Int] {
            text.split { !$0.isNumber }.compactMap { Int($0) }
        }
        let seconds = Array(stride(from: 3_600, through: 10_800, by: 7)) + [3_629, 3_630, 3_631, 3_690, 4_230, 7_169, 7_170, 7_199]
        let off = seconds.filter { numbers(Format.duration(Double($0), language: .ug)) != numbers(Format.duration(Double($0), language: .en)) }
        #expect(off.isEmpty, "\(off.prefix(8))")
        #expect(numbers(Format.minutes(125, language: .ug)) == [2, 5] && numbers(Format.minutes(120, language: .ug)) == [2])
    }
}
