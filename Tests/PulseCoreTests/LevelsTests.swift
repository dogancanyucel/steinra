import Testing
@testable import PulseCore

/// One colour rule for Overview's cards and the menu bar preview (T39 section 1).
@Suite struct LevelsTests {
    let gb: UInt64 = 1_000_000_000

    /// This Mac on 2026-11-20: 200 GB free of 995 GB (20 %). Overview's card was amber; the preview's disk row, with its
    /// own 15 % line typed in, stayed plain. Both read this rule now.
    @Test func diskAt20PercentFreeNeedsAttention() {
        #expect(Levels.disk(free: 200 * gb, total: 995 * gb) == .attention)
        #expect(Levels.disk(free: 140 * gb, total: 1000 * gb) == .danger)
        #expect(Levels.disk(free: 260 * gb, total: 1000 * gb) == .normal)
        #expect(Levels.disk(free: 1, total: 0) == nil, "no total is not read")
    }

    /// An unread free percentage was read as 100 % free — the calm colour for a value nobody had.
    @Test func unreadIsNilNeverFine() {
        #expect(Levels.memory(freePercent: nil) == nil)
        #expect(Levels.load(nil) == nil && Levels.soc(nil) == nil && Levels.battery(percent: nil) == nil)
        #expect(Levels.swap(bytes: nil) == nil)
    }

    @Test func theLinesEachViewUsedBefore() {
        #expect(Levels.memory(freePercent: 51) == .normal && Levels.memory(freePercent: 50) == .attention)
        #expect(Levels.memory(freePercent: 25) == .danger)
        #expect(Levels.load(59.9) == .normal && Levels.load(60) == .attention && Levels.load(85) == .danger)
        #expect(Levels.soc(74) == .normal && Levels.soc(75) == .attention && Levels.soc(90) == .danger)
        #expect(Levels.battery(percent: 31) == .normal && Levels.battery(percent: 30) == .attention)
        #expect(Levels.battery(percent: 15) == .danger)
        #expect(Levels.swap(bytes: 4 << 30) == .normal && Levels.swap(bytes: (4 << 30) + 1) == .attention)
    }
}
