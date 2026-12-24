import Testing
@testable import PulseCore

/// Where Windows' memory is critical (T286): at 7 % available where it does not squeeze what lies unused, at 4 % where it does. The measured runs: WinProbesTests.
@Suite struct WinMemoryRuleTests {
    @Test func theLineHangsOnWhetherWindowsSqueezes() {
        let laptop: UInt64 = 16_904_912_896
        #expect(WinMemoryRule.floor(compression: .on, total: laptop) == 0.04)
        #expect(WinMemoryRule.floor(compression: .off, total: laptop) == 0.07)
        #expect(WinMemoryRule.floor(compression: nil, total: laptop) == 0.07, "nobody could say: the careful one")
        #expect(WinMemoryRule.floor(compression: .on, total: 64 << 30) == 0.04)
        #expect(WinMemoryRule.percent(0.04) == 4 && WinMemoryRule.percent(0.07) == 7)
    }

    /// Memory that thrashed left up to 470 MB available on the laptop: 4 % of a small PC would lie inside that.
    @Test func aSmallPCKeepsAnAmount() {
        #expect(WinMemoryRule.floor(compression: .on, total: 8 << 30) == 0.07, "573 MB, never more than without compression")
        #expect(WinMemoryRule.floor(compression: .on, total: 10 << 30) == 0.0625)
        #expect(WinMemoryRule.floor(compression: .on, total: 0) == 0.07)
    }

    /// Seen on the laptop on 2026-12-24 at 23:12, 9 GB of programs' memory in use: a look under the line now and then, and nothing that suffered.
    @Test func aSpellIsCountedWithoutABreak() {
        var s = WinMemoryRule.Spell()
        #expect(s.take(false, at: 100) == nil)
        #expect([102.0, 104, 106].map { s.take(true, at: $0) } == [0, 2, 4])
        #expect(s.take(false, at: 108) == nil && s.take(true, at: 110) == 0, "one look over the line ends it")
        #expect(s.take(true, at: 120) == 10 && s.take(true, at: 130) == 20)
        #expect(s.take(true, at: 190) == 80, "Steinra was held up by the very memory it reads")
        #expect(s.take(true, at: 250.1) == 0, "the PC slept")
    }

    @Test func itAsksAnewOnlyWhileTheAnswerCounts() {
        #expect(WinMemoryRule.looksAgain(after: nil, free: 12 << 30, total: 16 << 30), "the first reading")
        #expect(!WinMemoryRule.looksAgain(after: 86_400, free: 12 << 30, total: 16 << 30), "both lines are far")
        #expect(!WinMemoryRule.looksAgain(after: 59, free: 1 << 30, total: 16 << 30))
        #expect(WinMemoryRule.looksAgain(after: 60, free: 1 << 30, total: 16 << 30))
    }
}
