import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T200: Windows draws a tracked caption one letter at a time (GDI has no tracking), which broke Hindi's, Bengali's,
/// Tamil's and Thai's shaping; such a caption is drawn whole, by the rule the Mac's `captionTracking` keeps.
@Suite(.serialized) struct CaptionWholeTests {
    init() { English.use() }

    static let captions: [StringKey] = [.sectionJobs, .panelInTopBarWindows]

    @Test func aJoinedScriptsCaptionIsDrawnWhole() {
        for language: Language in [.hi, .bn, .ta, .th, .ja, .ko, .ar] {
            for key in Self.captions {
                let caps = capitals(Strings.text(key, language: language), language: language)
                #expect(captionDrawnWhole(caps, language: language), "\(language.rawValue) \(caps)")
            }
        }
    }

    @Test func aCaptionInCapitalsKeepsItsSpacing() {
        for language: Language in [.en, .tr, .ru, .el, .de] {
            for key in Self.captions {
                let caps = capitals(Strings.text(key, language: language), language: language)
                #expect(!captionDrawnWhole(caps, language: language), "\(language.rawValue) \(caps)")
            }
        }
        // Latin words in a joined-script language keep their spacing: Hindi's "RAM 50%" chip.
        #expect(!captionDrawnWhole("RAM 50%", language: .hi))
    }

    /// Hindi's "ऊपरी बार में" caption showed no bindu (U+0902) on Windows, while the same text drawn by the same GDI
    /// call outside Steinra had it (2026-12-20); a caption in a script without capitals keeps every scalar.
    @Test func capitalsKeepEveryMarkOfAScriptWithoutCapitals() {
        for language: Language in [.hi, .bn, .ta, .th] {
            for key in Self.captions {
                let words = Strings.text(key, language: language)
                #expect(Array(capitals(words, language: language).unicodeScalars) == Array(words.unicodeScalars), "\(language.rawValue) \(words)")
            }
        }
    }

    @Test func onAMirroredPageEveryCaptionIsDrawnWhole() {
        #expect(captionDrawnWhole("RAM 50%", language: .ar) && captionDrawnWhole("CPU", language: .he))
    }

    @Test func aRightToLeftLineOfFactsStartsFromTheRightWithEachFactWhole() {
        #expect(factLine(["CPU 1%", nil, "371 MB", ""], language: .en) == "CPU 1% · 371 MB")
        #expect(factLine(["CPU 1%", "371 م.ب", "18د"], language: .ar)
            == "\u{200F}\u{2068}CPU 1%\u{2069} · \u{2068}371 م.ب\u{2069} · \u{2068}18د\u{2069}")
        #expect(factLine(["18د", nil], language: .ar) == "18د")
    }
}
