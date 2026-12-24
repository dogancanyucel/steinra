import Foundation
import Testing
@testable import PulseWinProbes

/// T265: Khmer and Lao wrap between words on Windows.
@Suite struct LineBreaksTests {
    static func sentences(_ code: String) throws -> [String: String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Strings/\(code).json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
    }

    /// Every sentence stays the sentence it was but for the marks, no mark stands beside anything but two letters of the script, and no phrase of eight syllables is left whole.
    @Test(arguments: ["km", "lo"]) func eachSentenceGetsItsMarksAndNothingElse(_ code: String) throws {
        let mark = Character("\u{200B}")
        var marked = 0
        for (key, text) in try Self.sentences(code) {
            let now = LineBreaks.marked(text, language: code)
            #expect(now.replacingOccurrences(of: "\u{200B}", with: "") == text, "\(key)")
            #expect(LineBreaks.marked(now, language: code) == now, "marked twice: \(key)")
            let units = Array(now.utf16)
            for n in units.indices where units[n] == LineBreaks.mark { #expect(n > 0 && n + 1 < units.count && LineBreaks.isLetter(units[n - 1]) && LineBreaks.isLetter(units[n + 1]), "\(key)") }
            if now.contains(mark) { marked += 1 }
            let longest = now.split { !$0.unicodeScalars.allSatisfy { LineBreaks.isLetter(UInt16(truncatingIfNeeded: $0.value)) } || $0 == mark }.map(\.count).max() ?? 0
            #expect(longest <= 24, "\(key): \(longest) letters with no place to break")
        }
        #expect(marked > 700, "\(marked) sentences marked")
    }

    @Test func otherLanguagesAreLeftAlone() {
        for (text, code) in [("Free up memory", "en"), ("ปิดโปรแกรมที่ไม่ใช้", "th"), ("Free up memory", "km"), ("", "lo")] { #expect(LineBreaks.marked(text, language: code) == text) }
    }
}
