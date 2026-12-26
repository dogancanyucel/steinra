import Foundation
import Testing
@testable import PulseCore

/// T218 (the Mac's T209, owner 2026-12-22): the project he put first, on Windows' jobs and on folders as Windows writes them.
@Suite struct WinFirstProjectTests {
    typealias World = WinJobsTests.World
    static let t0 = WinJobsTests.t0
    static let a = "C:\\Users\\me\\Desktop\\Projects\\a", b = "C:\\Users\\me\\Desktop\\Projects\\b"

    /// The laptop's three jobs: 10 is project a's; 20 (with its helper 21) and 30 are b's, each folder written in its own way.
    static let folders: [Int32: String] = [10: "c:\\users\\me\\desktop\\projects\\A\\", 20: b + "\\tools", 30: b.replacingOccurrences(of: "\\", with: "/")]

    /// One read, then the first project's look, as the app makes them.
    @discardableResult
    static func look(_ j: inout WinJobs, _ w: World, at s: TimeInterval, cpu: [Int32: Double] = [:], gateWork: Bool = false) -> Bool {
        let now = t0.addingTimeInterval(s)
        let work = w.rows(at: now).map { item in
            var item = item
            item.cpuPercent = cpu[item.pid]
            return item
        }
        j.observe(processes: w.processes, work: work, readAt: now, reading: nil)
        return j.yieldToFirst(gateWork: gateWork, gateFolders: [:], now: now)
    }

    static func laptop() -> World {
        let w = WinJobsTests.laptop()
        w.folders = folders
        return w
    }

    static func started(_ folder: String = a) -> (World, WinJobs) {
        let w = laptop()
        var j = WinJobsTests.jobs(w)
        j.putFirst(FirstProject(folder: folder, now: t0))
        return (w, j)
    }

    @Test func aFolderIsTheSameHoweverWindowsWritesIt() {
        let p = FirstProject(folder: Self.a, now: Self.t0)
        #expect(p.name == "a")
        #expect(p.holds("c:/users/me/desktop/projects/A/") && p.holds(Self.a + "\\.claude\\worktrees\\x") && p.holds(Self.a))
        #expect(!p.holds(Self.a + "b") && !p.holds("C:\\Users\\me\\Desktop\\Projects") && !p.holds("D:\\Users\\me\\Desktop\\Projects\\a") && !p.holds(""))
        // On the Mac a backslash is a letter of a name and case counts.
        #expect(!FirstProject(folder: "/Users/o/a", now: Self.t0).holds("/Users/o/A") && FirstProject(folder: "/Users/o/a\\b", now: Self.t0).name == "a\\b")
    }

    @Test func hisProjectsAreToldFromWhatHoldsThemOnWindowsToo() {
        let home = "C:\\Users\\me"
        let work = [Self.a + "\\", "c:/users/me/desktop/projects/a", Self.b + "\\.claude\\worktrees\\x1", Self.b + "\\win", home, "C:\\Users", "C:\\", "D:\\",
                    home + "\\AppData\\Local\\Temp\\claude\\x"]
        #expect(FirstProject.choices(work, home: home) == [Self.a, Self.b])
        #expect(FirstProject.choices(work + [home + "\\Desktop\\", home + "\\Desktop\\Projects"], home: home) == [Self.a, Self.b])
        #expect(FirstProject.choices([home + "\\Desktop\\steinra\\", home + "\\Desktop\\steinra\\Macos-Optimization"], home: home) == [home + "\\Desktop\\steinra"])
        // Desktop kept in OneDrive, and projects on another drive.
        let cloud = home + "\\OneDrive\\Desktop"
        #expect(FirstProject.choices([home + "\\OneDrive", cloud, cloud + "\\x"], home: home) == [cloud + "\\x"])
        #expect(FirstProject.choices(["D:\\work", "D:\\work\\x", "D:\\work\\y"], home: home) == ["D:\\work\\x", "D:\\work\\y"])
    }

    @Test func theOthersRunSlowedWhileItWorksAndAreGivenBackAtOnce() {
        var (w, j) = Self.started()
        #expect(Self.look(&j, w, at: 0, cpu: [10: 300]))
        #expect(w.slowedNow == [20, 21, 30], "\(w.log)")
        #expect(Set(w.saved.slowed.map(\.key.pid)) == [20, 21, 30], "a crash gives them back")
        #expect(!Self.look(&j, w, at: 4, cpu: [10: 300]) && w.log.filter { $0.hasPrefix("slow") }.count == 2, "once, not at every look")
        j.putFirst(nil)
        #expect(w.slowedNow.isEmpty && j.first == nil && w.saved.slowed.isEmpty, "\(w.log)")
    }

    @Test func withNothingToDoItSlowsNobody() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 1])
        #expect(w.slowedNow.isEmpty, "a dev server only stands there")
        Self.look(&j, w, at: 4, cpu: [10: 1], gateWork: true)
        #expect(w.slowedNow == [20, 21, 30], "its job waits at the gate")
        Self.look(&j, w, at: 4 + FirstYield.rests - 1, cpu: [10: 1])
        #expect(!w.slowedNow.isEmpty, "between two short jobs of a loop")
        Self.look(&j, w, at: 4 + FirstYield.rests + 1, cpu: [10: 1])
        #expect(w.slowedNow.isEmpty && j.first != nil, "\(w.log)")
    }

    /// A switch that is off undoes the conductor at every read: it gave these back, and the look slowed them again 4 s later.
    @Test func theConductorsSwitchAndItsCalmLeaveThemSlowed() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        let before = w.log.count
        j.conduct(pressure: .normal, on: false, now: Self.t0 + 1)
        j.conduct(pressure: .normal, on: true, now: Self.t0 + 2)
        j.resumeAll()
        #expect(w.log.count == before && w.slowedNow == [20, 21, 30], "\(w.log)")
    }

    @Test func redMemoryPausesAnotherProjectsJobFirstAndCalmLeavesItSlowed() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(w.log.last == "pause 30", "slowed for it already: \(w.log)")
        let step = Conductor.stepEvery
        for n in 1...6 {
            Self.look(&j, w, at: Double(n) * step, cpu: [10: 300])
            j.conduct(pressure: .normal, on: true, now: Self.t0 + Double(n) * step)
        }
        #expect(!w.anySuspended && !j.conductor.isActing && w.slowedNow == [20, 21, 30], "\(w.log)")
        j.putFirst(nil)
        #expect(w.slowedNow.isEmpty)
    }

    /// Eased off for memory before he pressed: asked to slow it again, Windows names the slow class as the one it had.
    @Test func oneTheConductorSlowedKeepsTheClassItHad() {
        let w = Self.laptop()
        var j = WinJobsTests.jobs(w)
        Self.look(&j, w, at: 0)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(w.log == ["slow 30"])
        w.classes[30] = 0x40
        j.putFirst(FirstProject(folder: Self.a, now: Self.t0))
        Self.look(&j, w, at: 4, cpu: [10: 300])
        #expect(w.log.filter { $0 == "slow 30" }.count == 1 && j.behindFirst.contains(w.key(30)))
        #expect(j.holds().first { $0.pid == 30 }?.why == .memory && j.holds().first { $0.pid == 20 }?.why == .first, "\(j.holds())")
        j.putFirst(nil)
        #expect(w.slowedNow == [30], "memory is red still: the conductor's own")
        j.conduct(pressure: .normal, on: false, now: Self.t0 + 5)
        #expect(w.slowedNow.isEmpty && w.classes[30] == 0x20)
    }

    @Test func aJobTheOwnerResumedIsLeftToHim() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        j.pause(w.key(30), now: Self.t0 + 1)
        j.resume(w.key(30))
        Self.look(&j, w, at: 4, cpu: [10: 300])
        #expect(w.slowedNow == [20, 21], "\(w.log)")
        j.putFirst(nil)
        j.putFirst(FirstProject(folder: Self.a, now: Self.t0 + 8))
        Self.look(&j, w, at: 8, cpu: [10: 300])
        #expect(w.slowedNow == [20, 21, 30], "a new press is a new word")
    }

    @Test func itEndsByItselfAndAtTheQuit() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        #expect(Self.look(&j, w, at: FirstProject.lasts + 1, cpu: [10: 300]))
        #expect(j.first == nil && w.slowedNow.isEmpty, "\(w.log)")
        var (v, k) = Self.started()
        Self.look(&k, v, at: 0, cpu: [10: 300])
        k.wakeAll()
        #expect(v.slowedNow.isEmpty && k.first == nil)
        k.putFirst(FirstProject(folder: Self.a, now: Self.t0))
        #expect(!Self.look(&k, v, at: 4, cpu: [10: 300]) && v.slowedNow.isEmpty, "nobody is left to undo it")
    }

    /// Chosen right after another project, its own jobs stayed slowed for as long as it was first (the Mac's M1).
    @Test func theNextProjectsOwnJobsAreGivenBack() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        j.putFirst(FirstProject(folder: Self.b, now: Self.t0 + 1))
        Self.look(&j, w, at: 4, cpu: [10: 300, 20: 300])
        #expect(w.slowedNow == [10, 11], "\(w.log)")
    }

    /// The gate's folder comes before the session's, and the session's before the process's own.
    @Test func aJobIsPlacedByWhereItWasAskedFrom() {
        let w = Self.laptop(), now = Self.t0
        func slowed(gateFolders: [Int32: String], session: String?) -> Set<Int32> {
            var j = WinJobsTests.jobs(w)
            let work = w.rows(at: now).map { item in
                var item = item
                item.session = 500
                return item
            } + [WorkItem(kind: .claudeSession, name: "Claude Code", detail: "", cpuPercent: 1, bytes: 0, started: now, pid: 500, folder: session)]
            j.putFirst(FirstProject(folder: Self.a, now: now))
            j.observe(processes: w.processes, work: work, readAt: now, reading: nil)
            j.yieldToFirst(gateWork: true, gateFolders: gateFolders, now: now)
            defer { j.wakeAll() }
            return w.slowedNow
        }
        #expect(slowed(gateFolders: [:], session: Self.a).isEmpty)
        #expect(slowed(gateFolders: [30: Self.b], session: Self.a) == [30])
        #expect(slowed(gateFolders: [:], session: nil) == [20, 21, 30])
        // Asked from an agent's temporary folder: its session's project. The rule goes by the home it runs in: each system's own folder.
        let home = NSHomeDirectory(), temporary = FolderParts.isWindows(home) ? home + "\\AppData\\Local\\Temp\\claude\\x" : "/private/tmp/claude/x"
        #expect(slowed(gateFolders: [30: temporary], session: Self.a).isEmpty)
    }

    /// T223, G3-1: asked from a temporary folder, a job was its chat's only while that chat, and its `steinra run`, still ran.
    @Test func aJobStaysItsChatsOnceTheChatHasClosed() {
        let home = NSHomeDirectory(), temporary = FolderParts.isWindows(home) ? home + "\\AppData\\Local\\Temp\\claude\\x" : "/private/tmp/claude/x"
        let w = Self.laptop(), now = Self.t0
        w.folders[30] = temporary
        let others = w.processes
        // The chat (500), and three of its `steinra run`: 40 runs job 30, 41 and 42 wait.
        let chat = WinJobsTests.p(500, 4, WinWorkTests.code), clients = [40, 41, 42].map { WinJobsTests.p($0, 500, WinWorkTests.steinraExe) }
        w.processes = others + [chat] + clients
        let first = w.key(40), second = w.key(41), third = w.key(42), job = w.key(30)
        func request(_ client: JobKey, child: JobKey? = nil, folder: String = temporary) -> GateRequest {
            GateRequest(id: "\(client.pid)", name: "x", folder: folder, command: ["x"], needRAM: nil, gpu: false, client: client, askedAt: now, child: child, via: "test")
        }
        var j = WinJobsTests.jobs(w)
        j.putFirst(FirstProject(folder: Self.a, now: now))
        func look(_ s: TimeInterval, chatRuns: Bool) {
            let at = now + s
            var work = w.rows(at: at).filter { $0.kind != .claudeSession }.map { item in
                var item = item
                if item.pid == 30, chatRuns { item.session = 500 }
                return item
            }
            if chatRuns { work.append(WorkItem(kind: .claudeSession, name: "Claude Code", detail: "", cpuPercent: 1, bytes: 0, started: chat.started, pid: 500, folder: Self.a)) }
            j.gateAsked = [(client: 40, job: 30), (client: 41, job: nil), (client: 42, job: nil)]
            j.observe(processes: w.processes, work: work, readAt: at, reading: nil)
            j.yieldToFirst(gateWork: true, gateFolders: [30: temporary], now: at)
        }
        func places() -> [String] { [j.place(of: request(first, child: job)), j.place(of: request(second)), j.place(of: request(second, folder: Self.b))] }
        look(0, chatRuns: true)
        #expect(w.slowedNow == [20, 21], "\(w.log)")
        #expect(places() == [Self.a, Self.a, Self.b], "a folder of its own tells")
        // The chat closes and one `steinra run` is killed: its job runs on, the others go on waiting.
        w.processes = others + clients.dropFirst()
        look(4, chatRuns: false)
        #expect(w.slowedNow == [20, 21], "its own render slowed as a stranger's: \(w.log)")
        #expect(places() == [Self.a, Self.a, Self.b], "it lost its place in front")
        let unasked = j.place(of: request(third))
        #expect(unasked == Self.a, "the gate asks for places only while a project is first: this one was never asked while the chat ran")
        // Its number goes to another process later: that one is nobody's.
        w.processes = others
        look(8, chatRuns: false)
        w.processes = others + [WinJobsTests.p(41, 4, WinWorkTests.steinraExe, age: 5)]
        look(12, chatRuns: false)
        let stranger = j.place(of: request(w.key(41)))
        #expect(stranger == temporary)
    }

    /// The chat closed while its job waited: the job's first read finds nobody above it but its `steinra run`, or not even that one.
    @Test func aJobThatWaitedIsItsAskersOnceItRuns() {
        let client = JobKey(pid: 41, started: Self.t0), job = JobKey(pid: 50, started: Self.t0 + 60), other = JobKey(pid: 51, started: Self.t0 + 60)
        var chats = ChatFolders()
        chats.take([client: Self.a], askers: [:], alive: [client])
        chats.take([:], askers: [job: 41, other: 42], alive: [job, other])
        #expect(chats[job] == Self.a, "\(chats)")
        #expect(chats[other] == nil, "\(chats)")
        #expect(chats[client] == nil, "Windows hands its number out again")
        // First told, it stays: another chat found above it later is no reading of who asked.
        chats.take([other: Self.a], askers: [:], alive: [other])
        chats.take([other: Self.b], askers: [:], alive: [other])
        #expect(chats[other] == Self.a)
    }

    // MARK: - What a fresh reader found (build/t218-change-reader.md)

    /// N1: a list read after a gap knows no CPU. Taken for work each time, an idle dev server had the others slowed 32 s, free 20 s, for four hours.
    @Test func anUnknownCPUIsNoWorkOfAJobKnownToStandStill() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0)
        #expect(!w.slowedNow.isEmpty, "a new job is taken for work")
        for s in stride(from: 4.0, through: 40, by: 4) { Self.look(&j, w, at: s, cpu: [10: 0]) }
        #expect(w.slowedNow.isEmpty && !w.log.isEmpty)
        let before = w.log.count
        for s in stride(from: 60.0, through: 600, by: 16) { Self.look(&j, w, at: s) }
        #expect(w.log.count == before, "\(w.log)")
        Self.look(&j, w, at: 604, cpu: [10: 300])
        #expect(!w.slowedNow.isEmpty, "it works again")
    }

    /// N2: a build starts new processes at every read, and each stayed on the list for good.
    @Test func whatEndedLeavesTheSlowedList() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        for n in 1...50 {
            w.processes.removeAll { $0.ppid == 30 }
            let pid = Int32(1000 + n)
            w.processes.append(WinJobsTests.p(pid, 30, "C:\\tools\\cl.exe", age: -Double(n)))
            w.slowedNow.insert(pid)
            Self.look(&j, w, at: Double(2 * n), cpu: [10: 300])
        }
        #expect(j.slowed[w.key(30)]?.count == 2 && w.saved.slowed.count == 4, "\(j.slowed)")
        j.putFirst(nil)
        #expect(!w.slowedNow.contains(1050) && !w.slowedNow.contains(30))
    }

    /// N3: a render is a row before the script that started it is one: the script's list then had the render's slow class as its own.
    @Test func aProcessIsOnOneSlowedListOnlyWithItsOwnClass() {
        for quits in [false, true] {
            var (w, j) = Self.started()
            func row(_ pid: Int32) -> WorkItem { WorkItem(kind: .command, name: "x", detail: "", cpuPercent: 300, bytes: 0, started: w.key(pid).started == 0 ? nil : Date(timeIntervalSince1970: w.key(pid).started), pid: pid) }
            func look(_ rows: [Int32], _ s: TimeInterval) {
                j.observe(processes: w.processes, work: rows.map(row), readAt: Self.t0 + s, reading: nil)
                j.yieldToFirst(gateWork: true, gateFolders: [:], now: Self.t0 + s)
            }
            look([21], 0)
            #expect(w.slowedNow == [21])
            w.classes[21] = 0x40  // as Windows would answer now
            look([20], 4)
            #expect(w.slowedNow == [20, 21] && j.slowed.count == 1 && j.slowed[w.key(20)]?.allSatisfy { $0.priority == 0x20 } == true, "\(j.slowed)")
            #expect(w.log.filter { $0.hasPrefix("slow") } == ["slow 21", "slow 20"], "\(w.log)")
            if quits { j.wakeAll() } else { j.putFirst(nil) }
            #expect(w.slowedNow.isEmpty && w.classes[21] == 0x20)
        }
    }

    /// N4: Git Bash loses the shell between a script and the program it starts: born slow, and no walk from the job finds it.
    @Test func aProgramBornSlowWithoutAParentIsGivenBackToo() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        func born(_ pid: Int32, in folder: String) {
            w.processes.append(WinJobsTests.p(pid, 7777, "C:\\tools\\cc1.exe", age: -1))
            w.folders[pid] = folder
            w.slowedNow.insert(pid)
        }
        born(700, in: Self.b + "\\sub\\")
        born(701, in: "C:\\Elsewhere")  // somebody else's idle program
        Self.look(&j, w, at: 2, cpu: [10: 300])
        #expect(w.saved.slowed.contains { $0.key.pid == 700 && $0.priority == 0x20 } && !w.saved.slowed.contains { $0.key.pid == 701 })
        j.putFirst(nil)
        born(702, in: Self.b)  // between the last read and the give-back
        Self.look(&j, w, at: 4, cpu: [10: 300])
        #expect(w.slowedNow == [701], "\(w.log)")
        // After a crash, from the saved list alone.
        born(703, in: Self.b)
        let found = WinJobs.strays(of: [SlowedProcess(key: w.key(30), priority: 0x20)], in: w.processes, ownPID: 99, hands: w.hands)
        #expect(found.map(\.key.pid) == [703])
    }

    /// T223, F2-10: at the quit nobody is left to look again.
    @Test func theQuitGivesBackAProgramBornSlowWithoutAParent() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        for (pid, folder) in [(704, Self.b + "\\sub"), (705, "C:\\Elsewhere")] as [(Int32, String)] {
            w.processes.append(WinJobsTests.p(pid, 7777, "C:\\tools\\cc1.exe", age: -1))
            w.folders[pid] = folder
            w.slowedNow.insert(pid)
        }
        j.wakeAll()
        #expect(w.slowedNow == [705], "\(w.log)")
    }

    /// T223, F2-5: what a slowed process had started before it ended is its job's, wherever it works.
    @Test func aProgramWhoseSlowedParentHasEndedIsKnownWhereverItWorks() {
        var (w, j) = Self.started()
        w.classes[20] = 0x4000  // below normal by his own choice
        Self.look(&j, w, at: 0, cpu: [10: 300])
        #expect(w.slowedNow == [20, 21, 30])
        func born(_ pid: Int32, by parent: Int32) {
            w.processes.append(WinJobsTests.p(pid, parent, "C:\\tools\\link.exe", age: -1))
            w.folders[pid] = "D:\\build"
            w.slowedNow.insert(pid)
        }
        born(710, by: 21)
        born(711, by: 7777)
        w.processes.removeAll { $0.pid == 21 }
        Self.look(&j, w, at: 2, cpu: [10: 300])
        #expect(w.saved.slowed.first { $0.key.pid == 710 }?.priority == 0x4000, "with its job's own class: \(w.saved.slowed)")
        #expect(!w.saved.slowed.contains { $0.key.pid == 711 }, "somebody else's idle program")
        // Given back while one more is born of a process that ends.
        born(712, by: 710)
        w.processes.removeAll { $0.pid == 710 }
        j.putFirst(nil)
        Self.look(&j, w, at: 4, cpu: [10: 300])
        #expect(w.slowedNow.intersection(w.processes.map(\.pid)) == [711], "of those that still run: \(w.log)")
    }

    /// T223: a dead Steinra had slowed the same jobs for the same project; its list could be read only between this look's read and its slowing. Named by both
    /// lists the first of them was not given back, and its slow class stood as its own.
    @Test func aListReadLateIsHandedOverBeforeItsJobIsSlowedAnew() {
        var (w, j) = Self.started()
        let jobs: [Int32] = [20, 21, 30]
        (w.old, w.slowedNow, w.canSave) = (jobs.map { SlowedProcess(key: w.key($0), priority: 0x20) }, Set(jobs), false)
        for pid in jobs { w.classes[pid] = 0x40 }
        j.listsUnread()
        j.observe(processes: w.processes, work: w.rows(at: Self.t0), readAt: Self.t0, reading: nil)
        w.canSave = true
        j.yieldToFirst(gateWork: true, gateFolders: [:], now: Self.t0)
        Self.look(&j, w, at: 2, cpu: [10: 300])
        #expect(Set(w.saved.slowed.map(\.key.pid)) == Set(jobs) && w.saved.slowed.allSatisfy { $0.priority == 0x20 }, "\(w.saved.slowed)")
        j.putFirst(nil)
        #expect(jobs.allSatisfy { w.classes[$0] == 0x20 } && w.slowedNow.isEmpty, "\(w.log)")
    }

    /// T223: after a crash too: what a listed process had started before it ended, wherever it works, with the list's class; and never by a number that was
    /// another's before he signed in.
    @Test func aDeadSteinrasListKnowsWhatItsEndedProcessesStarted() {
        let w = Self.laptop()
        let list = [SlowedProcess(key: w.key(20), priority: 0x4000), SlowedProcess(key: w.key(21), priority: 0x4000)]
        func born(_ pid: Int32, by parent: Int32, in folder: String = "D:\\build") {
            w.processes.append(WinJobsTests.p(pid, parent, "C:\\tools\\link.exe", age: -1))
            w.folders[pid] = folder
            w.slowedNow.insert(pid)
        }
        born(710, by: 21)
        born(711, by: 7777)
        born(712, by: 7777, in: Self.b + "\\tools\\x")
        w.processes.removeAll { $0.pid == 21 }
        func found(_ list: [SlowedProcess]) -> [SlowedProcess] { WinJobs.strays(of: list, in: w.processes, ownPID: 99, hands: w.hands) }
        #expect(found(list) == [710, 712].map { SlowedProcess(key: w.key($0), priority: 0x4000) })
        let before = SlowedProcess(key: JobKey(pid: 21, started: Self.t0 - 100_000), priority: 0x20)
        #expect(found([before]).isEmpty, "the list is from before Windows started: 21 was somebody else")
    }

    /// T223: the clock set back an hour while jobs run slowed: what was born slow since is older than its job by the clock, and stayed slow for good.
    @Test func aClockSetBackHidesNoProgramBornSlow() {
        var (w, j) = Self.started()
        for i in w.processes.indices { w.processes[i].order = UInt64(100 + i) }
        Self.look(&j, w, at: 0, cpu: [10: 300])
        for (pid, parent, folder) in [(700, 7777, Self.b + "\\sub"), (710, 21, "D:\\build")] as [(Int32, Int32, String)] {
            var p = WinJobsTests.p(pid, parent, "C:\\tools\\cc1.exe", age: 3600)
            p.order = UInt64(pid)
            w.processes.append(p)
            w.folders[pid] = folder
            w.slowedNow.insert(pid)
        }
        w.processes.removeAll { $0.pid == 21 }
        Self.look(&j, w, at: 2, cpu: [10: 300])
        #expect(Set(w.saved.slowed.map(\.key.pid)).isSuperset(of: [700, 710]), "\(w.saved.slowed)")
        // One that was there before them, by Windows' number: idle by its own choice, whatever its clock says.
        #expect(!w.saved.slowed.contains { $0.key.pid == 11 })
    }

    /// T223, F2-5: a job that runs from a folder inside its chat's project builds in the project too.
    @Test func aJobsProgramsAreLookedForInItsChatsProject() {
        func found(chat: String) -> Bool {
            let w = Self.laptop()
            w.processes.removeAll { $0.pid == 30 }
            var j = WinJobsTests.jobs(w)
            j.putFirst(FirstProject(folder: Self.a, now: Self.t0))
            func look(_ s: TimeInterval) {
                let at = Self.t0 + s
                let work = w.rows(at: at).map { item in
                    var item = item
                    if item.pid == 20 { item.session = 500 }
                    return item
                } + [WorkItem(kind: .claudeSession, name: "Claude Code", detail: "", cpuPercent: 1, bytes: 0, started: at, pid: 500, folder: chat)]
                j.observe(processes: w.processes, work: work, readAt: at, reading: nil)
                j.yieldToFirst(gateWork: true, gateFolders: [:], now: at)
            }
            look(0)
            w.processes.append(WinJobsTests.p(720, 7777, "C:\\tools\\make.exe", age: -1))
            w.folders[720] = Self.b
            w.slowedNow.insert(720)
            look(2)
            defer { j.wakeAll() }
            return w.saved.slowed.contains { $0.key.pid == 720 }
        }
        #expect(Self.folders[20] == Self.b + "\\tools", "set up")
        #expect(found(chat: Self.b))
        #expect(!found(chat: Self.b + "\\tools"), "a chat of the inner folder says nothing of the outer one")
    }

    /// T223, F2-8: a job that begins while others are slowed: its helper that runs idle by its own choice was given back at normal.
    @Test func aHelperIdleByItsOwnChoiceStaysIdle() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        w.processes += [WinJobsTests.p(50, WinJobsTests.laptop().processes.first { $0.pid == 30 }!.ppid, WinWorkTests.python, age: 11), WinJobsTests.p(51, 50, "C:\\tools\\worker.exe", age: 10.5)]
        w.folders[50] = Self.b
        w.classes[51] = 0x40
        Self.look(&j, w, at: 2, cpu: [10: 300])
        #expect(w.slowedNow.isSuperset(of: [50, 51]), "set up: \(w.log)")
        j.putFirst(nil)
        #expect(w.classes[51] == 0x40 && w.classes[50] == 0x20, "\(w.classes)")
    }

    /// N5: a gate job a slowed script started has a row of its own and is slowed too; its workers were given back as the script's heirs.
    @Test func theWorkersOfASlowedJobInASlowedJobStaySlowed() {
        var (w, j) = Self.started()
        w.processes += [WinJobsTests.p(31, 30, WinJobsTests.steinraRun, age: 50), WinJobsTests.p(32, 31, "C:\\tools\\inner.exe", age: 40)]
        w.folders[32] = Self.b
        func look(_ s: TimeInterval) {
            let rows = [30, 32].map { pid in WorkItem(kind: .command, name: "x", detail: "", cpuPercent: 300, bytes: 0, started: Date(timeIntervalSince1970: w.key(pid).started), pid: pid) }
            j.observe(processes: w.processes, work: rows, readAt: Self.t0 + s, reading: nil)
            j.yieldToFirst(gateWork: true, gateFolders: [:], now: Self.t0 + s)
        }
        look(0)
        #expect(w.slowedNow == [30, 32], "\(w.log)")
        w.processes.append(WinJobsTests.p(33, 32, "C:\\tools\\worker.exe", age: -1))
        w.slowedNow.insert(33)
        look(2)
        #expect(w.slowedNow == [30, 32, 33], "\(w.log)")
        j.putFirst(nil)
        #expect(w.slowedNow.isEmpty)
    }

    /// N6: slowed in the same look that gave its ended parent job back, it was given back with that one's leftovers at the next read.
    @Test func aJobSlowedAsItsParentEndsStaysSlowed() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        w.processes.removeAll { $0.pid == 20 }
        w.folders[21] = Self.b
        func look(_ s: TimeInterval) {
            let rows = [21].map { pid in WorkItem(kind: .command, name: "x", detail: "", cpuPercent: 300, bytes: 0, started: Date(timeIntervalSince1970: w.key(pid).started), pid: pid) }
            j.observe(processes: w.processes, work: rows, readAt: Self.t0 + s, reading: nil)
            j.yieldToFirst(gateWork: true, gateFolders: [:], now: Self.t0 + s)
        }
        look(2)
        look(4)
        look(6)
        #expect(w.slowedNow.contains(21) && j.slowed[w.key(21)]?.first?.priority == 0x20, "\(w.log)")
        j.putFirst(nil)
        #expect(!w.slowedNow.contains(21))
    }

    /// N7: an editor whose render ended is no job of Steinra's any more: he may be working in its window.
    @Test func oneThatIsNoJobAnyMoreIsGivenBackAfterAWhile() {
        var (w, j) = Self.started()
        Self.look(&j, w, at: 0, cpu: [10: 300])
        func look(_ s: TimeInterval) {
            let rows = w.rows(at: Self.t0 + s).filter { $0.pid != 30 }
            j.observe(processes: w.processes, work: rows, readAt: Self.t0 + s, reading: nil)
            j.yieldToFirst(gateWork: true, gateFolders: [:], now: Self.t0 + s)
        }
        look(4)
        look(4 + FirstYield.rests - 1)
        #expect(w.slowedNow == [20, 21, 30], "a pause between two frames")
        look(4 + FirstYield.rests + 1)
        #expect(w.slowedNow == [20, 21], "\(w.log)")
    }

    /// N13: Windows refuses some programs; each look asked again and wrote both lists twice.
    @Test func oneThatCannotBeSlowedIsAskedOnce() {
        let w = Self.laptop()
        var hands = w.hands, asked = 0
        hands.slow = { _ in asked += 1; return [] }
        var j = WinJobs(ownPID: 99, hands: hands)
        j.putFirst(FirstProject(folder: Self.a, now: Self.t0))
        for s in 0..<5 { Self.look(&j, w, at: Double(s) * 4, cpu: [10: 300]) }
        #expect(asked == 2, "jobs 20 and 30, once each")
    }

    /// Q10: pressed for another project, it asks again of what Windows refused before.
    @Test func aNewPressAsksAgain() {
        let w = Self.laptop()
        var hands = w.hands, asked = 0
        hands.slow = { _ in asked += 1; return [] }
        var j = WinJobs(ownPID: 99, hands: hands)
        j.putFirst(FirstProject(folder: Self.a, now: Self.t0))
        Self.look(&j, w, at: 0, cpu: [10: 300])
        let before = asked
        j.putFirst(FirstProject(folder: Self.b, now: Self.t0 + 1))
        Self.look(&j, w, at: 4, cpu: [10: 300, 20: 300, 30: 300], gateWork: true)
        j.putFirst(FirstProject(folder: Self.a, now: Self.t0 + 5))
        Self.look(&j, w, at: 8, cpu: [10: 300])
        #expect(asked == before * 2 + 1, "\(asked)")
    }

    /// Q1: a chat in the home folder works in many projects: its job is the project's it runs in.
    @Test func aJobOfAChatInTheHomeFolderIsPlacedByItsOwnFolder() {
        let w = Self.laptop(), now = Self.t0
        var j = WinJobsTests.jobs(w)
        let work = w.rows(at: now).map { item in
            var item = item
            item.session = 500
            return item
        } + [WorkItem(kind: .claudeSession, name: "Claude Code", detail: "", cpuPercent: 1, bytes: 0, started: now, pid: 500, folder: "C:\\Users\\me")]
        j.putFirst(FirstProject(folder: Self.a, now: now))
        j.observe(processes: w.processes, work: work, readAt: now, reading: nil)
        j.yieldToFirst(gateWork: true, gateFolders: [:], now: now)
        #expect(w.slowedNow == [20, 21, 30], "\(w.log)")
    }

    /// T223 (the Mac's T221): a chat opened in the home folder renders in a project on another drive, which he put first: its own render ran slowed.
    @Test func aJobOfAChatInTheHomeFolderIsItsProjectsOnAnotherDriveToo() {
        let w = Self.laptop(), now = Self.t0, film = "D:\\work\\film"
        w.folders = [10: film + "\\shots", 20: Self.b + "\\tools", 30: Self.b]
        var j = WinJobsTests.jobs(w)
        let work = w.rows(at: now).map { item in
            var item = item
            item.session = 500
            return item
        } + [WorkItem(kind: .claudeSession, name: "Claude Code", detail: "", cpuPercent: 1, bytes: 0, started: now, pid: 500, folder: NSHomeDirectory())]
        j.putFirst(FirstProject(folder: film, now: now))
        j.observe(processes: w.processes, work: work, readAt: now, reading: nil)
        j.yieldToFirst(gateWork: true, gateFolders: [:], now: now)
        #expect(w.slowedNow == [20, 21, 30], "\(w.log)")
    }

    /// N9, N10: two projects of one name are told apart; his Desktop is no project whatever it is called and wherever it lies.
    @Test func theCardsNamesTellHisProjectsApart() {
        #expect(FirstProject.titles(["C:\\x\\web", "D:\\y\\Web", "C:\\x\\app"]) == ["x\\web", "y\\Web", "app"])
        #expect(FirstProject.titles(["/Users/o/a/web", "/Users/o/b/web"]) == ["a/web", "b/web"])
        // Q11: two folders of the chat "blog", one of them called as another chat is.
        let agents = AgentNames(sessions: [.init(folder: "C:\\p\\shop", name: "blog"), .init(folder: "C:\\p\\x", name: "blog"), .init(folder: "C:\\p\\y", name: "shop")], home: "C:\\Users\\me")
        let told = agents.titles(["C:\\p\\shop", "C:\\p\\x", "C:\\p\\y"])
        #expect(Set(told).count == 3 && told[1] == "x", "\(told)")
        let home = "C:\\Users\\me", cloud = home + "\\OneDrive - Firma"
        #expect(FirstProject.choices([cloud + "\\Desktop", cloud + "\\Desktop\\x"], home: home) == [cloud + "\\Desktop\\x"])
        let desktop = home + "\\OneDrive\\Masa\u{00FC}st\u{00FC}"
        #expect(FirstProject.choices([desktop, desktop + "\\x"], home: home, personal: [desktop]) == [desktop + "\\x"])
        #expect(FirstProject.choices(["C:\\Windows\\System32"], home: home).isEmpty)
    }
}
