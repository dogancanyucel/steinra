import Foundation
import Testing
@testable import PulseCore

/// My jobs on Windows, part 3 (T51): the Mac's run order and conductor on Windows' rows, driven through fake hands that
/// suspend and slow processes in a made-up process list, so every case runs without touching a real program.
@Suite struct WinJobsTests {
    static let t0 = Date(timeIntervalSince1970: 1_000_000)
    static let gb: UInt64 = 1 << 30
    static let bash = "C:\\Program Files\\Git\\usr\\bin\\bash.exe"

    /// The laptop's room: 16 GB, `free` available; half a GB is under the 1 GB margin (T340), 6 and 8 are room.
    static func room(_ free: Double, _ pressure: PressureLevel = .normal, gpu: Double = 5) -> GateReading {
        GateReading(availableRAM: UInt64(free * Double(gb)), pressure: pressure, gpuBusy: gpu, totalRAM: 16 * gb)
    }

    /// A made-up laptop: processes, and hands that act on them as Windows would.
    final class World {
        var processes: [WinProcess]
        var log: [String] = []
        var saved: (held: [JobKey], slowed: [SlowedProcess]) = ([], [])
        var slowedNow: Set<Int32> = []
        /// Each process's priority class where a test sets one (normal otherwise): what slow records, unslow gives back.
        var classes: [Int32: UInt32] = [:]
        /// Windows counts: two suspensions need two wakes (measured 2026-12-22).
        var suspensions: [Int32: Int] = [:]
        var canSave = true
        var saves = 0
        /// What a dead Steinra's slowed.json says, unread so far: handed over by the first save that goes through, as the app's own does.
        var old: [SlowedProcess] = []
        /// Each process's working folder, where a test needs one.
        var folders: [Int32: String] = [:]
        /// What a test does right as a hand acts.
        var onAct: () -> Void = {}
        init(_ processes: [WinProcess]) { self.processes = processes }

        var anySuspended: Bool { processes.contains { $0.isSuspended } }

        func key(_ pid: Int32) -> JobKey { JobKey(pid: pid, started: processes.first { $0.pid == pid }?.started) }

        func set(_ keys: [JobKey], suspended: Bool) -> [JobKey] {
            var done: [JobKey] = []
            for k in keys {
                guard let i = processes.firstIndex(where: { JobKey(pid: $0.pid, started: $0.started) == k }) else { continue }
                suspensions[k.pid] = max(0, (suspensions[k.pid] ?? 0) + (suspended ? 1 : -1))
                processes[i].isSuspended = suspensions[k.pid] != 0
                processes[i].isHeld = processes[i].isSuspended
                done.append(k)
            }
            return done
        }

        var hands: JobHands {
            JobHands(
                pause: { [unowned self] keys in
                    self.onAct()
                    let done = self.set(keys, suspended: true)
                    self.log.append("pause " + done.map { "\($0.pid)" }.joined(separator: ","))
                    return done
                },
                resume: { [unowned self] keys in
                    let done = self.set(keys, suspended: false)
                    if !done.isEmpty { self.log.append("resume " + done.map { "\($0.pid)" }.joined(separator: ",")) }
                },
                slow: { [unowned self] keys in
                    self.onAct()
                    self.log.append("slow " + keys.map { "\($0.pid)" }.joined(separator: ","))
                    keys.forEach { self.slowedNow.insert($0.pid) }
                    return keys.map { SlowedProcess(key: $0, priority: self.classes[$0.pid] ?? 0x20) }
                },
                unslow: { [unowned self] list in
                    if !list.isEmpty { self.log.append("unslow " + list.map { "\($0.key.pid)" }.joined(separator: ",")) }
                    list.forEach { self.slowedNow.remove($0.key.pid); self.classes[$0.key.pid] = $0.priority }
                },
                save: { [unowned self] held, slowed in
                    self.saves += 1
                    guard self.canSave else { return false }
                    for one in self.old where !slowed.contains(where: { $0.key == one.key }) {
                        self.slowedNow.remove(one.key.pid)
                        self.classes[one.key.pid] = one.priority
                    }
                    self.old = []
                    self.saved = (held, slowed)
                    return true
                },
                free: { [unowned self] list in
                    let idle = list.filter { self.slowedNow.contains($0.key.pid) }
                    if !idle.isEmpty { self.log.append("free " + idle.map { "\($0.key.pid)" }.joined(separator: ",")) }
                    idle.forEach { self.slowedNow.remove($0.key.pid) }
                },
                look: { [unowned self] in self.processes },
                idle: { [unowned self] keys in keys.filter { self.slowedNow.contains($0.pid) } },
                folder: { [unowned self] pid in self.folders[pid] })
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

    /// Every job still runs: the start's recovery where no test ends one.
    static func running(_: JobKey) -> Bool { true }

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
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        #expect(j.add(w.key(20), now: Self.t0, reading: Self.room(0.5)) == 2)
        // Half a GB available is under what stays free for the owner (`Gate.margin`): #2 waits, paused with its helper.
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
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: -1))
        #expect(Self.look(&j, w, at: 12, Self.room(0.5)) == 0)
        #expect(j.order.joinsAt(w.key(40)) != nil)
        #expect(Self.look(&j, w, at: 22, Self.room(0.5)) == 1)
        #expect(j.order.entries.map(\.key.pid) == [10, 40])
        #expect(j.isPaused(w.key(40)))
    }

    /// T313 (the Mac's fault report of 2026-12-25): the same late job under a Claude Code session joins and runs on: its agent waits for it in the foreground, and a
    /// process that stands still reads there as one that hangs. From a terminal tab it waits as above.
    @Test func anAgentsCommandThatJoinedTheOrderByItselfRunsOn() {
        let w = World(Self.laptop().processes + [Self.p(3, 0, "C:\\Users\\me\\.local\\bin\\claude.exe", age: 9000), Self.p(4, 3, Self.bash, age: 8000)])
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        w.processes.append(Self.p(40, 4, "C:\\tools\\late.exe", age: -1))
        #expect(w.rows(at: Self.t0 + 12).first { $0.pid == 40 }?.session == 3, "set up: the session's own")
        #expect(Self.look(&j, w, at: 12, Self.room(0.5)) == 0)
        #expect(Self.look(&j, w, at: 22, Self.room(0.5)) == 1)
        #expect(j.order.entries.map(\.key.pid) == [10, 40])
        #expect(!j.isPaused(w.key(40)) && w.processes.first { $0.pid == 40 }?.isSuspended == false, "\(w.log)")
    }

    /// T243 (the Mac's T235, T240): an agent that had joined the order by itself, before anybody could tell, stood still with it in the middle of the talk.
    @Test func anAgentThatJoinedTheOrderByItselfLeavesItAwake() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: -1))
        _ = Self.look(&j, w, at: 12, Self.room(0.5))
        _ = Self.look(&j, w, at: 22, Self.room(0.5))
        #expect(j.order.entries.map(\.key.pid) == [10, 20, 40] && j.isPaused(w.key(40)), "set up: it joined and waits")
        let now = Self.t0 + 24, rows = w.rows(at: now).map { r in var r = r; r.isTalk = [20, 40].contains(r.pid); return r }
        _ = j.observe(processes: w.processes, work: rows, readAt: now, reading: Self.room(0.5))
        // Of the process itself: the list this look was given still shows it as it stood.
        #expect(j.order.entries.map(\.key.pid) == [10, 20] && j.held[w.key(40)] == nil && w.processes.first { $0.pid == 40 }?.isSuspended == false, "\(w.log)")
        #expect(j.held[w.key(20)] != nil, "one he put there himself stays")
    }

    /// The conductor had eased it off by then: at its own speed again, and eased off like any once it is a job again.
    @Test func theConductorGivesATalkBackAndTakesItAgainLater() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        guard let eased = j.slowed.keys.first else { Issue.record("set up: red memory slowed none"); return }
        func observe(talks: Bool, at s: TimeInterval) {
            let now = Self.t0 + s, rows = w.rows(at: now).map { r in var r = r; r.isTalk = talks && r.key == eased; return r }
            _ = j.observe(processes: w.processes, work: rows, readAt: now, reading: Self.room(8))
            j.conduct(pressure: .critical, on: true, now: now)
        }
        observe(talks: true, at: 40)
        #expect(!j.isSlowed(eased) && !j.isPaused(eased) && j.conductor.levels[eased] == nil)
        for n in 1...8 { observe(talks: false, at: 40 + Double(n) * 40) }
        #expect(j.conductor.levels[eased] != nil, "not spared for its whole life")
    }

    /// T286: a full laptop rests between its two lines. A job red memory paused stays so there: awake 30 s later, its memory would strain the laptop again, and it would be
    /// paused again. One it only slowed gets its speed back as after any calm, and the paused one goes on once there is room.
    @Test func fullMemoryKeepsAPausedJobAndGivesASlowedOneItsSpeed() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        func look(_ seconds: [Double], _ pressure: PressureLevel, full: Bool = false) {
            for s in seconds {
                _ = Self.look(&j, w, at: s, nil)
                j.conduct(pressure: pressure, on: true, isFull: full, now: Self.t0 + s)
            }
        }
        look([0, 30, 60], .critical)
        #expect(j.conductor.levels == [w.key(30): .paused, w.key(20): .slowed], "set up: \(w.log)")
        look(Array(stride(from: 62, through: 600, by: 2)), .normal, full: true)
        #expect(j.conductor.levels == [w.key(30): .paused], "\(w.log)")
        #expect(j.isPaused(w.key(30)) && !j.isSlowed(w.key(20)))
        look(Array(stride(from: 602, through: 630, by: 2)), .normal)
        #expect(j.isPaused(w.key(30)), "the calm has not lasted yet")
        look([632, 634], .normal)
        #expect(!j.isPaused(w.key(30)) && j.isSlowed(w.key(30)), "\(w.log)")
        look([664], .critical)
        look([694], .critical, full: true)
        #expect(j.conductor.levels == [w.key(30): .paused, w.key(20): .slowed], "red comes before full: \(w.log)")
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

    /// T229: "2m so far" is what a job has worked: every second it stood paused by Steinra is taken off, in as many pauses as there were.
    @Test func whatAJobStoodPausedIsCounted() {
        let w = Self.laptop(), key = w.key(20)
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        #expect(j.pausedSeconds(key) == 0)
        j.pause(key, now: Self.t0 + 3)
        for s in [3.0, 5, 7] { _ = Self.look(&j, w, at: s, nil) }
        #expect(j.pausedSeconds(key) == 4, "from its pause, not from the read before it")
        j.resume(key)
        _ = Self.look(&j, w, at: 100, nil)
        #expect(j.pausedSeconds(key) == 4, "it works again")
        j.pause(key, now: Self.t0 + 100)
        _ = Self.look(&j, w, at: 110, nil)
        #expect(j.pausedSeconds(key) == 14 && j.pausedSeconds(w.key(30)) == 0)
        w.processes.removeAll { $0.pid == 20 }
        _ = Self.look(&j, w, at: 112, nil)
        #expect(j.pausedSeconds(key) == 0)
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

    static let steinraRun = "C:\\Users\\me\\.local\\bin\\steinra.exe"

    /// T205: a script slowed under red memory starts a gate job: client and job are born slow, no row of the script reaches them, and they
    /// stayed so for their whole life.
    @Test func aGateJobStartedByASlowedScriptIsNotSlow() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(j.isSlowed(w.key(30)) && w.slowedNow == [30], "\(w.log)")
        w.processes += [Self.p(31, 30, Self.steinraRun, age: -1), Self.p(32, 31, "C:\\tools\\blender.exe", age: -2)]
        w.slowedNow.formUnion([31, 32])
        _ = Self.look(&j, w, at: 4, nil)
        #expect(w.slowedNow == [30] && w.log.last == "free 31,32", "\(w.log)")
        // One born between the last look and the give-back.
        w.processes += [Self.p(33, 30, Self.steinraRun, age: -5)]
        w.slowedNow.insert(33)
        j.conduct(pressure: .normal, on: false, now: Self.t0 + 6)
        #expect(j.isActing, "what it started since the last read is still slow")
        _ = Self.look(&j, w, at: 8, nil)
        #expect(w.slowedNow.isEmpty && !j.isActing, "\(w.log)")
    }

    /// T205: the quit gives back what a slowed job started since the last read; nobody is left to do it later.
    @Test func theQuitFreesWhatASlowedJobJustStarted() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        w.processes += [Self.p(31, 30, "C:\\tools\\link.exe", age: -1)]
        w.slowedNow.insert(31)
        j.wakeAll()
        #expect(w.slowedNow.isEmpty, "\(w.log)")
        // A crash: the next start knows only the list of the last read.
        let heirs = WinJobs.heirs(of: [SlowedProcess(key: w.key(30), priority: 0x20)], in: w.processes, ownPID: 99)
        #expect(heirs == [SlowedProcess(key: w.key(31), priority: 0x20)])
        #expect(WinJobs.heirs(of: [SlowedProcess(key: JobKey(pid: 30, started: Self.t0), priority: 0x20)], in: w.processes, ownPID: 99).isEmpty, "a reused pid")
    }

    /// T205: written down before it is done. A Steinra that ended between the two left the job frozen and on no list.
    @Test func whatIsAboutToBePausedIsWrittenDownFirst() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        var seen: [Set<Int32>] = []
        w.onAct = { [unowned w] in seen.append(Set(w.saved.held.map(\.pid) + w.saved.slowed.map(\.key.pid))) }
        j.pause(w.key(20), now: Self.t0)
        #expect(seen == [[20, 21]])
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(seen.last == [20, 21, 30], "\(seen)")
    }

    /// T205: while the list cannot be written nothing is slowed or paused by itself; his own Pause is, and is written as soon as it can be.
    @Test func nothingIsHeldByItselfThatCannotBeWrittenDown() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        w.canSave = false
        for s in stride(from: 0.0, through: 120, by: 5) { j.conduct(pressure: .critical, on: true, now: Self.t0 + s) }
        #expect(w.log.isEmpty && !w.anySuspended && w.slowedNow.isEmpty, "\(w.log)")
        #expect(j.pause(w.key(20), now: Self.t0 + 121) && w.saved.held.isEmpty && j.needsReading(at: Self.t0 + 121))
        w.canSave = true
        _ = Self.look(&j, w, at: 123, nil)
        #expect(Set(w.saved.held.map(\.pid)) == [20, 21])
    }

    /// T223, F2-3: a step whose list could not be written for a moment spared its job from the conductor for good, and the next one was eased off for it.
    @Test func aStepThatCouldNotBeWrittenDownIsAskedAgain() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        func red(_ s: TimeInterval) { j.conduct(pressure: .critical, on: true, now: Self.t0 + s) }
        w.canSave = false
        for s in stride(from: 0.0, through: 6, by: 2) { red(s) }
        #expect(w.log.isEmpty && j.conductor.spared.isEmpty && j.conductor.levels.isEmpty, "\(w.log)")
        w.canSave = true
        _ = Self.look(&j, w, at: 8, nil)
        red(8)
        #expect(w.log == ["slow 30"], "the least needed job comes first still: \(w.log)")
        // The pause: the slowing stands meanwhile.
        w.canSave = false
        for s in stride(from: 38.0, through: 42, by: 2) { red(s) }
        #expect(w.log == ["slow 30"] && w.slowedNow == [30] && j.conductor.levels[w.key(30)] == .slowed, "\(w.log)")
        w.canSave = true
        _ = Self.look(&j, w, at: 44, nil)
        red(44)
        #expect(w.log == ["slow 30", "pause 30"], "\(w.log)")
    }

    /// T223, F2-1: a list the start could not read waits for a save, and nothing made one come: the job a dead Steinra had paused stood still for good.
    @Test func aListTheStartCouldNotReadIsAskedAgain() {
        let w = Self.laptop()
        var j = Self.jobs(w), saves = 0
        #expect(!j.needsReading(at: Self.t0))
        w.canSave = false
        j.listsUnread()
        for s in [0.0, 2, 4] {
            #expect(j.needsReading(at: Self.t0 + s), "the timer reads nothing, so nothing is saved")
            _ = Self.look(&j, w, at: s, nil)
            saves += 1
        }
        w.canSave = true
        _ = Self.look(&j, w, at: 6, nil)
        #expect(!j.needsReading(at: Self.t0 + 6) && saves == 3)
    }

    /// T223: a list whose rights are broken cost a read of every process each two seconds, and no update of Steinra was ever installed again.
    @Test func aListThatNeverReadsIsAskedLessAndLess() {
        let w = Self.laptop()
        var j = Self.jobs(w), looks = 0
        w.canSave = false
        j.listsUnread()
        #expect(!j.isActing, "the next Steinra reads it at its start as this one did")
        for s in stride(from: 0.0, to: 7300, by: 2) where j.needsReading(at: Self.t0 + s) {
            looks += 1
            _ = Self.look(&j, w, at: s, nil)
        }
        // His open page reads every two seconds all the same, and that is no reason to try again.
        _ = Self.look(&j, w, at: 7300, nil)
        #expect(looks == 30 + 60 + 1 && w.saves == looks, "\(looks) looks, \(w.saves) tries")
        // Read at last: written once, and asked at every look should it fail anew.
        w.canSave = true
        _ = Self.look(&j, w, at: 11_000, nil)
        #expect(!j.needsReading(at: Self.t0 + 20_000))
        w.canSave = false
        j.listsUnread()
        #expect([0.0, 2, 4].allSatisfy { j.needsReading(at: Self.t0 + 20_000 + $0) })
    }

    /// T223: with a project first and memory red, a list that could not be written was tried anew for every job of every look, half a second of the window each.
    @Test func aListThatCannotBeWrittenCostsOneTryALook() {
        let w = Self.laptop()
        w.folders = WinFirstProjectTests.folders
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: -2, nil)
        j.putFirst(FirstProject(folder: WinFirstProjectTests.a, now: Self.t0))
        w.canSave = false
        j.listsUnread()
        w.saves = 0
        // The order's second job is to wait, the conductor to ease one off, the first project's work to slow the others.
        for pid in [10, 20] as [Int32] { _ = j.add(w.key(pid), now: Self.t0, reading: nil) }
        #expect(w.saves == 0 && j.order.entries.count == 2, "the setup")
        _ = Self.look(&j, w, at: 0, nil)
        #expect(w.saves == 1 && j.held.isEmpty, "the read's own try, none for the one that waits")
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        j.yieldToFirst(gateWork: true, gateFolders: [:], now: Self.t0)
        #expect(w.saves == 1 && w.log.isEmpty && j.conductor.levels.isEmpty && j.conductor.spared.isEmpty && j.behindFirst.isEmpty && j.held.isEmpty, "\(w.saves): \(w.log)")
    }

    /// T223, F2-2: a program of a nested gate job whose chain to it broke was nobody's: Pause and Stop on that job left it running.
    @Test func aNestedJobKeepsItsOwnBrokenChains() {
        let w = World([Self.p(700, 1, Self.steinraRun), Self.p(701, 700, Self.bash), Self.p(801, 701, Self.steinraRun), Self.p(802, 801, Self.bash),
                       Self.p(905, 903, "C:\\tools\\cc1.exe"), Self.p(906, 904, WinWorkTests.blender)])
        var j = Self.jobs(w)
        j.gateMembers = [701: [701, 801, 802, 905, 906], 802: [802, 906]]
        let rows = [701, 802].map { WorkItem(kind: .command, name: "x", detail: "", cpuPercent: 1, bytes: 0, started: Date(timeIntervalSince1970: w.key($0).started), pid: $0, viaGate: true) }
        j.observe(processes: w.processes, work: rows, readAt: Self.t0, reading: nil)
        #expect(j.members(of: w.key(802)).map(\.pid) == [802, 906])
        #expect(j.members(of: w.key(701)).map(\.pid) == [701, 905], "the inner job's are its own")
    }

    /// T205: a session paused with a build under 10 s old in it. The build gets its row, is resumed, and paused by itself: the session's
    /// Resume leaves it paused.
    @Test func aProcessIsOnOnePauseOnly() {
        let code = "C:\\Users\\me\\.local\\bin\\claude.exe"
        let w = World([Self.p(40, 1, code, age: 900), Self.p(41, 40, Self.bash, age: 20), Self.p(42, 41, "C:\\tools\\build.exe", age: 5)])
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        #expect(j.pause(w.key(40), now: Self.t0) && w.processes.allSatisfy(\.isSuspended))
        _ = Self.look(&j, w, at: 8, nil)
        #expect(j.work.contains { $0.pid == 42 } && j.isPaused(w.key(42)))
        j.resume(w.key(42))
        #expect(!w.processes[2].isSuspended)
        _ = Self.look(&j, w, at: 10, nil)
        j.pause(w.key(42), now: Self.t0 + 10)
        j.resume(w.key(40))
        #expect(!w.processes[0].isSuspended && w.processes[2].isSuspended, "\(w.log)")
        // Taken over while it still stands: one suspension in all, so one wake is enough.
        j.resume(w.key(42))
        j.pause(w.key(40), now: Self.t0 + 11)
        #expect(!w.processes[2].isSuspended, "it has its own row now")
    }

    /// T205: a measuring copy beside his Steinra acts on nothing.
    @Test func aMeasuringCopysHandsTouchNothing() {
        let w = Self.laptop()
        var j = WinJobs(ownPID: 99, hands: .none)
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        #expect(!j.pause(w.key(20), now: Self.t0) && j.held.isEmpty && !w.anySuspended)
    }

    /// T205: Windows counts suspensions. The order put its own on top of a foreign one and took one off when the job's turn came: it said
    /// the job ran, and it stood still.
    @Test func theOrderWakesAJobPausedFromOutside() {
        for free in [8, 0.5] {
            let w = Self.laptop()
            var j = Self.jobs(w)
            _ = w.set([w.key(20), w.key(21)], suspended: true)  // Resource Monitor's pause: not Steinra's
            _ = Self.look(&j, w, at: 0, Self.room(8))
            j.add(w.key(20), now: Self.t0, reading: Self.room(8))
            #expect(w.log == ["resume 20,21"] && !w.anySuspended, "the first runs: \(w.log)")
            _ = w.set([w.key(30)], suspended: true)
            _ = Self.look(&j, w, at: 2, Self.room(free))
            w.log = []
            j.add(w.key(30), now: Self.t0 + 2, reading: Self.room(free))
            // Without room it waits by Steinra's own suspension alone: one wake is enough later.
            #expect(w.log.first == "resume 30" && w.log.dropFirst().allSatisfy { $0 == "pause 30" }, "\(w.log)")
            #expect(j.held[w.key(30)] != nil || !w.anySuspended)
        }
    }

    @Test func leaveRunningKeepsANewJobOutOfTheOrder() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        w.processes.append(Self.p(40, 2, "C:\\tools\\late.exe", age: -1))
        _ = Self.look(&j, w, at: 12, Self.room(0.5))
        j.leaveRunning(w.key(40))
        _ = Self.look(&j, w, at: 30, Self.room(0.5))
        #expect(j.order.entries.map(\.key.pid) == [10])
        #expect(!j.isPaused(w.key(40)))
    }

    @Test func anEndedFirstLetsTheNextRunAndResumeAllWakesEverything() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(30), now: Self.t0, reading: Self.room(0.5))
        #expect(Set(j.held.keys) == [w.key(20), w.key(30)])
        w.processes.removeAll { $0.pid == 10 || $0.pid == 11 }
        _ = Self.look(&j, w, at: 2, Self.room(0.5))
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
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
        j.move(w.key(20), by: -1, now: Self.t0, reading: Self.room(0.5))
        #expect(j.order.entries.map(\.key.pid) == [20, 10])
        // The new #1 runs at once and what it displaced stands still behind it (owner, 2026-12-24, T290), then for nothing once it is out of the order.
        #expect(j.held.keys.map(\.pid) == [10] && !j.isPaused(w.key(20)))
        j.remove(w.key(10))
        _ = Self.look(&j, w, at: 2, Self.room(0.5))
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

    /// T285: the rows' memory reaches the conductor. The oldest and the newest hold next to nothing: the one between them, the only one at work, runs on.
    @Test func redMemoryLeavesTheOneJobThatHoldsItRunningBesideSmallOlderOnes() {
        func red(_ holds: [Int32: UInt64], only: ((JobKey) -> Bool)? = nil) -> [String] {
            let w = Self.laptop()
            var j = Self.jobs(w)
            j.only = only
            for s in [0, Conductor.stepEvery] {
                let now = Self.t0 + s, rows = w.rows(at: now).map { r in var r = r; r.bytes = holds[r.pid] ?? 0; return r }
                #expect(Set(rows.filter(\.joinsOrder).map(\.pid)) == [10, 20, 30], "set up")
                _ = j.observe(processes: w.processes, work: rows, readAt: now, reading: nil)
                j.conduct(pressure: .critical, on: true, now: now)
            }
            return w.log
        }
        let small: [Int32: UInt64] = [10: 85 << 20, 20: 6 * Self.gb, 30: 20 << 20]
        #expect(red(small) == [])
        #expect(red([10: 2 * Self.gb, 20: 6 * Self.gb, 30: 20 << 20]) == ["slow 20,21", "pause 20,21"], "an older one that holds memory stays the most needed")
        #expect(red([20: 6 * Self.gb]) == ["slow 30", "pause 30"], "what was not read counts")
        #expect(red(small, only: { _ in true }) == ["slow 30", "pause 30"], "a check's own small jobs count")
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
        #expect(w.log.last == "unslow 21")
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

    /// W1 (T192 scan): a job started while game mode was on took below-normal from the process game mode lowered; the
    /// conductor slowed it and recorded below-normal as its own, so the give-back after game mode left it below-normal
    /// for good. Game mode's end records normal for it and for a process game mode lowered; a below-normal recorded for a
    /// process from before game mode, not lowered by it, stays.
    @Test func gameModeEndGivesAnInheritedClassBackAsNormal() {
        let step = Conductor.stepEvery
        func given(started: TimeInterval, lowered: Bool) -> UInt32? {
            let w = Self.laptop()
            w.classes[30] = 0x4000  // test.exe started 60 s before t0
            var j = Self.jobs(w)
            _ = Self.look(&j, w, at: 0, nil)
            j.conduct(pressure: .critical, on: true, gameMode: true, now: Self.t0)
            #expect(w.log == ["slow 30"], "set up: the newest is slowed under game mode")
            j.gameModeEnded(lowered: lowered ? [w.key(30)] : [], since: Self.t0.addingTimeInterval(-started))
            #expect(w.saved.slowed.map(\.key.pid) == [30], "a crash would give it back too")
            let afterCrash = w.saved.slowed.first?.priority
            for n in 1...8 { j.conduct(pressure: .normal, on: true, gameMode: false, now: Self.t0 + Double(n) * step) }
            #expect(!j.isSlowed(w.key(30)) && w.slowedNow.isEmpty, "\(w.log)")
            #expect(afterCrash == w.classes[30], "a crash restart gives back the class calm gives back")
            return w.classes[30]
        }
        #expect(given(started: 120, lowered: false) == 0x20, "started while game mode was on")
        #expect(given(started: 30, lowered: true) == 0x20, "lowered by game mode, which lowers only normal ones")
        #expect(given(started: 30, lowered: false) == 0x4000, "below-normal before game mode, its own")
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
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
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
        j.add(w.key(10), now: Self.t0 + 31, reading: Self.room(0.5))
        j.add(w.key(30), now: Self.t0 + 31, reading: Self.room(0.5))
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
        #expect(w.slowedNow == [20], "only the one that ended: \(w.log)")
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
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
        // Resource Monitor resumes the root only; its helper stays suspended.
        let root = w.processes.firstIndex { $0.pid == 20 }!
        w.processes[root].isSuspended = false
        w.processes[root].isHeld = false
        _ = Self.look(&j, w, at: 2, Self.room(0.5))
        #expect(j.order.position(of: w.key(20)) == 1)  // 2 s: the pause may still be settling
        _ = Self.look(&j, w, at: WinJobs.pauseSettles, Self.room(0.5))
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
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
        #expect(j.held[w.key(20)] != nil)
        let root = w.processes.firstIndex { $0.pid == 20 }!
        w.processes[root].isSuspended = false  // not every thread reads Suspended
        w.processes[root].isHeld = true        // but none can run and some still wait Suspended
        _ = Self.look(&j, w, at: WinJobs.pauseSettles + 2, Self.room(0.5))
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

    /// T192 W2: Stop's questions stay open; what it ends is read after them. A child started meanwhile is ended too, and a
    /// root that ended meanwhile still leaves its living children (and what they started) to end; another row's job, a
    /// pid a newer process took and Steinra never.
    @Test func stopEndsWhatTheJobStartedWhileItsQuestionsWereOpen() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        let before = j.members(of: w.key(20))
        #expect(before == [w.key(20), w.key(21)])
        // While the questions are open: the root starts a child, the helper starts one.
        w.processes += [Self.p(22, 20, "C:\\tools\\link.exe", age: -5), Self.p(23, 21, "C:\\tools\\cc.exe", age: -6)]
        _ = Self.look(&j, w, at: 8, nil)
        #expect(Set(j.stopMembers(of: w.key(20), before: before)) == Set([20, 21, 22, 23].map(w.key)))
        // The root ends before the last answer: its helper and what the helper started are still the job's.
        w.processes.removeAll { $0.pid == 20 || $0.pid == 22 }
        _ = Self.look(&j, w, at: 9, nil)
        let left = j.stopMembers(of: w.key(20), before: before)
        #expect(left == [w.key(21), w.key(23)], "parents first: ended reversed, leaves go first")
        // The helper's pid taken by a newer process: not the job's.
        w.processes.removeAll { $0.pid == 21 || $0.pid == 23 }
        w.processes.append(Self.p(21, 2, "C:\\tools\\other.exe", age: -9))
        _ = Self.look(&j, w, at: 10, nil)
        #expect(j.stopMembers(of: before[0], before: before).isEmpty)
        // Other rows' jobs (10, 20 and their helpers) and Steinra (99) are never reached through a shell in `before`.
        let fresh = Self.laptop()
        var k = Self.jobs(fresh)
        _ = Self.look(&k, fresh, at: 0, nil)
        #expect(Set(k.stopMembers(of: fresh.key(30), before: [fresh.key(2)])) == Set([fresh.key(30), fresh.key(2)]))
    }

    /// T229: he stops a chat while a script it started three seconds ago has no row yet. By his answer it has one, with a Stop of its own, so it runs on, and all it started
    /// with it; also when the chat ended by itself meanwhile, of which only its shell is left then.
    @Test func aChatsStopLeavesWhatHasARowOfItsOwnByNow() {
        let w = World([Self.p(40, 0, "C:\\Users\\me\\AppData\\Local\\claude-code\\2.1\\claude.exe", age: 900), Self.p(41, 40, Self.bash, age: 100),
                       Self.p(42, 41, "C:\\Python\\python.exe", age: 3), Self.p(43, 42, "C:\\tools\\cc.exe", age: 2)])
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, nil)
        let before = j.members(of: w.key(40))
        #expect(before.map(\.pid) == [40, 41, 42, 43] && w.rows(at: Self.t0).map(\.pid) == [40])
        _ = Self.look(&j, w, at: 15, nil)
        #expect(Set(w.rows(at: Self.t0 + 15).map(\.pid)) == [40, 42], "the script has its row")
        #expect(j.stopMembers(of: w.key(40), before: before, ofChat: true).map(\.pid) == [40, 41])
        #expect(j.stopMembers(of: w.key(40), before: before).map(\.pid) == [40, 41], "while the asked one lives, whatever it is")
        let chat = w.key(40)
        w.processes.removeAll { $0.pid == 40 }
        _ = Self.look(&j, w, at: 16, nil)
        #expect(w.rows(at: Self.t0 + 16).map(\.pid) == [42])
        #expect(j.stopMembers(of: chat, before: before, ofChat: true).map(\.pid) == [41])
        #expect(j.stopMembers(of: chat, before: before).map(\.pid) == [41, 42, 43], "what is left of another job is still its")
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
        j.add(w.key(10), now: Self.t0 + 31, reading: Self.room(0.5))
        j.add(w.key(30), now: Self.t0 + 31, reading: Self.room(0.5))
        #expect(!j.order.isRunning(w.key(30)), "no room: the order keeps it waiting")
        j.conduct(pressure: .normal, on: true, now: Self.t0 + 60)
        j.conduct(pressure: .normal, on: true, now: Self.t0 + 91)
        #expect(j.conductor.levels[w.key(30)] != .paused, "the conductor gave it back")
        #expect(w.processes.first { $0.pid == 30 }?.isSuspended == true && j.held[w.key(30)] != nil, "\(w.log)")
    }

    @Test func quitWakesEverythingAndLeavesAnEmptyList() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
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

    /// W6 (T192 scan): Steinra closing with a question open (Stop... from the game frame, quit.ps1's WM_CLOSE meanwhile):
    /// WM_DESTROY wakes everything, then the question returns and its caller reads the jobs again under red memory.
    /// Nobody is left to undo what that look would do, so after the quit's wake nothing is paused, slowed or saved.
    @Test func nothingIsPausedOrSlowedAfterTheQuitsWake() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(0.5))
        j.add(w.key(10), now: Self.t0, reading: Self.room(0.5))
        j.add(w.key(20), now: Self.t0, reading: Self.room(0.5))
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(!w.saved.held.isEmpty && !w.saved.slowed.isEmpty, "set up: the order and the conductor acted")
        j.wakeAll()
        let logAtQuit = w.log
        // The returning question's readJobs: a look, the conductor on red, the frame's Pause, Pause all, an order step.
        _ = Self.look(&j, w, at: 2, Self.room(0.5, .critical))
        j.conduct(pressure: .critical, on: true, now: Self.t0 + 2)
        j.conduct(pressure: .critical, on: true, now: Self.t0 + 40)
        let paused = j.pause(w.key(30), now: Self.t0 + 41)
        let pausedAll = j.pauseAll(now: Self.t0 + 41)
        let place = j.add(w.key(10), now: Self.t0 + 42, reading: Self.room(0.5))
        #expect(!paused && pausedAll == 0 && place == nil)
        #expect(w.log == logAtQuit, "\(w.log.dropFirst(logAtQuit.count))")
        #expect(!w.anySuspended && w.slowedNow.isEmpty)
        #expect(w.saved.held.isEmpty && w.saved.slowed.isEmpty)
        #expect(!j.needsReading(at: Self.t0 + 43))
    }

    /// W3 (T192 scan): the owner paused a job, closed the window, and its root ended; the app's timer reads only while
    /// `isActing`, and only a reading wakes the helper the ended root left suspended.
    @Test func aPausedJobWhoseRootEndsIsWokenWithTheWindowClosed() {
        let w = Self.laptop()
        var j = Self.jobs(w)
        _ = Self.look(&j, w, at: 0, Self.room(8))
        #expect(!j.isActing, "set up: nothing held, ordered or slowed")
        let paused = j.pause(w.key(20), now: Self.t0)
        #expect(paused)
        #expect(w.processes.first { $0.pid == 21 }?.isSuspended == true, "set up: the helper is paused with its job")
        w.processes.removeAll { $0.pid == 20 }
        // The strip's timer, window closed: a look only when the jobs ask for one.
        for s in stride(from: 2.0, through: 10, by: 2) where j.isActing { _ = Self.look(&j, w, at: s, Self.room(8)) }
        #expect(!w.anySuspended, "\(w.log)")
        #expect(j.held.isEmpty && !j.isActing)
    }

    // MARK: - T174: a back-soon close keeps the owner's own pauses

    /// The order keeps #2 waiting, the owner paused the third himself (the conductor's pause: the next test).
    static func twoKindsOfHold() -> (World, WinJobs) {
        let w = laptop()
        var j = jobs(w)
        _ = look(&j, w, at: 0, room(0.5))
        j.pause(w.key(30), now: t0)
        j.add(w.key(10), now: t0, reading: room(0.5))
        j.add(w.key(20), now: t0, reading: room(0.5))
        return (w, j)
    }

    /// T314 (the Mac's): `steinra status` names each job Steinra holds or slows, why and since when, or an agent whose suite waits for one takes it for hung.
    @Test func whatSteinraHoldsIsNamedWithWhy() {
        let (w, j) = Self.twoKindsOfHold()
        #expect(j.holds() == [.init(name: "build", pid: 20, isPaused: true, why: .order, since: Self.t0), .init(name: "test", pid: 30, isPaused: true, why: .owner, since: Self.t0)])
        // By the name the gate knows it by, and behind which job he put it.
        var his = Self.jobs(w)
        _ = Self.look(&his, w, at: 0, Self.room(8))
        #expect(his.holds().isEmpty)
        let film = RunOrder.Entry(key: w.key(10), name: "film", gpu: false), build = RunOrder.Entry(key: w.key(20), name: "build", gpu: false)
        _ = his.place(film, at: 0, now: Self.t0, reading: Self.room(8))
        _ = his.place(build, at: 1, now: Self.t0, reading: Self.room(8))
        his.gate = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [],
                             running: [.init(id: "a", name: "nightly-build", pid: 20, gpu: false, needRAM: 1, grantedAt: Self.t0, paused: true)])
        #expect(his.holds() == [.init(name: "nightly-build", pid: 20, isPaused: true, why: .behind, since: Self.t0, behind: "film")])
        // The conductor's: slowed for memory, then paused; slowed for heat.
        let red = Self.laptop(), hot = Self.laptop()
        var short = Self.jobs(red), warm = Self.jobs(hot)
        _ = Self.look(&short, red, at: 0, Self.room(0.5))
        short.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(short.holds() == [.init(name: "test", pid: 30, isPaused: false, why: .memory)])
        // Heat is laid only to one that uses the processor.
        var busy = hot.rows(at: Self.t0)
        for i in busy.indices { busy[i].cpuPercent = [10: 100, 20: 60, 30: 300][busy[i].pid] }
        _ = warm.observe(processes: hot.processes, work: busy, readAt: Self.t0, reading: nil)
        warm.conduct(pressure: .normal, heat: Heat.hotAt, on: true, now: Self.t0)
        #expect(warm.holds().map(\.why) == [.heat] && warm.holds().first?.isPaused == false)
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
        let r = KeptPause.recovery(held: [a, b, c, d], kept: [whole, broken, KeptPause(job: d, processes: [])], alive: Self.running)
        #expect(r.adopt == [whole])
        #expect(r.wake == [c, d, e], "each once, held first")
        // A crash or End task writes no kept.json: everything is woken, as before T174.
        let crash = KeptPause.recovery(held: [a, b], kept: [], alive: Self.running)
        #expect(crash.adopt.isEmpty && crash.wake == [a, b])
        // kept.json without held.json (a close cut between the two writes is the other order): nothing taken up.
        #expect(KeptPause.recovery(held: [], kept: [whole], alive: Self.running).adopt.isEmpty)
        // Not taken up is woken, though only kept.json names it: the file is already emptied (2026-12-20).
        #expect(KeptPause.recovery(held: [], kept: [whole], alive: Self.running).wake == [a, b])
        #expect(KeptPause.recovery(held: [a], kept: [whole], alive: Self.running).wake == [a, b])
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
        #expect(KeptPause.recovery(held: [job, shell, eased], kept: kept, alive: Self.running).adopt == kept)
        #expect(KeptPause.recovery(held: [job, shell, eased], kept: kept, alive: Self.running).wake == [eased])
        let torn = KeptPause.recovery(held: [job], kept: kept, alive: Self.running)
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
