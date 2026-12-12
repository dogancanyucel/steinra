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
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: 15))
        #expect(Self.look(&j, w, at: 2, Self.room(1)) == 0)
        #expect(j.order.joinsAt(w.key(40)) != nil)
        #expect(Self.look(&j, w, at: 12, Self.room(1)) == 1)
        #expect(j.order.entries.map(\.key.pid) == [10, 40])
        #expect(j.isPaused(w.key(40)))
    }

    @Test func leaveRunningKeepsANewJobOutOfTheOrder() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: 15))
        _ = Self.look(&j, w, at: 2, Self.room(1))
        j.leaveRunning(w.key(40))
        _ = Self.look(&j, w, at: 20, Self.room(1))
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

    @Test func moveAndTakeOut() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(1))
        j.add(w.key(10), now: Self.t0, reading: Self.room(1))
        j.add(w.key(20), now: Self.t0, reading: Self.room(1))
        j.move(w.key(20), by: -1, now: Self.t0, reading: Self.room(1))
        #expect(j.order.entries.map(\.key.pid) == [20, 10])
        #expect(j.held.keys.map(\.pid) == [10])
        j.remove(w.key(10))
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

    /// T116 (the Mac's T94): heat at `Heat.hotAt` eases off the least needed job as red memory does, with memory
    /// normal; between the lines nothing changes; under `Heat.coolBelow` calm undoes it.
    @Test func heatEasesOffTheLeastNeededAndCoolUndoesIt() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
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
}
