import Foundation
import Testing
@testable import PulseCore

/// The conductor (T30, owner 2026-11-16): full speed until memory pressure is red; then, one step per 30 s of red, the
/// least needed job is slowed, then paused, then the next one; calm undoes the steps one by one. Answers: "every render
/// and command", "the order + the newest started", "slow down first, pause if it lasts".
@Suite struct ConductorTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func key(_ pid: Int32, startedAgo minutes: Double) -> JobKey {
        JobKey(pid: pid, started: t0.addingTimeInterval(-minutes * 60))
    }
    // Three loose jobs: the oldest (a 2-hour render) is the most needed, the newest the least.
    let oldRender = key(10, startedAgo: 120), command = key(20, startedAgo: 30), newest = key(30, startedAgo: 1)
    var loose: [Conductor.Job] { [oldRender, command, newest].map { Conductor.Job(key: $0, place: nil) } }
    let step = Conductor.stepEvery

    @Test func leastNeededIsOutsideTheOrderNewestFirstThenTheOrderFromItsBottom() {
        let first = Self.key(40, startedAgo: 5), second = Self.key(50, startedAgo: 200)
        let jobs = loose + [Conductor.Job(key: first, place: 0), Conductor.Job(key: second, place: 1)]
        // The order's #1 is the most needed and is left out.
        #expect(Conductor.leastNeededFirst(jobs) == [newest, command, oldRender, second])
        #expect(Conductor.leastNeededFirst(loose) == [newest, command])
        #expect(Conductor.leastNeededFirst([Conductor.Job(key: oldRender, place: nil)]).isEmpty)
    }

    @Test func fullSpeedUntilRed() {
        var c = Conductor()
        #expect(c.step(jobs: loose, pressure: .normal, now: Self.t0) == nil)
        #expect(c.step(jobs: loose, pressure: .warning, now: Self.t0 + 1) == nil)
        #expect(c.step(jobs: loose, pressure: .unknown, now: Self.t0 + 2) == nil)
        #expect(c.step(jobs: loose, pressure: nil, now: Self.t0 + 3) == nil)
        #expect(!c.isActing)
    }

    @Test func redSlowsThenPausesOneStepEveryThirtySecondsAndNeverTheMostNeeded() {
        var c = Conductor()
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0) == .slow(newest))
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + step - 1) == nil)
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + step) == .pause(newest))
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + 2 * step) == .slow(command))
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + 3 * step) == .pause(command))
        // Only the most needed job is left at full speed: the conductor stops there.
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + 4 * step) == nil)
        #expect(c.levels == [newest: .paused, command: .paused])
    }

    @Test func calmUndoesTheLastStepFirstOneEveryThirtySeconds() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0)              // slow newest
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0 + step)       // pause newest
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0 + 2 * step)   // slow command
        let calm = Self.t0 + 2 * step + 5
        #expect(c.step(jobs: loose, pressure: .normal, now: calm) == nil)
        #expect(c.step(jobs: loose, pressure: .normal, now: calm + step - 1) == nil)
        #expect(c.step(jobs: loose, pressure: .normal, now: calm + step) == .unslow(command))
        #expect(c.step(jobs: loose, pressure: .normal, now: calm + step + 1) == nil)
        #expect(c.step(jobs: loose, pressure: .normal, now: calm + 2 * step) == .resume(newest))
        #expect(c.step(jobs: loose, pressure: .normal, now: calm + 3 * step) == .unslow(newest))
        #expect(!c.isActing && c.step(jobs: loose, pressure: .normal, now: calm + 4 * step) == nil)
    }

    /// T101: in gamer mode red still eases jobs off, but calm undoes nothing — a paused job does not come back mid-game;
    /// once it is off, the calm clock starts and the steps are undone as before.
    @Test func gamerModeEasesUnderRedButUndoesNothingUntilItIsOff() {
        var c = Conductor()
        #expect(c.step(jobs: loose, pressure: .critical, hold: true, now: Self.t0) == .slow(newest))
        #expect(c.step(jobs: loose, pressure: .critical, hold: true, now: Self.t0 + step) == .pause(newest))
        for i in 1...6 {
            #expect(c.step(jobs: loose, pressure: .normal, hold: true, now: Self.t0 + Double(i) * step + 1) == nil)
        }
        #expect(c.levels == [newest: .paused])
        let off = Self.t0 + 7 * step
        #expect(c.step(jobs: loose, pressure: .normal, now: off) == nil, "the calm clock starts when it is turned off")
        #expect(c.step(jobs: loose, pressure: .normal, now: off + step) == .resume(newest))
    }

    /// Yellow between red and calm is neither: nothing is undone, and the calm clock starts again at normal.
    @Test func yellowHoldsAndRestartsTheCalmClock() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0)
        _ = c.step(jobs: loose, pressure: .normal, now: Self.t0 + 40)
        #expect(c.step(jobs: loose, pressure: .warning, now: Self.t0 + 60) == nil)
        #expect(c.step(jobs: loose, pressure: .normal, now: Self.t0 + 75) == nil)
        #expect(c.step(jobs: loose, pressure: .normal, now: Self.t0 + 75 + step) == .unslow(newest))
    }

    @Test func theOwnersChoiceWinsAndAnEndedJobIsForgotten() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0)
        #expect(c.spare(newest) == .slowed)
        // Spared, the newest is skipped: the next least needed is eased off instead.
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + step) == .slow(command))
        let withoutCommand = loose.filter { $0.key != command }
        _ = c.step(jobs: withoutCommand, pressure: .critical, now: Self.t0 + step + 1)
        #expect(c.levels.isEmpty && c.steps.isEmpty)
    }

    @Test func resetHandsBackEverythingItDid() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0)
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0 + step)
        #expect(c.reset() == [newest: .paused])
        #expect(!c.isActing && c.step(jobs: loose, pressure: .critical, now: Self.t0 + step + 1) == .slow(newest))
    }

    /// A job the conductor paused whose row went away while it still runs is handed back to be woken (Fable review,
    /// 2026-11-17): before, its level was dropped silently and it stayed frozen until "Resume all".
    @Test func aPausedJobThatLeavesTheListIsLetGoToBeWoken() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0)
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + step) == .pause(newest))
        _ = c.step(jobs: loose.filter { $0.key != newest }, pressure: .critical, now: Self.t0 + step + 1)
        #expect(c.letGo == [newest])
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0 + step + 2)
        #expect(c.letGo.isEmpty, "handed back once")
    }

    @Test func aSlowedJobThatLeavesTheListIsNotLetGoAsPaused() {
        var c = Conductor()
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0) == .slow(newest))
        _ = c.step(jobs: loose.filter { $0.key != newest }, pressure: .critical, now: Self.t0 + 1)
        #expect(c.letGo.isEmpty, "a slowed job is unslowed by its own rule, not released")
    }

    // MARK: T94 — heat (owner 2026-12-05: "sicaklik ekle", after 102 °C under full load)

    /// A hot chip acts like red memory: the least needed job is slowed, then paused, one step per 30 s, with memory calm.
    @Test func aHotChipSlowsThenPausesWithMemoryCalm() {
        var c = Conductor()
        #expect(c.step(jobs: loose, pressure: .normal, heat: Heat.hotAt - 0.1, now: Self.t0) == nil, "just under the hot line is not hot")
        #expect(c.step(jobs: loose, pressure: .normal, heat: Heat.hotAt, now: Self.t0 + 1) == .slow(newest))
        #expect(c.step(jobs: loose, pressure: .normal, heat: 102, now: Self.t0 + 1 + step) == .pause(newest))
        #expect(c.step(jobs: loose, pressure: .unknown, heat: 102, now: Self.t0 + 1 + 2 * step) == .slow(command),
                "hot is known even while pressure is not")
    }

    /// Between the two heat lines nothing is undone, and the calm wait starts again; under the cool line it undoes step by step.
    @Test func calmNeedsTheChipUnderTheCoolLineAndNormalPressure() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .normal, heat: Heat.hotAt, now: Self.t0)      // slow newest
        let warm = Self.t0 + step
        #expect(c.step(jobs: loose, pressure: .normal, heat: Heat.coolBelow + 2, now: warm) == nil)
        #expect(c.step(jobs: loose, pressure: .normal, heat: Heat.coolBelow + 2, now: warm + 2 * step) == nil,
                "between the lines holds")
        #expect(c.step(jobs: loose, pressure: .normal, heat: Heat.coolBelow, now: warm + 3 * step) == nil, "the cool line itself is not under it")
        let cool = warm + 4 * step
        #expect(c.step(jobs: loose, pressure: .normal, heat: 85, now: cool) == nil)
        #expect(c.step(jobs: loose, pressure: .warning, heat: 85, now: cool + step) == nil, "cool but yellow holds")
        #expect(c.step(jobs: loose, pressure: .normal, heat: 85, now: cool + step + 1) == nil, "the calm wait started again")
        #expect(c.step(jobs: loose, pressure: .normal, heat: 85, now: cool + 2 * step + 1) == .unslow(newest))
        #expect(!c.isActing)
    }

    /// Unread heat after a hot reading holds the steps; after a cool one calm goes on; on a Mac whose dies were never
    /// read memory alone decides, as before T94.
    @Test func unreadHeatHoldsOnlyAfterAReadingThatWasNotCool() {
        var hot = Conductor()
        _ = hot.step(jobs: loose, pressure: .normal, heat: Heat.hotAt, now: Self.t0)
        #expect(hot.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + step) == nil)
        #expect(hot.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + 3 * step) == nil)
        #expect(hot.levels == [newest: .slowed], "unread is not cool and not hot")

        var cooled = Conductor()
        _ = cooled.step(jobs: loose, pressure: .normal, heat: Heat.hotAt, now: Self.t0)
        _ = cooled.step(jobs: loose, pressure: .normal, heat: 80, now: Self.t0 + step)
        #expect(cooled.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + 2 * step) == .unslow(newest))

        var unread = Conductor()
        _ = unread.step(jobs: loose, pressure: .critical, heat: nil, now: Self.t0)
        _ = unread.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + step)
        #expect(unread.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + 2 * step) == .unslow(newest))
    }

    /// A hot reading from an earlier spell whose job then ended leaves nothing to undo; it must not hold the next red
    /// spell's calm while the dies go unread.
    @Test func anOldHotReadingIsForgottenOnceNothingIsLeftToUndo() {
        var c = Conductor()
        #expect(c.step(jobs: loose, pressure: .normal, heat: Heat.hotAt, now: Self.t0) == .slow(newest))
        let ended = loose.filter { $0.key != newest }
        _ = c.step(jobs: ended, pressure: .normal, heat: nil, now: Self.t0 + 1)       // its job ended while hot
        #expect(!c.isActing)
        let red = Self.t0 + 2 * step
        #expect(c.step(jobs: ended, pressure: .critical, heat: nil, now: red) == .slow(command))
        _ = c.step(jobs: ended, pressure: .normal, heat: nil, now: red + step)
        #expect(c.step(jobs: ended, pressure: .normal, heat: nil, now: red + 2 * step) == .unslow(command))
    }
}
