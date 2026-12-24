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
    // Three loose jobs: the oldest (a 2-hour render) is the most needed, the newest the least. Their CPU ranks them the
    // same way under heat alone (T147), so the T94 heat tests read as before.
    let oldRender = key(10, startedAgo: 120), command = key(20, startedAgo: 30), newest = key(30, startedAgo: 1)
    var loose: [Conductor.Job] {
        [(oldRender, 100.0), (command, 200), (newest, 300)].map { Conductor.Job(key: $0.0, place: nil, cpu: $0.1) }
    }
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

    /// T240: a build that asked y or n was let go as a talk; a job again ten minutes later, red memory left it alone for good and eased off others instead.
    @Test func aJobGivenBackIsEasedOffAgainLater() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0)
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + step) == .pause(newest))
        #expect(c.giveBack(newest) == .paused && c.giveBack(newest) == nil && c.levels.isEmpty && c.steps.isEmpty)
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + 2 * step) == .slow(newest))
        _ = c.spare(newest)
        #expect(c.giveBack(newest) == nil && c.step(jobs: loose, pressure: .critical, now: Self.t0 + 3 * step) == .slow(command), "his own word on it stays")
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

    // MARK: T148 — the most needed job is never left eased off (B2)

    /// The oldest job ended while the next one was paused: the one left is now the most needed, and nothing ran while
    /// memory stayed red.
    @Test func aPausedJobThatBecomesTheMostNeededRunsAgainAtOnce() {
        var c = Conductor()
        for i in 0..<4 { _ = c.step(jobs: loose, pressure: .critical, now: Self.t0 + Double(i) * step) }
        #expect(c.levels == [newest: .paused, command: .paused], "set up")
        let left = loose.filter { $0.key != oldRender }
        #expect(c.step(jobs: left, pressure: .critical, now: Self.t0 + 3 * step + 5) == .free(command), "at once, red or not")
        #expect(c.levels == [newest: .paused] && !c.steps.contains { $0.key == command })
        #expect(c.step(jobs: left, pressure: .critical, now: Self.t0 + 5 * step) == nil, "and it stays")
        var yellow = Conductor()
        for i in 0..<4 { _ = yellow.step(jobs: loose, pressure: .critical, now: Self.t0 + Double(i) * step) }
        #expect(yellow.step(jobs: left, pressure: .warning, now: Self.t0 + 3 * step + 5) == .free(command),
                "yellow holds the others, not the only one that should run")
    }

    /// The owner moves a job the conductor paused to #1: his choice of most needed runs, under red and under heat.
    @Test func theOrdersFirstIsFreedUnderRedAndUnderHeat() {
        for heat in [nil, 99.0] {
            var c = Conductor()
            let before = [Conductor.Job(key: oldRender, place: 0, cpu: 90), Conductor.Job(key: newest, place: 1, cpu: 300)]
            let pressure: PressureLevel = heat == nil ? .critical : .normal
            _ = c.step(jobs: before, pressure: pressure, heat: heat, now: Self.t0)
            #expect(c.step(jobs: before, pressure: pressure, heat: heat, now: Self.t0 + step) == .pause(newest), "set up")
            let moved = [Conductor.Job(key: newest, place: 0, cpu: 0), Conductor.Job(key: oldRender, place: 1, cpu: 90)]
            #expect(c.step(jobs: moved, pressure: pressure, heat: heat, now: Self.t0 + step + 5) == .free(newest))
        }
    }

    /// Under heat alone the oldest job may be the one that makes it (T147): it is not freed while the chip is warm, or
    /// it would heat it again; and in gamer mode nothing paused comes back.
    @Test func aWarmChipAndGamerModeFreeNothingByAge() {
        let blender = [Conductor.Job(key: oldRender, place: nil, cpu: 300), Conductor.Job(key: newest, place: nil, cpu: 10)]
        var c = Conductor()
        _ = c.step(jobs: blender, pressure: .normal, heat: 99, now: Self.t0)
        #expect(c.step(jobs: blender, pressure: .normal, heat: 99, now: Self.t0 + step) == .pause(oldRender), "set up")
        #expect(c.step(jobs: blender, pressure: .normal, heat: Heat.coolBelow + 1, now: Self.t0 + step + 5) == nil)
        #expect(c.step(jobs: blender, pressure: .critical, heat: 99, now: Self.t0 + step + 10) == nil)
        var gamer = Conductor()
        for i in 0..<4 { _ = gamer.step(jobs: loose, pressure: .critical, hold: true, now: Self.t0 + Double(i) * step) }
        #expect(gamer.step(jobs: loose.filter { $0.key != oldRender }, pressure: .critical, hold: true,
                           now: Self.t0 + 3 * step + 5) == nil)
    }

    /// The review of T148: the only job, eased off for heat, was freed whole at the first cool reading and heated again.
    @Test func aJobEasedOffForHeatComesBackStepByStep() {
        let only = [Conductor.Job(key: oldRender, place: nil, cpu: 400)]
        var c = Conductor()
        _ = c.step(jobs: only, pressure: .normal, heat: 99, now: Self.t0)
        #expect(c.step(jobs: only, pressure: .normal, heat: 99, now: Self.t0 + step) == .pause(oldRender), "set up")
        let cool = Self.t0 + step + 5
        #expect(c.step(jobs: only, pressure: .normal, heat: 80, now: cool) == nil)
        #expect(c.step(jobs: only, pressure: .normal, heat: 80, now: cool + step) == .resume(oldRender))
        #expect(c.step(jobs: only, pressure: .normal, heat: 80, now: cool + 2 * step) == .unslow(oldRender))
    }

    /// S5: a paused job whose row goes away in gamer mode is handed back when gamer mode ends, not mid-game.
    @Test func aPausedJobThatLeavesTheListInGamerModeIsLetGoAfterIt() {
        var c = Conductor()
        for i in 0..<2 { _ = c.step(jobs: loose, pressure: .critical, hold: true, now: Self.t0 + Double(i) * step) }
        let without = loose.filter { $0.key != newest }
        _ = c.step(jobs: without, pressure: .normal, hold: true, now: Self.t0 + step + 5)
        #expect(c.letGo.isEmpty && c.levels == [newest: .paused])
        _ = c.step(jobs: without, pressure: .normal, now: Self.t0 + step + 10)
        #expect(c.letGo == [newest] && !c.isActing)
    }

    /// O9: a job whose start could not be read can be neither signalled nor ranked by age: it read as started in 1970,
    /// so it was "the most needed" and the real one was eased off.
    @Test func aJobWithNoReadableStartIsNeitherRankedNorActedOn() {
        let unread = Conductor.Job(key: JobKey(pid: 77, started: nil), place: nil, cpu: 500)
        var c = Conductor()
        #expect(c.step(jobs: [unread, Conductor.Job(key: oldRender, place: nil, cpu: 400)], pressure: .critical, now: Self.t0) == nil)
        #expect(c.step(jobs: [unread, Conductor.Job(key: oldRender, place: nil, cpu: 400)], pressure: .normal, heat: 99,
                       now: Self.t0) == .slow(oldRender))
    }

    /// O9: a step that reached no process is not a step: the job is left alone and the next one is eased off at once.
    @Test func aStepThatReachedNothingIsTakenBack() {
        var c = Conductor()
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0) == .slow(newest))
        c.unreached(newest)
        #expect(!c.isActing && c.steps.isEmpty)
        #expect(c.step(jobs: loose, pressure: .critical, now: Self.t0 + 5) == .slow(command), "not 30 s later")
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

    /// T148 S4: the dies go silent for good after a hot reading: five minutes on, memory alone decides again.
    @Test func heatUnreadForFiveMinutesHoldsNothingAnyMore() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .normal, heat: Heat.hotAt, now: Self.t0)
        #expect(c.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + Conductor.heatLasts - 1) == nil)
        _ = c.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + Conductor.heatLasts)
        #expect(c.step(jobs: loose, pressure: .normal, heat: nil, now: Self.t0 + Conductor.heatLasts + step) == .unslow(newest))
    }

    /// T148 B4: the clock set back an hour: the next step comes 30 s later, not an hour.
    @Test func aClockSetBackDoesNotFreezeTheSteps() {
        var c = Conductor()
        _ = c.step(jobs: loose, pressure: .critical, now: Self.t0)
        let back = Self.t0 - 3600
        #expect(c.step(jobs: loose, pressure: .critical, now: back) == nil)
        #expect(c.step(jobs: loose, pressure: .critical, now: back + step) == .pause(newest))
        _ = c.step(jobs: loose, pressure: .normal, now: back + step + 1)
        _ = c.step(jobs: loose, pressure: .normal, now: back - 3600)
        #expect(c.step(jobs: loose, pressure: .normal, now: back - 3600 + step) == .resume(newest))
    }

    // MARK: T147 — heat eases off the job making it (owner 2026-12-18, after Cairn's idle build was paused 8 min at 98 °C)

    @Test func aHotChipEasesOffTheJobUsingTheMostCPUAndNeverAnIdleOne() {
        // Measured: a Blender at 300 % (the oldest), Cairn's swift-package at 0 %, a newer script at 60 %.
        let blender = Self.key(10, startedAgo: 20), build = Self.key(20, startedAgo: 8), script = Self.key(30, startedAgo: 1)
        let jobs = [Conductor.Job(key: blender, place: nil, cpu: 300), Conductor.Job(key: build, place: nil, cpu: 0),
                    Conductor.Job(key: script, place: nil, cpu: 60)]
        var c = Conductor()
        #expect(c.step(jobs: jobs, pressure: .normal, heat: 99, now: Self.t0) == .slow(blender), "the heat's maker, oldest or not")
        #expect(c.step(jobs: jobs, pressure: .normal, heat: 99, now: Self.t0 + step) == .pause(blender))
        #expect(c.step(jobs: jobs, pressure: .normal, heat: 99, now: Self.t0 + 2 * step) == .slow(script))
        #expect(c.step(jobs: jobs, pressure: .normal, heat: 99, now: Self.t0 + 3 * step) == .pause(script))
        #expect(c.step(jobs: jobs, pressure: .normal, heat: 99, now: Self.t0 + 4 * step) == nil,
                "the idle build cools nothing: it is never paused for heat")
    }

    @Test func underHeatTheOrdersFirstStaysAndRedMemoryKeepsTheLeastNeededRule() {
        let render = Self.key(10, startedAgo: 20), other = Self.key(20, startedAgo: 5)
        let jobs = [Conductor.Job(key: render, place: 0, cpu: 400), Conductor.Job(key: other, place: 1, cpu: 80)]
        var hot = Conductor()
        #expect(hot.step(jobs: jobs, pressure: .normal, heat: 99, now: Self.t0) == .slow(other), "the order's #1 is the owner's choice")
        #expect(Conductor.hottestFirst(jobs) == [other])
        var both = Conductor()
        #expect(both.step(jobs: loose, pressure: .critical, heat: 99, now: Self.t0) == .slow(newest), "red memory: least needed first")
        let idleNewest = [Conductor.Job(key: oldRender, place: nil, cpu: 400), Conductor.Job(key: newest, place: nil, cpu: 0)]
        var red = Conductor()
        #expect(red.step(jobs: idleNewest, pressure: .critical, heat: 99, now: Self.t0) == .slow(newest),
                "memory is what red frees: an idle job's growth still counts")
    }

    // MARK: T285 — red memory asks only the jobs that hold some (the laptop, 2026-12-24: a suite of 6.3 GB paused beside an older game copy of 85 MB)

    static let mb: UInt64 = 1 << 20
    let game = key(10, startedAgo: 17), suite = key(20, startedAgo: 4), third = key(30, startedAgo: 1)
    func holding(_ jobs: [(JobKey, UInt64?)]) -> [Conductor.Job] { jobs.map { Conductor.Job(key: $0.0, place: nil, cpu: 20, bytes: $0.1) } }

    @Test func aJobThatHoldsNextToNothingIsNotLeftRunningInPlaceOfTheOneAtWork() {
        let jobs = holding([(game, 85 * Self.mb), (suite, 6_300 * Self.mb)])
        var c = Conductor()
        for look in 0...4 { #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0 + Double(look) * step) == nil, "look \(look)") }
        #expect(!c.isActing)
        // Each at the line itself holds enough: the newer is eased off, as ever.
        var line = Conductor()
        #expect(line.step(jobs: holding([(game, Conductor.memoryFloor), (suite, Conductor.memoryFloor)]), pressure: .critical, now: Self.t0) == .slow(suite))
        // Unread is not small.
        var unread = Conductor()
        #expect(unread.step(jobs: holding([(game, nil), (suite, 6_300 * Self.mb)]), pressure: .critical, now: Self.t0) == .slow(suite))
    }

    /// T288: one hand-over for the Mac and for Windows. The Mac's named no job's memory, and each counted there whatever it held.
    @Test func aLookHandsOverWhatEachJobHoldsAndWhatEasingItOffTakesAway() {
        func row(_ pid: Int32, cpu: Double?, bytes: UInt64, simulators: Double = 0) -> WorkItem {
            var w = WorkItem(kind: .command, name: "x", detail: "", cpuPercent: cpu, bytes: bytes, started: Self.t0, pid: pid)
            w.simulatorPercent = simulators
            return w
        }
        let rows = [row(1, cpu: 50, bytes: 85 * Self.mb), row(2, cpu: 310, bytes: 900 * Self.mb, simulators: 300), row(3, cpu: nil, bytes: 0)]
        let keys = (1...5).map { JobKey(pid: $0, started: Self.t0) }
        let uses: [Int32: ActiveWork.Use] = [1: .init(cpuPercent: 999, bytes: 1), 4: .init(cpuPercent: 70, bytes: 6_300 * Self.mb)]
        func look(weighs: Bool) -> [Conductor.Job] {
            Conductor.jobs(keys, work: rows, uses: uses, weighs: weighs, place: { $0 == keys[1] ? 0 : nil }, isFirst: { $0 == keys[2] }, isSlowed: { $0 == keys[3] })
        }
        let jobs = look(weighs: true)
        #expect(jobs[0].bytes == 85 * Self.mb && jobs[1].bytes == 900 * Self.mb, "its own row's")
        #expect(jobs[2].bytes == nil, "0 is unread, never small")
        #expect(jobs[3].bytes == 6_300 * Self.mb, "a gate job no row tells")
        #expect(jobs.map(\.cpu) == [50, 10, nil, 70, nil], "a simulator's part no Pause takes away")
        #expect(jobs.map(\.key) == keys && jobs.map(\.place) == [nil, 0, nil, nil, nil] && jobs.map(\.isFirst) == [false, false, true, false, false] && jobs.map(\.isSlowed) == [false, false, false, true, false])
        #expect(look(weighs: false).allSatisfy { $0.bytes == nil }, "a check's own shells: each counts")
    }

    @Test func aSmallJobIsLeftAloneAndTheOldestThatHoldsMemoryIsNeverTouched() {
        let jobs = holding([(game, 2_000 * Self.mb), (suite, 6_300 * Self.mb), (third, 40 * Self.mb)])
        var c = Conductor()
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0) == .slow(suite), "the newest is small: pausing it frees nothing")
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0 + step) == .pause(suite))
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0 + 2 * step) == nil)
        #expect(c.levels == [suite: .paused])
    }

    @Test func oneEasedOffCountsThoughWindowsHasEmptiedItsMemory() {
        var c = Conductor()
        let both = holding([(game, 2_000 * Self.mb), (suite, 6_300 * Self.mb), (third, 40 * Self.mb)])
        _ = c.step(jobs: both, pressure: .critical, now: Self.t0)
        #expect(c.step(jobs: both, pressure: .critical, now: Self.t0 + step) == .pause(suite), "set up")
        let emptied = holding([(game, 2_000 * Self.mb), (suite, 10 * Self.mb), (third, 40 * Self.mb)])
        #expect(c.step(jobs: emptied, pressure: .critical, now: Self.t0 + 2 * step) == nil && c.levels[suite] == .paused, "the older one is at work")
        #expect(c.step(jobs: Array(emptied.dropFirst()), pressure: .critical, now: Self.t0 + 2 * step + 2) == .free(suite), "the older one ended: it runs, red or not")
    }

    @Test func oneEasedOffThatIsLeftAloneRunsWhateverItHoldsByThen() {
        let big = holding([(game, 2_000 * Self.mb), (suite, 6_300 * Self.mb)]), small = holding([(suite, 10 * Self.mb)])
        var slowed = Conductor()
        #expect(slowed.step(jobs: big, pressure: .critical, now: Self.t0) == .slow(suite), "set up")
        #expect(slowed.step(jobs: small, pressure: .critical, now: Self.t0 + 2) == .free(suite), "slowed for memory")
        var hot = Conductor()
        let burning = [Conductor.Job(key: suite, place: nil, cpu: 300, bytes: 6_300 * Self.mb)]
        for look in 0...1 { _ = hot.step(jobs: burning, pressure: .normal, heat: 99, now: Self.t0 + Double(look) * step) }
        #expect(hot.levels == [suite: .paused], "set up")
        #expect(hot.step(jobs: small, pressure: .critical, heat: 80, now: Self.t0 + step + 2) == .free(suite), "paused for heat, then memory went red")
    }

    @Test func theOwnersOwnWordAndAHotChipAskNothingOfItsMemory() {
        var order = Conductor()
        let first = [Conductor.Job(key: game, place: 0, bytes: 85 * Self.mb), Conductor.Job(key: suite, place: nil, bytes: 6_300 * Self.mb)]
        #expect(order.step(jobs: first, pressure: .critical, now: Self.t0) == .slow(suite), "the order's #1 is his choice")
        var project = Conductor()
        let his = [Conductor.Job(key: game, place: nil, bytes: 85 * Self.mb, isFirst: true), Conductor.Job(key: suite, place: nil, bytes: 6_300 * Self.mb, isSlowed: true)]
        #expect(project.step(jobs: his, pressure: .critical, now: Self.t0) == .pause(suite), "so is a project put first")
        var hot = Conductor()
        let small = [Conductor.Job(key: game, place: nil, cpu: 300, bytes: 85 * Self.mb), Conductor.Job(key: suite, place: nil, cpu: 20, bytes: 6_300 * Self.mb)]
        #expect(hot.step(jobs: small, pressure: .normal, heat: 99, now: Self.t0) == .slow(game), "it makes the heat, whatever it holds")
    }

    /// Red memory and a hot chip at once: the small one that makes the heat is slowed, after those that hold the memory.
    @Test func redMemoryAndAHotChipSlowTheSmallOneThatMakesTheHeat() {
        func jobs(_ use: Double = 300, isSlowed: Bool = false) -> [Conductor.Job] {
            [Conductor.Job(key: game, place: nil, cpu: use, bytes: 85 * Self.mb, isSlowed: isSlowed), Conductor.Job(key: suite, place: nil, cpu: 102, bytes: 6_300 * Self.mb)]
        }
        var c = Conductor()
        #expect(c.step(jobs: jobs(), pressure: .critical, heat: 99, now: Self.t0) == .slow(game))
        for look in 1...3 {
            #expect(c.step(jobs: jobs(), pressure: .critical, heat: 99, now: Self.t0 + Double(look) * step) == nil, "look \(look): not paused, and the suite not asked for it")
        }
        #expect(c.step(jobs: jobs(), pressure: .critical, heat: 80, now: Self.t0 + 4 * step) == nil, "no taking turns with the heat: calm gives it back")
        _ = c.step(jobs: jobs(), pressure: .normal, heat: 80, now: Self.t0 + 5 * step)
        #expect(c.step(jobs: jobs(), pressure: .normal, heat: 80, now: Self.t0 + 6 * step) == .unslow(game))
        var under = Conductor()
        #expect(under.step(jobs: jobs(), pressure: .critical, heat: 98, now: Self.t0) == nil, "memory alone: it holds none")
        var idle = Conductor()
        #expect(idle.step(jobs: jobs(1), pressure: .critical, heat: 99, now: Self.t0) == nil, "it makes no heat")
        var behind = Conductor()
        #expect(behind.step(jobs: jobs(isSlowed: true), pressure: .critical, heat: 99, now: Self.t0) == nil, "slowed already, for the project put first")
        var three = Conductor()
        let more = jobs() + [Conductor.Job(key: third, place: nil, cpu: 100, bytes: 2_000 * Self.mb)]
        let steps = (0...3).map { three.step(jobs: more, pressure: .critical, heat: 99, now: Self.t0 + Double($0) * step) }
        #expect(steps == [.slow(third), .pause(third), .slow(game), nil], "those that hold the memory first")
    }
}
