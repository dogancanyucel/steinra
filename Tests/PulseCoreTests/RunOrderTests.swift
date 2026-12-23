import Foundation
import Testing
@testable import PulseCore

/// The owner's run order (2026-11-14): "the 1st assignment, then the 2nd … then on to the others", the rest wait; new work
/// joins after 10 s unless the owner acts ("if I do nothing for 10 seconds, let it join the order by itself").
@Suite struct RunOrderTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func key(_ pid: Int32, _ started: Double = 100) -> JobKey { JobKey(pid: pid, started: Date(timeIntervalSince1970: started)) }
    let render = key(10), command = key(20), session = key(30), newRender = key(40, t0.timeIntervalSince1970 + 1)

    func work(_ keys: JobKey...) -> [(key: JobKey, name: String, gpu: Bool)] { keys.map { ($0, "job \($0.pid)", false) } }

    @Test func firstRunsTheRestWaitAndTheNextGoesOnWhenItEnds() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render, command, session])
        o.add(command, name: "python3", gpu: false, present: [render, command, session])
        var s = o.step(living: [render, command, session], work: work(render, command, session), now: Self.t0, reading: nil)
        #expect(s.run == render && s.wait == [command] && s.ended.isEmpty)
        s = o.step(living: [command, session], work: work(command, session), now: Self.t0 + 2, reading: nil)
        #expect(s.ended == [render])
        #expect(s.run == command && s.wait.isEmpty)
    }

    @Test func workRunningWhenTheOrderStartsIsLeftAlone() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render, command, session])
        let s = o.step(living: [render, command, session], work: work(render, command, session), now: Self.t0 + 60, reading: nil)
        #expect(s.joined.isEmpty && s.wait.isEmpty)
        #expect(o.joinsAt(session) == nil)
    }

    @Test func newWorkJoinsTheEndAfterTenSecondsNotBefore() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        let living: Set<JobKey> = [render, newRender]
        var s = o.step(living: living, work: work(render, newRender), now: Self.t0, reading: nil)
        #expect(s.joined.isEmpty && o.joinsAt(newRender) == Self.t0 + RunOrder.joinDelay)
        s = o.step(living: living, work: work(render, newRender), now: Self.t0 + 9.9, reading: nil)
        #expect(s.joined.isEmpty && s.wait.isEmpty)
        s = o.step(living: living, work: work(render, newRender), now: Self.t0 + 10, reading: nil)
        #expect(s.joined == [newRender] && s.wait == [newRender] && s.run == render)
        #expect(o.entries.last?.name == "job 40")
    }

    /// T206: a render-run render whose step goes to the gate leaves the order's work and comes back between two shots: with its old
    /// ten seconds it joined at once and was held there, and its row said "joins in 0s" for the whole step.
    @Test func workThatWasAwayStartsItsTenSecondsAgain() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        let living: Set<JobKey> = [render, newRender]
        _ = o.step(living: living, work: work(render, newRender), now: Self.t0 + 1, reading: nil)
        #expect(o.joinsAt(newRender) != nil)
        _ = o.step(living: living, work: work(render), now: Self.t0 + 3, reading: nil)
        #expect(o.joinsAt(newRender) == nil, "at the gate: not the order's")
        let back = o.step(living: living, work: work(render, newRender), now: Self.t0 + 61, reading: nil)
        #expect(back.joined.isEmpty && o.joinsAt(newRender) == Self.t0 + 61 + RunOrder.joinDelay)
    }

    /// T148 S1: what ran before the order is left alone also when it is first listed later (a command under ten seconds
    /// old, an editor that gets busy).
    @Test func workOlderThanTheOrderNeverJoinsByItself() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        _ = o.step(living: [render, command], work: work(render), now: Self.t0, reading: nil)
        for s in [5.0, 20, 40] { _ = o.step(living: [render, command], work: work(render, command), now: Self.t0 + s, reading: nil) }
        #expect(o.position(of: command) == nil && o.joinsAt(command) == nil)
        o.add(command, name: "x", gpu: false, present: [])
        #expect(o.position(of: command) == 1, "the owner may add it")
    }

    /// T173: a job whose start could not be read reaches no process (Pause and Resume check the start), and two such keys
    /// of one pid are equal: it never joins, neither by itself nor by a press, so it can never hold #1 nor stand for a
    /// later process that got its pid.
    @Test func aJobWithAnUnreadStartNeverJoins() {
        let unread = JobKey(pid: 50, started: nil)
        #expect(unread == JobKey(pid: 50, started: nil), "equal by value: why the order must not hold one")
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        o.add(unread, name: "x", gpu: false, present: [])
        #expect(o.position(of: unread) == nil)
        for s in [0.0, 5, 11, 30] {
            let step = o.step(living: [render, unread], work: work(render, unread), now: Self.t0 + s, reading: nil)
            #expect(step.joined.isEmpty)
        }
        #expect(o.position(of: unread) == nil && o.joinsAt(unread) == nil)
        var first = RunOrder()
        first.add(unread, name: "x", gpu: false, present: [unread])
        #expect(!first.isOn, "it does not start an order either")
    }

    /// T235: `npx opencode-ai` joined by itself while npm fetched it, and the talk that followed stood in the order. One he had put there or moved is his.
    @Test func anAgentThatHadJoinedByItselfIsLetGo() {
        func joined() -> RunOrder {
            var o = RunOrder()
            o.add(render, name: "Blender", gpu: false, present: [render])
            for s in [0.0, 10] { _ = o.step(living: [render, newRender], work: work(render, newRender), now: Self.t0 + s, reading: nil) }
            return o
        }
        var o = joined()
        #expect(o.position(of: newRender) == 1, "set up")
        #expect(o.letGo([]) == [] && o.letGo([command]) == [] && o == joined(), "nobody talks")
        #expect(o.letGo([newRender, render]) == [newRender] && o.position(of: newRender) == nil && o.position(of: render) == 0)
        // While he talks to it, it is no work of the order's (`ActiveWork.autoManaged`); a job again, it joins like any (T239).
        #expect(o.step(living: [render, newRender], work: work(render), now: Self.t0 + 60, reading: nil).joined.isEmpty && o.joinsAt(newRender) == nil)
        #expect(o.step(living: [render, newRender], work: work(render, newRender), now: Self.t0 + 700, reading: nil).joined.isEmpty)
        #expect(o.step(living: [render, newRender], work: work(render, newRender), now: Self.t0 + 710, reading: nil).joined == [newRender])
        var moved = joined()
        moved.move(newRender, by: -1)
        #expect(moved.letGo([newRender]) == [] && moved.position(of: newRender) == 0)
        var alone = joined()
        alone.remove(render)
        #expect(alone.letGo([newRender]) == [newRender] && !alone.isOn, "the last one ends the order")
    }

    @Test func leaveRunningKeepsNewWorkOutOfTheOrder() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        _ = o.step(living: [render, newRender], work: work(render, newRender), now: Self.t0, reading: nil)
        o.leaveRunning(newRender)
        let s = o.step(living: [render, newRender], work: work(render, newRender), now: Self.t0 + 30, reading: nil)
        #expect(s.joined.isEmpty && o.position(of: newRender) == nil && o.joinsAt(newRender) == nil)
    }

    @Test func addNowPutsArrivingWorkInAtOnce() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        _ = o.step(living: [render, newRender], work: work(render, newRender), now: Self.t0, reading: nil)
        o.add(newRender, name: "ffmpeg", gpu: false, present: [render, newRender])
        #expect(o.position(of: newRender) == 1 && o.joinsAt(newRender) == nil)
    }

    @Test func workThatEndsBeforeJoiningIsForgotten() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        _ = o.step(living: [render, newRender], work: work(render, newRender), now: Self.t0, reading: nil)
        _ = o.step(living: [render], work: work(render), now: Self.t0 + 5, reading: nil)
        #expect(o.joinsAt(newRender) == nil)
    }

    /// A finished job's pid taken by a new process is not the job: the order moves on.
    @Test func aReusedPidIsTheEndOfTheJob() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: false, present: [render])
        o.add(command, name: "python3", gpu: false, present: [render, command])
        let reused = Self.key(10, 999)
        let s = o.step(living: [reused, command], work: work(reused, command), now: Self.t0, reading: nil)
        #expect(s.ended == [render] && s.run == command)
    }

    @Test func moveSwapsPlacesAndRemovingTheLastEndsTheOrder() {
        var o = RunOrder()
        o.add(render, name: "a", gpu: false, present: [])
        o.add(command, name: "b", gpu: false, present: [])
        o.move(command, by: -1)
        #expect(o.entries.map(\.key) == [command, render])
        o.move(command, by: -1)  // already first: nothing moves
        #expect(o.entries.map(\.key) == [command, render])
        o.remove(command)
        o.remove(render)
        #expect(!o.isOn)
        // With the order off, new work is nobody's business.
        let s = o.step(living: [newRender], work: work(newRender), now: Self.t0, reading: nil)
        #expect(s.run == nil && s.joined.isEmpty && o.joinsAt(newRender) == nil)
    }

    // T30 (owner 2026-11-16: "there is GPU and RAM, so why do jobs wait instead of starting"): the order holds a job only
    // while the Mac has no room for it.
    static let gb: UInt64 = 1 << 30
    static func reading(freeGB: UInt64 = 20, pressure: PressureLevel = .normal, gpu: Double? = 5) -> GateReading {
        GateReading(availableRAM: freeGB * gb, pressure: pressure, gpuBusy: gpu, totalRAM: 32 * gb)
    }

    @Test func withRoomEveryJobInTheOrderRunsAndKeepsItsPlace() {
        var o = RunOrder()
        o.add(render, name: "Blender", gpu: true, present: [])
        o.add(command, name: "python3", gpu: false, present: [])
        o.add(newRender, name: "ffmpeg", gpu: false, present: [])
        let s = o.step(living: [render, command, newRender], work: [], now: Self.t0, reading: Self.reading())
        #expect(s.run == render && s.alsoRun == [command, newRender] && s.wait.isEmpty)
        #expect(o.entries.map(\.key) == [render, command, newRender] && o.isRunning(newRender) && o.waitReason == nil)
    }

    /// The gate's margin (4 GB on the Mac, 2 on Windows) stays free for the owner's own apps: with less, a waiting job stays paused and says why.
    @Test func withoutRoomTheRestWaitAndSayWhy() {
        var o = RunOrder()
        o.add(render, name: "a", gpu: false, present: [])
        o.add(command, name: "b", gpu: false, present: [])
        let short = Gate.margin / Self.gb - 1
        var s = o.step(living: [render, command], work: [], now: Self.t0, reading: Self.reading(freeGB: short))
        #expect(s.run == render && s.wait == [command] && s.alsoRun.isEmpty)
        #expect(o.waitReason == .memory(need: RunOrder.resumeNeed, available: short * Self.gb,
                                           startsAt: Gate.wanted(need: RunOrder.resumeNeed, totalRAM: nil)))
        // Other numbers, the same order: views of the order are not told (T148).
        let before = o
        _ = o.step(living: [render, command], work: [], now: Self.t0 + 1, reading: Self.reading(freeGB: short - 1))
        #expect(o != before && o.withoutReason == before.withoutReason)
        s = o.step(living: [render, command], work: [], now: Self.t0 + 2, reading: Self.reading(pressure: .warning))
        #expect(s.wait == [command] && o.waitReason == .pressure(.warning))
        // No reading at all is not room.
        s = o.step(living: [render, command], work: [], now: Self.t0 + 4, reading: nil)
        #expect(s.wait == [command] && o.waitReason == .unread)
        s = o.step(living: [render, command], work: [], now: Self.t0 + 6, reading: Self.reading(freeGB: short + 2))
        #expect(s.alsoRun == [command] && s.wait.isEmpty)
    }

    /// A render waits while the GPU is busy, and a second render waits until the first one's load shows (60 s); a
    /// command behind a waiting render does not wait for the GPU ("tam kapasite").
    @Test func rendersWaitForTheGPUCommandsDoNot() {
        var o = RunOrder()
        let r2 = Self.key(50)
        o.add(command, name: "first", gpu: false, present: [])
        o.add(render, name: "render A", gpu: true, present: [])
        o.add(r2, name: "render B", gpu: true, present: [])
        o.add(newRender, name: "zip", gpu: false, present: [])
        let living: Set<JobKey> = [command, render, r2, newRender]
        var s = o.step(living: living, work: [], now: Self.t0, reading: Self.reading(gpu: 80))
        #expect(s.alsoRun == [newRender] && s.wait == [render, r2] && o.waitReason == .gpuBusy(percent: 80, limit: Gate.gpuLimitIdle))
        s = o.step(living: living, work: [], now: Self.t0 + 5, reading: Self.reading(gpu: 10))
        #expect(s.alsoRun == [render, newRender] && s.wait == [r2] && o.waitReason == .gpuJobStarting)
        s = o.step(living: living, work: [], now: Self.t0 + 5 + Gate.warmup, reading: Self.reading(gpu: 10))
        #expect(s.alsoRun == [render, r2, newRender] && s.wait.isEmpty)
    }

    /// Once let run, a job is not paused again by the order when room runs out — red pressure is the conductor's.
    @Test func aJobLetRunIsNotPausedAgainByTheOrder() {
        var o = RunOrder()
        o.add(render, name: "a", gpu: false, present: [])
        o.add(command, name: "b", gpu: false, present: [])
        _ = o.step(living: [render, command], work: [], now: Self.t0, reading: Self.reading())
        let s = o.step(living: [render, command], work: [], now: Self.t0 + 2, reading: Self.reading(freeGB: 1, pressure: .critical))
        #expect(s.alsoRun == [command] && s.wait.isEmpty)
    }

    /// T101 / T115: while gamer mode is on nothing new starts. A job the order held waiting stays held when the one
    /// before it ends and it becomes #1, and says why; it runs once gamer mode is off. One the owner adds as #1 meanwhile
    /// waits for the end of gamer mode too, paused or not (owner, 2026-12-19); what ran in the order before it stays.
    @Test func gamerModeHoldsAWaitingJobThatBecomesFirst() {
        var o = RunOrder()
        var gamer = Self.reading()
        gamer.gamerMode = true
        o.add(render, name: "a", gpu: false, present: [])
        _ = o.step(living: [render], work: [], now: Self.t0 - 2, reading: Self.reading())
        o.add(command, name: "b", gpu: false, present: [])
        var s = o.step(living: [render, command], work: [], now: Self.t0, reading: gamer)
        #expect(s.run == render && s.wait == [command] && o.waitReason == .gamerMode)
        s = o.step(living: [command], work: [], now: Self.t0 + 2, reading: gamer)
        #expect(s.ended == [render])
        #expect(s.run == nil && s.wait == [command] && !o.isRunning(command), "it waited: it does not start mid-game")
        #expect(o.waitReason == .gamerMode)
        s = o.step(living: [command], work: [], now: Self.t0 + 4, reading: Self.reading())
        #expect(s.run == command && s.wait.isEmpty && o.isRunning(command) && o.waitReason == nil)

        var started = RunOrder()
        started.add(newRender, name: "c", gpu: false, present: [newRender])
        s = started.step(living: [newRender], work: work(newRender), now: Self.t0, reading: gamer)
        #expect(s.run == nil && s.wait == [newRender] && !started.isRunning(newRender) && started.waitReason == .gamerMode)
        s = started.step(living: [newRender], work: work(newRender), now: Self.t0 + 2, reading: Self.reading())
        #expect(s.run == newRender && s.wait.isEmpty && started.isRunning(newRender))
    }

    /// T148 B1: the gate's reading goes stale (nil) while gamer mode is still on, since the owner's press is known
    /// without any reading: a job it holds does not start mid-game.
    @Test func gamerModeHoldsTheFirstWithoutAFreshReading() {
        var o = RunOrder()
        o.add(command, name: "b", gpu: false, present: [])
        var s = o.step(living: [command], work: [], now: Self.t0, reading: nil, gamerMode: true)
        #expect(s.run == nil && s.wait == [command] && o.waitReason == .gamerMode)
        s = o.step(living: [command], work: [], now: Self.t0 + 30, reading: nil, gamerMode: true)
        #expect(s.run == nil && s.wait == [command])
        s = o.step(living: [command], work: [], now: Self.t0 + 32, reading: nil, gamerMode: false)
        #expect(s.run == command)
        // Pressed since the gate's last look: the old reading says room, and nothing new starts all the same.
        o.add(render, name: "a", gpu: false, present: [])
        s = o.step(living: [command, render], work: [], now: Self.t0 + 34, reading: Self.reading(), gamerMode: true)
        #expect(s.run == command && s.wait == [render] && o.waitReason == .gamerMode)
    }

    /// T148 S2 (owner 2026-12-19): moving the running #1 down never pauses it; the move decides only who starts next,
    /// so the new #1 waits for room while the old one still runs, and starts when it comes or the old one ends.
    @Test func movingTheRunningFirstDownNeverPausesIt() {
        let short = Self.reading(freeGB: Gate.margin / Self.gb - 1)
        func moved() -> RunOrder {
            var o = RunOrder()
            o.add(render, name: "a", gpu: true, present: [])
            o.add(command, name: "b", gpu: false, present: [])
            _ = o.step(living: [render, command], work: [], now: Self.t0, reading: short)
            o.move(render, by: 1)
            return o
        }
        var o = moved()
        var s = o.step(living: [render, command], work: [], now: Self.t0 + 1, reading: short)
        #expect(s.run == nil && s.alsoRun == [render] && s.wait == [command], "the running job runs on, the new #1 is next")
        #expect(!o.isRunning(command) && o.waitReason != nil && o.entries.map(\.key) == [command, render])
        s = o.step(living: [render, command], work: [], now: Self.t0 + 3, reading: nil)
        #expect(s.wait == [command] && o.waitReason == .unread, "no reading is not room")
        s = o.step(living: [render, command], work: [], now: Self.t0 + 5, reading: Self.reading())
        #expect(s.run == command && s.alsoRun == [render] && s.wait.isEmpty, "room came")
        s = o.step(living: [render, command], work: [], now: Self.t0 + 7, reading: short)
        #expect(s.run == command && s.alsoRun == [render], "let run, it is not paused again")

        o = moved()
        _ = o.step(living: [render, command], work: [], now: Self.t0 + 1, reading: short)
        s = o.step(living: [command], work: [], now: Self.t0 + 3, reading: short)
        #expect(s.run == command, "the old one ended: #1 runs")

        o = moved()
        _ = o.step(living: [render, command], work: [], now: Self.t0 + 1, reading: short)
        o.move(render, by: -1)
        s = o.step(living: [render, command], work: [], now: Self.t0 + 3, reading: short)
        #expect(s.run == render && s.wait == [command] && o.isRunning(render), "moved back: as before")
    }

    /// T148 B4 / O8: the clock set back an hour neither keeps a new job out for an hour nor a second render waiting.
    @Test func aClockSetBackRestartsTheWaitsInsteadOfFreezingThem() {
        var o = RunOrder()
        o.add(command, name: "first", gpu: false, present: [])
        o.add(render, name: "A", gpu: true, present: [])
        let r2 = Self.key(50)
        o.add(r2, name: "B", gpu: true, present: [])
        let living: Set<JobKey> = [command, render, r2, newRender]
        _ = o.step(living: living, work: work(newRender), now: Self.t0, reading: Self.reading())
        let back = Self.t0 - 3600
        var s = o.step(living: living, work: work(newRender), now: back, reading: Self.reading())
        #expect(s.wait == [r2] && o.joinsAt(newRender) == back + RunOrder.joinDelay)
        s = o.step(living: living, work: work(newRender), now: back + RunOrder.joinDelay, reading: Self.reading())
        #expect(s.joined == [newRender])
        s = o.step(living: living, work: [], now: back + Gate.warmup, reading: Self.reading())
        #expect(s.alsoRun.contains(r2))
    }

    @Test func whenEveryJobEndsTheOrderTurnsOffAndStopsWatching() {
        var o = RunOrder()
        o.add(render, name: "a", gpu: false, present: [render])
        let s = o.step(living: [newRender], work: work(newRender), now: Self.t0, reading: nil)
        #expect(s.ended == [render] && !o.isOn && o.joinsAt(newRender) == nil)
    }
}

@Suite struct FreshnessTests {
    @Test func aReadingOlderThanTheLastOneAppliedIsDropped() {
        var f = Freshness()
        let t = ContinuousClock.now
        // The wall clock goes back an hour at the fourth: only the steady clock says which reading is newer (T148 B4).
        func at(_ s: Int, wall: TimeInterval = 0) -> ReadTime {
            ReadTime(date: Date(timeIntervalSince1970: 1_800_000_000 + Double(s) + wall), steady: t + .seconds(s))
        }
        let answers = [at(0), at(2), at(1), at(2), at(3, wall: -3600)].map { f.accept($0) }
        // t+1 was read before the last one applied; t+2 a second time is the same reading.
        #expect(answers == [true, true, false, false, true])
    }

    /// T148 P4: after a clock set back an old moment lies ahead of now: that is not "just now", or a Steinra that had quit
    /// would read as answering, and a job as loading, until the clock was back.
    @Test func aMomentFarAheadIsNotRecent() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect((now - 5).isWithin(20, of: now) && (now + 1).isWithin(20, of: now))
        #expect(!(now - 20).isWithin(20, of: now) && !(now + 3600).isWithin(20, of: now))
        let state = GateState(time: now + 3600, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        #expect(!state.isFresh(now: now))
    }

    /// AW8: CPU percents divide by the time the Mac was awake; an age counts the sleep.
    @Test func sleepCountsForAgeAndNotForCPU() {
        let steady = ContinuousClock.now, awake = SuspendingClock.now
        let before = ReadTime(date: Date(), steady: steady, awake: awake)
        let after = ReadTime(date: Date(), steady: steady + .seconds(3605), awake: awake + .seconds(5))
        #expect(abs(after.awakeSince(before) - 5) < 0.001 && abs(before.age(now: after.steady) - 3605) < 0.001 && after.isNewer(than: before))
    }
}

@Suite struct ProcessTreeTests {
    static func row(_ pid: Int32, _ ppid: Int32, uid: UInt32 = 501) -> ProcessRow {
        ProcessRow(pid: pid, path: "/bin/p\(pid)", uid: uid, footprint: 0, ppid: ppid)
    }

    /// session 11 → zsh 12 → bash 13 → Blender 14 (a row of its own) → helper 15; session 11 → node 16 (MCP server).
    static let rows = [row(11, 1), row(12, 11), row(13, 12), row(14, 13), row(15, 14), row(16, 11), row(17, 16, uid: 0), row(99, 11)]

    @Test func aJobIsItsProcessAndWhatRunsUnderIt() {
        let m = ProcessTree.members(of: 11, rows: Self.rows, myUID: 501, otherRoots: [], never: [])
        #expect(Set(m.map(\.pid)) == [11, 12, 13, 14, 15, 16, 99] && m.first?.pid == 11)
    }

    /// Pausing the session must not pause the render it started — the render has its own place in the order.
    @Test func anotherListedJobsSubtreeIsLeftOut() {
        let m = ProcessTree.members(of: 11, rows: Self.rows, myUID: 501, otherRoots: [14], never: [])
        #expect(Set(m.map(\.pid)) == [11, 12, 13, 16, 99])
    }

    /// Pausing a session must not freeze its `steinra run` clients: a waiting one would never start its job while the
    /// gate kept its memory reserved, and a granted one's job has its own row (Fable review, 2026-11-17).
    @Test func aGateClientsSubtreeIsNeverPartOfTheSessionAboveIt() {
        let gate = "/Applications/Steinra.app/Contents/Helpers/steinra"
        let rows = Self.rows + [ProcessRow(pid: 20, path: gate, uid: 501, footprint: 0, ppid: 12),
                                Self.row(21, 20), Self.row(22, 21)]
        let m = ProcessTree.members(of: 11, rows: rows, myUID: 501, otherRoots: [14], never: [])
        #expect(Set(m.map(\.pid)) == [11, 12, 13, 16, 99])
    }

    @Test func pulseItselfAndOtherUsersAreNeverMembers() {
        let m = ProcessTree.members(of: 11, rows: Self.rows, myUID: 501, otherRoots: [], never: [99])
        #expect(!m.contains { $0.pid == 99 || $0.pid == 17 })
        #expect(ProcessTree.members(of: 99, rows: Self.rows, myUID: 501, otherRoots: [], never: [99]).isEmpty)
        #expect(ProcessTree.members(of: 17, rows: Self.rows, myUID: 501, otherRoots: [], never: []).isEmpty)
    }
}
