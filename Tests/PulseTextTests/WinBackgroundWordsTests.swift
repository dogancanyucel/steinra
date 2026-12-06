import Testing
@testable import PulseText

/// T103: Disable selected with one ticked row reads as that row's own Disable; the counted sentences only for two or more.
@Suite(.serialized) struct WinBackgroundWordsTests {
    init() { English.use() }

    @Test func oneTickedRowIsNamedNotCounted() {
        #expect(WinBackgroundWords.disableTitle(["Steam Client Service"]) == "Disable Steam Client Service?")
        #expect(WinBackgroundWords.disabledLine(["Steam Client Service"]) == "Steam Client Service disabled. Undo: Enable.")
    }

    @Test func twoOrMoreAreCounted() {
        #expect(WinBackgroundWords.disableTitle(["A", "B"]) == "Disable 2 background items?")
        #expect(WinBackgroundWords.disabledLine(["A", "B", "C"]) == "3 items disabled. Undo: Enable.")
        #expect(WinBackgroundWords.disabledLine([]) == nil)
    }
}
