import Foundation
import Testing
@testable import PulseCore

/// My jobs on Windows, part 3 (T51): the Mac's run order and conductor on Windows' rows, driven through fake hands that
/// suspend and slow processes in a made-up process list, so every case runs without touching a real program.
@Suite struct WinJobsTests {
    static let t0 = Date(timeIntervalSince1970: 1_000_000)
    static let gb: UInt64 = 1 << 30
    static let bash = "C:\\Program Files\\Git\\usr\\bin\\bash.exe"

    /// The laptop's room: 16 GB, `free` available; 1 GB is under the 2 GB margin (T81), 6 and 8 are room.
    static func room(_ free: UInt64, _ pressure: PressureLevel = .normal, gpu: Double = 5) -> GateReading {
        GateReading(availableRAM: free * gb, pressure: pressure, gpuBusy: gpu, totalRAM: 16 * gb)
    }

    /// A made-up laptop: processes, and hands that act on them as Windows would.
    final class World {
        var processes: [WinProcess]
        var log: [String] = []
        var saved: (held: [JobKey], slowed: [SlowedProcess]) = ([], [])
        var slowedNow: Set<Int32> = []
        init(_ processes: [WinProcess]) { self.processes = processes }

        var anySuspended: Bool { processes.contains { $0.isSuspended } }

        func key(_ pid: Int32) -> JobKey { JobKey(pid: pid, started: processes.first { $0.pid == pid }?.started) }

        func set(_ keys: [JobKey], suspended: Bool) -> [JobKey] {
            var done: [JobKey] = []
            for k in keys {
                guard let i = processes.firstIndex(where: { JobKey(pid: $0.pid, started: $0.started) == k }) else { continue }
                processes[i].isSuspended = suspended
                processes[i].isHeld = suspended
                done.append(k)
            }
            return done
        }

        var hands: JobHands {
            JobHands(
                pause: { [unowned self] keys in
                    let done = self.set(keys, suspended: true)
                    self.log.append("pause " + done.map { "\($0.pid)" }.joined(separator: ","))
                    return done
                },
                resume: { [unowned self] keys in
                    let done = self.set(keys, suspended: false)
                    if !done.isEmpty { self.log.append("resume " + done.map { "\($0.pid)" }.joined(separator: ",")) }
                },
                slow: { [unowned self] keys in
                    self.log.append("slow " + keys.map { "\($0.pid)" }.joined(separator: ","))
                    keys.forEach { self.slowedNow.insert($0.pid) }
                    return keys.map { SlowedProcess(key: $0, priority: 0x20) }
                },
                unslow: { [unowned self] list in
                    if !list.isEmpty { self.log.append("unslow " + list.map { "\($0.key.pid)" }.joined(separator: ",")) }
                    list.forEach { self.slowedNow.remove($0.key.pid) }
                },
                save: { [unowned self] held, slowed in self.saved = (held, slowed) })
        }

        func rows(at now: Date) -> [WorkItem] {
            WinWork.find(processes, previous: [:], interval: 0, now: now, ownPID: 99, cwd: { _ in nil })
        }
    }

    static func p(_ pid: Int32, _ ppid: Int32, _ path: String, age: TimeInterval = 600) -> WinProcess {
        WinProcess(pid: pid, ppid: ppid, path: path, started: t0.addingTimeInterval(-age))
    }

    /// Windows Terminal -> bash -> three commands (each with a helper under it), and Steinra.
    static func laptop() -> World {
        World([
            p(1, 0, "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe", age: 9000),
            p(2, 1, bash, age: 8000),
            p(10, 2, "C:\\tools\\ffmpeg.exe", age: 3000),     // a render: oldest, most needed
            p(11, 10, "C:\\tools\\helper.exe", age: 3000),
            p(20, 2, "C:\\tools\\build.exe", age: 1200),
            p(21, 20, "C:\\tools\\helper.exe", age: 1200),
            p(30, 2, "C:\\tools\\test.exe", age: 60),          // newest, least needed
            p(99, 2, "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra\\Steinra.exe", age: 30),
        ])
    }

    static func jobs(_ w: World) -> WinJobs { WinJobs(ownPID: 99, hands: w.hands) }

    static func look(_ j: inout WinJobs, _ w: World, at s: TimeInterval, _ reading: GateReading?) -> Int {
        let now = t0.addingTimeInterval(s)
        return j.observe(processes: w.processes, work: w.rows(at: now), readAt: now, reading: reading)
    }

    @Test func theFirstAddStartsTheOrderAndLeavesWhatRunsAlone() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        #expect(j.add(w.key(10), now: Self.t0, reading: Self.room(8)) == 1)
        #expect(j.order.entries.map(\.key.pid) == [10])
        #expect(j.held.isEmpty)
        // Running before the order started: never joins by itself.
        _ = Self.look(&j, w, at: 30, Self.room(8))
        #expect(j.order.entries.map(\.key.pid) == [10])
    }

    @Test func aJobAddedWaitsPausedWithoutRoomAndRunsWithIt() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        #expect(j.add(w.key(20), now: Self.t0, reading: Self.room(1)) == 2)
        // 1 GB available is under the 2 GB Windows leaves for the owner (`Gate.margin`): #2 waits, paused with its helper.
        #expect(j.held[w.key(20)] == [w.key(20), w.key(21)])
        #expect(w.log == ["pause 20,21"])
        #expect(j.order.waitReason != nil)
        _ = Self.look(&j, w, at: 2, Self.room(6))
        #expect(j.held.isEmpty)
        #expect(w.log.last == "resume 20,21")
        #expect(j.order.isRunning(w.key(20)))
    }

    @Test func workStartedWhileTheOrderIsOnJoinsAfterTenSeconds() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: -1))
        #expect(Self.look(&j, w, at: 12, Self.room(1)) == 0)
        #expect(j.order.joinsAt(w.key(40)) != nil)
        #expect(Self.look(&j, w, at: 22, Self.room(1)) == 1)
        #expect(j.order.entries.map(\.key.pid) == [10, 40])
        #expect(j.isPaused(w.key(40)))
    }

    /// T167: Pause tells whether it reached the job; a job gone before the press is not reported paused.
    @Test func pauseSaysWhetherItReachedTheJob() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        let gone = w.key(30)
        w.processes.removeAll { $0.pid == 30 }
        #expect(j.pause(gone, now: Self.t0) == false)
        #expect(!j.isPaused(gone))
        #expect(j.pause(w.key(20), now: Self.t0) == true)
    }

    /// T169: Stop's let-go wakes a job paused from outside Steinra (Resource Monitor) too, so its window can answer.
    @Test func letGoWakesAJobPausedFromOutside() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = w.set([w.key(20), w.key(21)], suspended: true)  // Resource Monitor's pause: not Steinra's
        _ = Self.look(&j, w, at: 0, nil)
        #expect(j.isPaused(w.key(20)))
        j.letGo(w.key(20))
        #expect(w.log.last == "resume 20,21")
        #expect(!w.anySuspended)
    }

    @Test func leaveRunningKeepsANewJobOutOfTheOrder() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: -1))
        _ = Self.look(&j, w, at: 12, Self.room(1))
        j.leaveRunning(w.key(40))
        _ = Self.look(&j, w, at: 30, Self.room(1))
        #expect(j.order.entries.map(\.key.pid) == [10])
        #expect(!j.isPaused(w.key(40)))
    }

    @Test func anEndedFirstLetsTheNextRunAndResumeAllWakesEverything() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        j.add(w.key(20), now: Self.t0, reading: Self.room(1))
        j.add(w.key(30), now: Self.t0, reading: Self.room(1))
        #expect(Set(j.held.keys) == [w.key(20), w.key(30)])
        w.processes.removeAll { $0.pid == 10 || $0.pid == 11 }
        _ = Self.look(&j, w, at: 2, Self.room(1))
        #expect(j.order.entries.map(\.key.pid) == [20, 30])
        #expect(j.held.keys.map(\.pid) == [30])
        j.resumeAll()
        #expect(!j.order.isOn)
        #expect(j.held.isEmpty)
        #expect(w.saved.held.isEmpty)
        #expect(!w.anySuspended)
    }

    /// The owner pauses the order's #1: it leaves the order and stays paused; the next look does not wake it.
    @Test func theOwnersPauseOfAnOrderedJobHolds() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.add(w.key(10), now: Self.t0, reading: Self.room(8))
        j.add(w.key(20), now: Self.t0, reading: Self.room(8))
        j.pause(w.key(10), now: Self.t0)
        _ = Self.look(&j, w, at: 2, Self.room(8))
        _ = Self.look(&j, w, at: 6, Self.room(8))
        #expect(j.held[w.key(10)] != nil)
        #expect(w.processes.first { $0.pid == 10 }?.isSuspended == true)
        #expect(j.order.entries.map(\.key.pid) == [20])
    }

    /// T148 O1: the owner pauses a job in its first 10 s, before it has a place: it is out of the order for good. It
    /// joined at 10 s, and the order's first room woke it, so his Pause (and "Pause all") lasted ten seconds.
    @Test func theOwnersPauseOfAnArrivingJobHolds() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.add(w.key(10), now: Self.t0, reading: Self.room(8))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: -1))
        _ = Self.look(&j, w, at: 12, Self.room(8))
        #expect(j.order.joinsAt(w.key(40)) != nil, "set up: the job is arriving")
        j.pause(w.key(40), now: Self.t0 + 14)
        for s in [16.0, 24, 30, 40] { _ = Self.look(&j, w, at: s, Self.room(8)) }
        #expect(j.order.entries.map(\.key.pid) == [10])
        #expect(j.held[w.key(40)] != nil && w.processes.first { $0.pid == 40 }?.isSuspended == true, "\(w.log)")
    }

    /// O1's sibling: an arriving job somebody else stopped (Ctrl-Z, Resource Monitor) does not join, or the order would
    /// wake a stop that is not Steinra's; once it runs again its ten seconds start.
    @Test func anArrivingJobSomeoneElseStoppedDoesNotJoinUntilItRuns() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.add(w.key(10), now: Self.t0, reading: Self.room(8))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: -1))
        _ = Self.look(&j, w, at: 12, Self.room(8))
        _ = w.set([w.key(40)], suspended: true)
        for s in [14.0, 24, 34] { _ = Self.look(&j, w, at: s, Self.room(8)) }
        #expect(j.order.position(of: w.key(40)) == nil && w.processes.last?.isSuspended == true, "\(w.log)")
        _ = w.set([w.key(40)], suspended: false)
        _ = Self.look(&j, w, at: 36, Self.room(8))
        #expect(j.order.position(of: w.key(40)) == nil && j.order.joinsAt(w.key(40)) == Self.t0 + 46)
        _ = Self.look(&j, w, at: 46, Self.room(8))
        #expect(j.order.position(of: w.key(40)) == 1)
    }

    @Test func moveAndTakeOut() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        j.add(w.key(20), now: Self.t0, reading: Self.room(1))
        j.move(w.key(20), by: -1, now: Self.t0, reading: Self.room(1))
        #expect(j.order.entries.map(\.key.pid) == [20, 10])
        // The running one runs on, the new #1 waits for room (owner, 2026-12-19), then for nothing once it is alone.
        #expect(j.held.keys.map(\.pid) == [20] && !j.isPaused(w.key(10)))
        j.remove(w.key(10))
        _ = Self.look(&j, w, at: 2, Self.room(1))
        #expect(j.held.isEmpty)
        #expect(j.order.entries.map(\.key.pid) == [20])
    }

    /// The Mac's conductor on Windows: red slows the newest job, then pauses it, then slows the next; the oldest (most
    /// needed) is never touched; calm undoes the steps one by one.
    @Test func theConductorEasesOffTheLeastNeededAndUndoesOnCalm() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        let step = Conductor.stepEvery
        func conduct(_ s: TimeInterval, _ pressure: PressureLevel) {
            _ = Self.look(&j, w, at: s, nil)
            j.conduct(pressure: pressure, on: true, now: Self.t0.addingTimeInterval(s))
        }
        conduct(0, .critical)
        #expect(w.log == ["slow 30"])
        #expect(j.isSlowed(w.key(30)))
        #expect(w.saved.slowed.map(\.key.pid) == [30])
        conduct(step, .critical)
        #expect(w.log.last == "pause 30")
        conduct(2 * step, .critical)
        #expect(w.log.last == "slow 20,21")
        conduct(3 * step, .critical)
        conduct(4 * step, .critical)
        let renderTouched = w.log.contains { (line: String) -> Bool in line.contains("10") }
        #expect(!renderTouched)  // the render, most needed
        // Calm: the last step first.
        conduct(4 * step + 1, .normal)
        conduct(5 * step + 1, .normal)
        #expect(w.log.last == "resume 20,21")
        conduct(6 * step + 1, .normal)
        conduct(7 * step + 1, .normal)
        conduct(8 * step + 1, .normal)
        #expect(!j.conductor.isActing)
        #expect(j.slowed.isEmpty)
        #expect(j.held.isEmpty)
        #expect(w.slowedNow.isEmpty)
        #expect(!w.anySuspended)
    }

    /// T164: a slowed job whose root ended while a member lives on (a `bash -c` root that exits, Blender running on) gets
    /// that member back to full speed; before, the entry was dropped and the member stayed in efficiency mode for good.
    @Test func aSlowedJobsLivingMembersSpeedUpWhenItsRootEnds() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        let step = Conductor.stepEvery
        for s in [0, step, 2 * step] {
            _ = Self.look(&j, w, at: s, nil)
            j.conduct(pressure: .critical, on: true, now: Self.t0.addingTimeInterval(s))
        }
        #expect(w.log.last == "slow 20,21")
        w.processes.removeAll { $0.pid == 20 }
        _ = Self.look(&j, w, at: 2 * step + 2, nil)
        #expect(w.log.last == "unslow 20,21")
        #expect(!w.slowedNow.contains(21))
        #expect(w.saved.slowed.allSatisfy { $0.key.pid != 21 })
    }

    /// T116 (the Mac's T94): heat at `Heat.hotAt` eases off a job with memory normal; between the lines nothing changes;
    /// under `Heat.coolBelow` calm undoes it. T147: the job eased off is the one using the most CPU (here the newest).
    @Test func heatEasesOffTheHottestJobAndCoolUndoesIt() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        var work = w.rows(at: Self.t0)
        for i in work.indices { work[i].cpuPercent = [10: 100, 20: 60, 30: 300][work[i].pid] }
        _ = j.observe(processes: w.processes, work: work, readAt: Self.t0, reading: nil)
        let step = Conductor.stepEvery
        j.conduct(pressure: .normal, heat: Heat.hotAt - 0.1, on: true, now: Self.t0)
        #expect(w.log.isEmpty, "just under the hot line is not hot")
        j.conduct(pressure: .normal, heat: Heat.hotAt, on: true, now: Self.t0 + 1)
        #expect(w.log == ["slow 30"])
        j.conduct(pressure: .normal, heat: Heat.coolBelow + 2, on: true, now: Self.t0 + 1 + 3 * step)
        #expect(w.log == ["slow 30"] && j.isSlowed(w.key(30)), "between the lines it holds")
        j.conduct(pressure: .normal, heat: Heat.coolBelow - 1, on: true, now: Self.t0 + 1 + 4 * step)
        j.conduct(pressure: .normal, heat: Heat.coolBelow - 1, on: true, now: Self.t0 + 1 + 5 * step)
        #expect(w.log.last == "unslow 30")
        #expect(!j.conductor.isActing && j.slowed.isEmpty)
    }

    /// T115 (the Mac's T101): while game mode is on, red still eases a job off, but calm undoes nothing, so a job the
    /// conductor slowed does not come back mid-game; once game mode is off, calm undoes it as before.
    @Test func gameModeHoldsTheConductorsStepsThroughCalm() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        let step = Conductor.stepEvery
        j.conduct(pressure: .critical, on: true, gameMode: true, now: Self.t0)
        #expect(w.log == ["slow 30"])
        for n in 1...4 { j.conduct(pressure: .normal, on: true, gameMode: true, now: Self.t0 + Double(n) * step) }
        #expect(w.log == ["slow 30"], "nothing undone while game mode is on")
        #expect(j.isSlowed(w.key(30)))
        for n in 5...8 { j.conduct(pressure: .normal, on: true, gameMode: false, now: Self.t0 + Double(n) * step) }
        #expect(!j.isSlowed(w.key(30)))
        #expect(w.slowedNow.isEmpty)
    }

    /// T115: with game mode on, the order's #1 ends and the #2 it held waiting stays paused, since nothing new starts
    /// mid-game; it runs once game mode is off.
    @Test func gameModeKeepsAWaitingJobPausedWhenItBecomesFirst() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        var gamer = Self.room(8)
        gamer.gamerMode = true
        _ = Self.look(&j, w, at: 0, gamer)
        j.add(w.key(10), now: Self.t0, reading: gamer)
        j.add(w.key(20), now: Self.t0, reading: gamer)
        #expect(j.held[w.key(20)] != nil)
        w.processes.removeAll { $0.pid == 10 || $0.pid == 11 }
        _ = Self.look(&j, w, at: 2, gamer)
        _ = Self.look(&j, w, at: 2 + WinJobs.pauseSettles, gamer)
        #expect(j.held[w.key(20)] != nil && w.processes.first { $0.pid == 20 }?.isSuspended == true, "\(w.log)")
        _ = Self.look(&j, w, at: 10, Self.room(8))
        #expect(j.held.isEmpty && w.processes.first { $0.pid == 20 }?.isSuspended == false)
    }

    /// T115: the saved choice's "Pause all heavy jobs" pauses every render and command, not only the eight the game
    /// frame shows, and leaves a Claude Code session running.
    @Test func pauseAllPausesEveryHeavyJobButNoSession() {
        let session = Self.p(3, 0, "C:\\Users\\me\\.local\\bin\\claude.exe", age: 9000)
        let commands = (0..<10).map { Self.p(Int32(40 + $0), 2, "C:\\tools\\job\($0).exe", age: 600) }
        let w = World(Self.laptop().processes + [session] + commands)
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        #expect(j.pauseAll(now: Self.t0) == 13)
        let heavy = w.rows(at: Self.t0).filter(\.kind.joinsOrder)
        #expect(heavy.count == 13 && heavy.allSatisfy { j.isPaused($0.key) })
        #expect(w.processes.first { $0.pid == 3 }?.isSuspended == false, "a session is never paused")
        #expect(j.pauseAll(now: Self.t0) == 0, "nothing paused twice")
    }

    /// The review of T148: "Pause all" with an order on paused the running #1 and skipped the waiting #2, which became #1
    /// and started.
    @Test func pauseAllKeepsTheOrdersWaitingJobsPausedToo() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        j.add(w.key(20), now: Self.t0, reading: Self.room(1))
        #expect(j.isPaused(w.key(20)) && !j.isPaused(w.key(10)), "set up: #2 waits")
        j.pauseAll(now: Self.t0 + 1)
        for s in [5.0, 10] { _ = Self.look(&j, w, at: s, Self.room(8)) }
        #expect([10, 20, 30].allSatisfy { p in w.processes.first { $0.pid == p }?.isSuspended == true }, "\(w.log)")
        #expect(!j.order.isOn)
    }

    @Test func switchingTheConductorOffLeavesTheOrdersWaitingJobPaused() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        for s in [0.0, 30] { j.conduct(pressure: .critical, on: true, now: Self.t0 + s) }
        j.add(w.key(10), now: Self.t0 + 31, reading: Self.room(1))
        j.add(w.key(30), now: Self.t0 + 31, reading: Self.room(1))
        j.conduct(pressure: .critical, on: false, now: Self.t0 + 32)
        #expect(w.processes.first { $0.pid == 30 }?.isSuspended == true && w.slowedNow.isEmpty, "\(w.log)")
    }

    @Test func gamerModeHoldsTheFirstWithTheRoomUnread() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        j.gamerMode = true
        _ = Self.look(&j, w, at: 0, nil)
        j.add(w.key(10), now: Self.t0, reading: nil)
        #expect(j.isPaused(w.key(10)))
        j.gamerMode = false
        _ = Self.look(&j, w, at: 5, nil)
        #expect(j.held.isEmpty && !w.anySuspended)
    }

    /// A helper's own child, born after the job's process ended, is sped up too.
    @Test func whatAnEndedSlowedJobsHelperStartsIsSpedUpToo() {
        let w = Self.laptop()
        w.processes.removeAll { $0.pid == 30 }
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(w.slowedNow == [20, 21], "set up")
        w.processes.removeAll { $0.pid == 20 }
        w.processes.append(Self.p(22, 21, "C:\\tools\\late.exe", age: 0)); w.slowedNow.insert(22)
        _ = Self.look(&j, w, at: 2, nil)
        #expect(w.slowedNow.isEmpty, "\(w.log)")
    }

    @Test func theOwnersButtonTakesAJobFromTheConductorAndTheSwitchUndoesIt() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(j.isSlowed(w.key(30)))
        j.pause(w.key(30), now: Self.t0)
        #expect(!j.isSlowed(w.key(30)))
        #expect(j.isPaused(w.key(30)))
        j.resume(w.key(30))
        #expect(!j.isPaused(w.key(30)))
        // Spared: red no longer touches it; the next least needed is slowed instead.
        j.conduct(pressure: .critical, on: true, now: Self.t0 + Conductor.stepEvery)
        #expect(w.log.last == "slow 20,21")
        j.conduct(pressure: .critical, on: false, now: Self.t0 + 2 * Conductor.stepEvery)
        #expect(j.slowed.isEmpty)
        #expect(w.slowedNow.isEmpty)
    }

    /// A job the conductor paused stays paused when the order would let it run: red is answered in one place.
    @Test func aJobTheConductorPausedWaitsForCalmNotForRoom() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.add(w.key(10), now: Self.t0, reading: Self.room(8))
        j.add(w.key(20), now: Self.t0, reading: Self.room(8))
        j.add(w.key(30), now: Self.t0, reading: Self.room(8))
        #expect(j.order.isRunning(w.key(30)))
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        j.conduct(pressure: .critical, on: true, now: Self.t0 + Conductor.stepEvery)
        #expect(j.conductor.levels[w.key(30)] == .paused)
        _ = Self.look(&j, w, at: 31, Self.room(8))
        _ = Self.look(&j, w, at: 33, Self.room(8))
        // Still held, and the process itself still suspended (`isPaused` alone would read the look's old snapshot).
        #expect(j.held[w.key(30)] != nil)
        #expect(w.processes.first { $0.pid == 30 }?.isSuspended == true)
    }

    @Test func aJobSomeoneElseWokeLeavesTheOrderButNotBeforeThePauseSettles() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        j.add(w.key(20), now: Self.t0, reading: Self.room(1))
        // Resource Monitor resumes the root only; its helper stays suspended.
        let root = w.processes.firstIndex { $0.pid == 20 }!
        w.processes[root].isSuspended = false
        w.processes[root].isHeld = false
        _ = Self.look(&j, w, at: 2, Self.room(1))
        #expect(j.order.position(of: w.key(20)) == 1)  // 2 s: the pause may still be settling
        _ = Self.look(&j, w, at: WinJobs.pauseSettles, Self.room(1))
        #expect(j.order.position(of: w.key(20)) == nil)
        #expect(j.held.isEmpty)
        #expect(!w.anySuspended)  // the helper woken too
    }

    /// Laptop 2026-12-12 (T124): a Git Bash root Steinra suspended read 3 of 5 threads Suspended - the other two were
    /// blocked in waits when the suspension came and keep their old reason. Steinra took that for someone else's
    /// wake-up and let the job run again; a process still under a suspension keeps Steinra's pause.
    @Test func aPauseHoldsWhileSomeThreadsKeepTheirOldWaitReason() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        j.add(w.key(20), now: Self.t0, reading: Self.room(1))
        #expect(j.held[w.key(20)] != nil)
        let root = w.processes.firstIndex { $0.pid == 20 }!
        w.processes[root].isSuspended = false  // not every thread reads Suspended
        w.processes[root].isHeld = true        // but none can run and some still wait Suspended
        _ = Self.look(&j, w, at: WinJobs.pauseSettles + 2, Self.room(1))
        #expect(j.held[w.key(20)] != nil, "still Steinra's pause")
        #expect(j.order.position(of: w.key(20)) == 1)
    }

    @Test func threadStatesAsMeasuredOnAGitBashRoot() {
        // Waiting/Suspended x3 and two threads Waiting for other reasons (UserRequest 6, WrQueue 15): held, not all.
        let bash: [(state: UInt32, reason: UInt32)] = [(5, 5), (5, 5), (5, 5), (5, 6), (5, 15)]
        #expect(WinThreads.judge(bash) == (all: false, held: true))
        #expect(WinThreads.judge([(5, 5), (5, 5)]) == (all: true, held: true))
        #expect(WinThreads.judge([(5, 5), (2, 0)]) == (all: false, held: false), "a running thread: awake")
        #expect(WinThreads.judge([(5, 6), (5, 15)]) == (all: false, held: false), "idle, nothing suspended: awake")
        #expect(WinThreads.judge([]) == (all: false, held: false))
    }

    @Test func aJobsMembersLeaveOtherRowsAndSteinraOut() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        // The shell is no row: its tree holds the three commands' rows (left out) and Steinra (never).
        #expect(j.members(of: w.key(2)) == [w.key(2)])
        #expect(j.members(of: w.key(20)) == [w.key(20), w.key(21)])
        #expect(j.members(of: JobKey(pid: 20, started: Self.t0)).isEmpty)  // reused pid
    }

    /// A command another app started is the owner's to order: it neither joins nor is eased off by itself.
    @Test func anAppsCommandIsLeftToTheOwner() {
        let w = World([
            Self.p(1, 0, "C:\\Program Files\\Microsoft VS Code\\Code.exe", age: 9000),
            Self.p(2, 1, "C:\\WINDOWS\\System32\\cmd.exe", age: 8000),
            Self.p(10, 2, "C:\\tools\\node.exe", age: 3000),
            Self.p(11, 2, "C:\\tools\\tsc.exe", age: 60),
        ])
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(w.log.isEmpty)
    }

    /// T148 O2: a slowed job's own process ended while what it started still ran: its helper stayed slow for good, and
    /// no list named it any more.
    @Test func whatAnEndedSlowedJobLeavesBehindRunsAtFullSpeedAgain() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        for s in [0.0, 60] {  // newest slowed, then (30 gone) the next: the build and its helper
            if s > 0 { w.processes.removeAll { $0.pid == 30 } }
            _ = Self.look(&j, w, at: s, nil)
            j.conduct(pressure: .critical, on: true, now: Self.t0 + s)
        }
        #expect(w.slowedNow.contains(21) && j.isSlowed(w.key(20)), "set up: the build and its helper are slowed")
        w.processes.removeAll { $0.pid == 20 }
        _ = Self.look(&j, w, at: 62, nil)
        #expect(!w.slowedNow.contains(21), "\(w.log)")
        #expect(j.slowed.isEmpty && w.saved.slowed.isEmpty)
    }

    /// T148 O3 (measured on the Mac 2026-12-19: a child of a process in background mode starts at priority 4 and stays
    /// there after its parent is given back; Windows hands an idle priority class down the same way): what a slowed job
    /// starts meanwhile is sped up with it, up to the last moment before the conductor let go.
    @Test func whatASlowedJobStartsMeanwhileIsSpedUpWithIt() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(w.slowedNow == [30], "set up: the newest is slowed")
        func born(_ pid: Int32) { w.processes.append(Self.p(pid, 30, "C:\\tools\\helper.exe", age: 0)); w.slowedNow.insert(pid) }
        born(31)
        _ = Self.look(&j, w, at: 5, nil)
        #expect(w.saved.slowed.map(\.key.pid).sorted() == [30, 31], "a crash would give it back too")
        #expect(w.saved.slowed.allSatisfy { $0.priority == 0x20 }, "the job's own priority, not the one it was born with")
        born(32)  // after the last read, before the conductor lets go
        j.conduct(pressure: .normal, on: false, now: Self.t0 + 6)
        _ = Self.look(&j, w, at: 10, nil)
        #expect(w.slowedNow.isEmpty, "\(w.log)")
        let before = w.log.count
        _ = Self.look(&j, w, at: 15, nil)
        #expect(w.log.count == before, "given back once, not on every read")
    }

    /// T148 B3: a job the conductor slowed and paused, woken by somebody else, is out of the conductor's hands: awake at
    /// full speed, not awake and slow with nobody left to undo it.
    @Test func aJobSomeoneElseWokeIsNotLeftSlowed() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        j.conduct(pressure: .critical, on: true, now: Self.t0 + Conductor.stepEvery)
        #expect(j.conductor.levels[w.key(30)] == .paused && w.slowedNow == [30], "set up: slowed, then paused")
        _ = w.set([w.key(30)], suspended: false)
        _ = Self.look(&j, w, at: Conductor.stepEvery + WinJobs.pauseSettles, nil)
        #expect(!j.isPaused(w.key(30)) && !j.isSlowed(w.key(30)) && w.slowedNow.isEmpty, "\(w.log)")
    }

    /// T148 B2: the most needed job ends under red while the next one is slowed and paused: that one runs, at full speed.
    @Test func theJobLeftWhenTheMostNeededEndsRunsUnderRed() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        w.processes.removeAll { $0.pid == 30 }
        func conduct(_ s: TimeInterval) {
            _ = Self.look(&j, w, at: s, nil)
            j.conduct(pressure: .critical, on: true, now: Self.t0 + s)
        }
        conduct(0); conduct(30)
        #expect(j.isPaused(w.key(20)) && w.slowedNow == [20, 21], "set up")
        w.processes.removeAll { $0.pid == 10 || $0.pid == 11 }
        conduct(35)
        #expect(!w.anySuspended && w.slowedNow.isEmpty && j.held.isEmpty && j.slowed.isEmpty, "\(w.log)")
    }

    /// T148 S6: a job the conductor slowed stays in its hands when its row turns into one only the owner orders (an
    /// editor that, slowed, reads as merely open): let go, it ran at full speed, got busy and was slowed again every 30 s.
    @Test func aSlowedJobStaysTheConductorsWhateverItsRowTurnsInto() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(j.isSlowed(w.key(30)), "set up")
        var rows = w.rows(at: Self.t0)
        for i in rows.indices where rows[i].pid == 30 { rows[i].isOpenEditor = true }
        _ = j.observe(processes: w.processes, work: rows, readAt: Self.t0 + 5, reading: nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0 + 5)
        #expect(j.isSlowed(w.key(30)) && w.log == ["slow 30"], "\(w.log)")
    }

    /// T148 O7: calm gives back a job the order keeps waiting: it stays paused, for the order.
    @Test func calmDoesNotWakeAJobTheOrderKeepsWaiting() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        j.conduct(pressure: .critical, on: true, now: Self.t0 + 30)
        #expect(j.conductor.levels[w.key(30)] == .paused, "set up")
        j.add(w.key(10), now: Self.t0 + 31, reading: Self.room(1))
        j.add(w.key(30), now: Self.t0 + 31, reading: Self.room(1))
        #expect(!j.order.isRunning(w.key(30)), "no room: the order keeps it waiting")
        j.conduct(pressure: .normal, on: true, now: Self.t0 + 60)
        j.conduct(pressure: .normal, on: true, now: Self.t0 + 91)
        #expect(j.conductor.levels[w.key(30)] != .paused, "the conductor gave it back")
        #expect(w.processes.first { $0.pid == 30 }?.isSuspended == true && j.held[w.key(30)] != nil, "\(w.log)")
    }

    @Test func quitWakesEverythingAndLeavesAnEmptyList() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        j.add(w.key(20), now: Self.t0, reading: Self.room(1))
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(!w.saved.held.isEmpty)
        #expect(!w.saved.slowed.isEmpty)
        j.wakeAll()
        #expect(w.saved.held.isEmpty)
        #expect(w.saved.slowed.isEmpty)
        #expect(!w.anySuspended)
        #expect(w.slowedNow.isEmpty)
        #expect(!j.order.isOn)
        #expect(!j.conductor.isActing)
    }

    // MARK: - T174: a back-soon close keeps the owner's own pauses

    /// The order keeps #2 waiting, the owner paused the third himself (the conductor's pause: the next test).
    static func twoKindsOfHold() -> (World, WinJobs) {
        let w = laptop()
        var j = jobs(w)
        _ = look(&j, w, at: 0, room(1))
        j.pause(w.key(30), now: t0)
        j.add(w.key(10), now: t0, reading: room(1))
        j.add(w.key(20), now: t0, reading: room(1))
        return (w, j)
    }

    @Test func aBackSoonCloseKeepsOnlyTheJobsTheOwnerPausedHimself() {
        let (w, j0) = Self.twoKindsOfHold()
        var j = j0
        #expect(j.held[w.key(20)] != nil && j.order.position(of: w.key(20)) != nil, "set up: the order holds #2")
        let kept = j.wakeAll(keepingOwnerPauses: true)
        #expect(kept == [KeptPause(job: w.key(30), processes: [w.key(30)])])
        #expect(w.processes.first { $0.pid == 30 }?.isSuspended == true, "his pause stays")
        #expect(w.processes.filter { $0.pid != 30 }.allSatisfy { !$0.isSuspended }, "the order's wait is woken: \(w.log)")
        #expect(w.saved.held == [w.key(30)], "a crash before the next start still finds it to wake")
        #expect(w.saved.slowed.isEmpty)
        #expect(!j.order.isOn)
    }

    @Test func aJobTheConductorPausedIsWokenByABackSoonClose() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        j.conduct(pressure: .critical, on: true, now: Self.t0 + 30)
        #expect(j.conductor.levels[w.key(30)] == .paused, "set up")
        j.pause(w.key(20), now: Self.t0 + 31)
        #expect(j.wakeAll(keepingOwnerPauses: true).map(\.job) == [w.key(20)])
        #expect(w.processes.first { $0.pid == 30 }?.isSuspended == false)
        let ownersStillPaused = w.processes.filter { $0.pid == 20 || $0.pid == 21 }.allSatisfy { $0.isSuspended }
        #expect(ownersStillPaused)
    }

    @Test func theOwnersQuitWakesHisOwnPausesToo() {
        let (w, j0) = Self.twoKindsOfHold()
        var j = j0
        #expect(j.wakeAll().isEmpty)
        #expect(!w.anySuspended)
        #expect(w.saved.held.isEmpty)
    }

    @Test func theNextStartTakesUpOnlyPausesHeldJsonStillListsWhole() {
        let a = JobKey(pid: 1, started: Self.t0), b = JobKey(pid: 2, started: Self.t0)
        let c = JobKey(pid: 3, started: Self.t0), d = JobKey(pid: 4, started: Self.t0), e = JobKey(pid: 5, started: Self.t0)
        let whole = KeptPause(job: a, processes: [a, b]), broken = KeptPause(job: c, processes: [c, e])
        let r = KeptPause.recovery(held: [a, b, c, d], kept: [whole, broken, KeptPause(job: d, processes: [])])
        #expect(r.adopt == [whole])
        #expect(r.wake == [c, d, e], "each once, held first")
        // A crash or End task writes no kept.json: everything is woken, as before T174.
        let crash = KeptPause.recovery(held: [a, b], kept: [])
        #expect(crash.adopt.isEmpty && crash.wake == [a, b])
        // kept.json without held.json (a close cut between the two writes is the other order): nothing taken up.
        #expect(KeptPause.recovery(held: [], kept: [whole]).adopt.isEmpty)
        // Not taken up is woken, though only kept.json names it: the file is already emptied (2026-12-20).
        #expect(KeptPause.recovery(held: [], kept: [whole]).wake == [a, b])
        #expect(KeptPause.recovery(held: [a], kept: [whole]).wake == [a, b])
        // The job ended while no Steinra ran: what it left paused under it is woken, never taken up.
        let ended = KeptPause.recovery(held: [a, b, c], kept: [whole], alive: { $0 != a })
        #expect(ended.adopt.isEmpty && ended.wake == [a, b, c])
    }

    /// The Mac's half (T191): a Terminal tab's shells are stopped with the job and outlast the close with it.
    @Test func aTabsShellsAreKeptWithTheOwnersPauseOrWokenWithIt() {
        let job = JobKey(pid: 10, started: Self.t0), shell = JobKey(pid: 9, started: Self.t0)
        let queued = JobKey(pid: 20, started: Self.t0), eased = JobKey(pid: 30, started: Self.t0)
        var order = RunOrder()
        order.add(queued, name: "queued", gpu: false, present: [queued])
        let kept = KeptPause.owners(held: [job: [job], queued: [queued]], shells: [job: [shell]], order: order, conductor: Conductor())
        #expect(kept == [KeptPause(job: job, processes: [job], shells: [shell])], "the order's waiting job is not his pause")
        #expect(KeptPause.recovery(held: [job, shell, eased], kept: kept).adopt == kept)
        #expect(KeptPause.recovery(held: [job, shell, eased], kept: kept).wake == [eased])
        let torn = KeptPause.recovery(held: [job], kept: kept)
        #expect(torn.adopt.isEmpty && torn.wake == [job, shell], "a job whose shell is not listed is woken with it, or its tab stays frozen")
    }

    @Test func aTakenUpPauseIsTheOwnersAgainAndHisResumeWakesIt() {
        let w = Self.laptop()
        _ = w.set([w.key(30)], suspended: true)
        var j = Self.jobs(w)
        j.adopt([KeptPause(job: w.key(30), processes: [w.key(30)])], at: Self.t0)
        #expect(w.saved.held == [w.key(30)], "held.json lists it again: a crash from now on wakes it")
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.add(w.key(10), now: Self.t0, reading: Self.room(8))
        _ = Self.look(&j, w, at: 20, Self.room(8))
        #expect(j.isPaused(w.key(30)))
        #expect(j.order.position(of: w.key(30)) == nil)
        #expect(j.ownerPauses.map(\.job) == [w.key(30)], "a second back-soon close keeps it again")
        j.resume(w.key(30))
        #expect(w.processes.first { $0.pid == 30 }?.isSuspended == false)
        #expect(j.held.isEmpty)
    }

    @Test func aTakenUpPauseSomethingElseWokeLeavesTheListAfterSettling() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        j.adopt([KeptPause(job: w.key(30), processes: [w.key(30)])], at: Self.t0)
        _ = Self.look(&j, w, at: 1, Self.room(8))
        #expect(j.held[w.key(30)] != nil, "inside the settling time")
        _ = Self.look(&j, w, at: WinJobs.pauseSettles + 1, Self.room(8))
        #expect(j.held.isEmpty)
        #expect(w.saved.held.isEmpty)
    }
}
