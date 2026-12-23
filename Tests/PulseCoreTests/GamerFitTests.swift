import Foundation
import Testing
@testable import PulseCore

/// W4b: the preview's game frame, 256 pt inside, drawn by `--fit-check` for the first time: its words were cut in 85 of
/// 106 languages (Malayalam's Pause all heavy jobs had 15 pt of room for 334; its job lines left the name -90 pt).
@Suite struct GamerFitTests {
    static let width = 256.0

    /// English as measured: Pause all heavy jobs 103 pt, Save choice 84, Tick all 63, Quit ticked: 0 at 12 pt 86.
    static func english(quit: Double = 86) -> GamerFit.Foot {
        GamerFit.foot(width: width, pauseWords: 103, pauseWrapped: 15, save: 84, tickAll: 63, quit: { _ in quit },
                      quitWrapped: 15)
    }

    @Test func englishKeepsTheFootItWasDrawnIn() {
        let foot = Self.english()
        #expect(!foot.saveBelow && !foot.buttonsStacked && foot.quitSize == 12)
        #expect(foot.height == 26 + 6 + 28, "the foot's height before W4b")
    }

    @Test func aLongPauseSentenceWrapsOverTheWidthWithSaveChoiceUnderIt() {
        let foot = GamerFit.foot(width: Self.width, pauseWords: 334, pauseWrapped: 30, save: 84, tickAll: 63,
                                 quit: { _ in 86 }, quitWrapped: 15)
        #expect(foot.saveBelow)
        #expect(foot.tickHeight == 38 && foot.tickRow == 38 + 4 + 24)
        #expect(!foot.buttonsStacked, "only the line that does not fit changes")
    }

    @Test func aSentenceThatFitsBesideSaveChoiceStaysOnOneLine() {
        // 20 (tick) + 144 + 8 + 84 = 256: exactly its room.
        let foot = GamerFit.foot(width: Self.width, pauseWords: 144, pauseWrapped: 30, save: 84, tickAll: 63,
                                 quit: { _ in 86 }, quitWrapped: 15)
        #expect(!foot.saveBelow && foot.tickHeight == 26)
    }

    @Test func quitTickedGetsSmallerBeforeItLeavesTickAll() {
        // Beside Tick all: 256 - 63 - 6 = 187 for the words and 16 of padding.
        let foot = GamerFit.foot(width: Self.width, pauseWords: 103, pauseWrapped: 15, save: 84, tickAll: 63,
                                 quit: { $0 == 12 ? 180 : 165 }, quitWrapped: 15)
        #expect(foot.quitSize == 11 && !foot.buttonsStacked)
    }

    @Test func quitTickedTooWideBesideTickAllGoesUnderIt() {
        let foot = GamerFit.foot(width: Self.width, pauseWords: 103, pauseWrapped: 15, save: 84, tickAll: 63,
                                 quit: { _ in 200 }, quitWrapped: 15)
        #expect(foot.buttonsStacked && foot.quitSize == 12)
        #expect(foot.buttonsRow == 28 + 6 + 28)
    }

    @Test func quitTickedTooWideForTheWholeWidthWraps() {
        // Malayalam's 348 pt at 12.
        let foot = GamerFit.foot(width: Self.width, pauseWords: 103, pauseWrapped: 15, save: 84, tickAll: 63,
                                 quit: { Double($0) * 29 }, quitWrapped: 30)
        #expect(foot.buttonsStacked && foot.quitSize == nil)
        #expect(foot.quitHeight == 40 && foot.height == 26 + 6 + 28 + 6 + 40)
    }

    @Test func jobButtonsKeepTheirWordsWhileTheNameHasItsRoom() {
        // 50 + 6 + 52 + 12 + 80 = 200 of 234 (the line beside the scroll column).
        #expect(GamerFit.jobWords(pause: 50, stop: 52, row: 234))
        #expect(GamerFit.jobWords(pause: 72, stop: 64, row: 234), "exactly the name's least room")
    }

    @Test func longButtonWordsBecomeIcons() {
        #expect(!GamerFit.jobWords(pause: 73, stop: 64, row: 234))
        #expect(!GamerFit.jobWords(pause: 160, stop: 150, row: 234), "Malayalam: the name was left -90 pt")
    }
}
