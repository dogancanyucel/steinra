import Foundation
import Testing
@testable import PulseText

/// T229: GDI drew each isolate of a right-to-left line as an empty box, on every Windows page (seen 2026-12-23 in Arabic's My jobs).
@Suite struct OlderMarksTests {
    static func shown(_ text: String, _ code: String = "ar") -> String { OlderMarks.forGDI(text, language: Language(rawValue: code)!) }

    @Test func noIsolateIsLeftForGDI() {
        let arabic = Language(rawValue: "ar")!
        for line in [factLine(["CPU 593%", "5.4 غ.ب", "11 د"], language: arabic), Format.list(["cairn", "ملاحظات"], language: arabic)] {
            let old = OlderMarks.forGDI(line, language: arabic)
            #expect(!old.unicodeScalars.contains { (0x2066...0x2069).contains($0.value) }, "\(old.unicodeScalars.map { String($0.value, radix: 16) })")
            let marks: Set<Unicode.Scalar> = ["\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}"], isolates: Set<Unicode.Scalar> = ["\u{2068}", "\u{2069}", "\u{200E}", "\u{200F}"]
            #expect(old.unicodeScalars.filter { !marks.contains($0) }.map(\.value) == line.unicodeScalars.filter { !isolates.contains($0) }.map(\.value), "a word was lost")
        }
    }

    /// Each fact by its own first letter, and the page's direction between two.
    @Test func eachFactKeepsItsDirection() {
        #expect(Self.shown("\u{2068}CPU 5%\u{2069} · \u{2068}5.4 غ.ب\u{2069}") == "\u{200F}\u{202A}CPU 5%\u{202C}\u{200F} · \u{200F}\u{202B}5.4 غ.ب\u{202C}\u{200F}")
        #expect(Self.shown("\u{2068}42\u{2069}") == "\u{200F}\u{202A}42\u{202C}\u{200F}")
        #expect(Self.shown("\u{2066}א\u{2069}\u{2067}a\u{2069}", "he") == "\u{200F}\u{202A}א\u{202C}\u{200F}\u{200F}\u{202B}a\u{202C}\u{200F}")
        #expect(Self.shown("\u{2068}a\u{2069}", "en") == "\u{200E}\u{202A}a\u{202C}\u{200E}")
        #expect(Self.shown("a\u{2069}b") == "ab")
    }

    @Test func otherTextIsItself() {
        for text in ["", "CPU 5% · 5.4 GB", "\u{200F}مهامي"] { #expect(Self.shown(text) == text) }
    }
}
