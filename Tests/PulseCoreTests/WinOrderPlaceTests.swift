import Foundation
import Testing
@testable import PulseCore

/// T299 (the Mac's T290; owner, 2026-12-24): on Windows too a button gives a job its place, and one behind another stands still until its turn. `OrderPlaceTests` runs the rule both systems
/// share; here, what `WinJobs` does to the processes by it, and the gate's jobs, which have a place there as every other.
@Suite struct WinOrderPlaceTests {
    static let t0 = WinJobsTests.t0, room = WinJobsTests.room(8)
    static func entry(_ w: WinJobsTests.World, _ pid: Int32, _ name: String) -> RunOrder.Entry { .init(key: w.key(pid), name: name, gpu: false) }
    @discardableResult static func look(_ j: inout WinJobs, _ w: WinJobsTests.World, at s: Double, _ reading: GateReading? = room) -> Int { WinJobsTests.look(&j, w, at: s, reading) }

    @Test func aRunningJobPutBehindAnotherStandsStillAndGoesOnByItself() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        Self.look(&j, w, at: 0)
        #expect(j.place(Self.entry(w, 20, "build"), at: 1, before: [Self.entry(w, 10, "ffmpeg")], now: Self.t0, reading: Self.room) == 1)
        #expect(w.log == ["pause 20,21"], "whatever room there is; the one before it goes on as it was")
        #expect(j.isQueued(w.key(20)) && !j.isQueued(w.key(10)) && !j.isQueued(w.key(30)) && j.waitsFor(w.key(20)) == "ffmpeg" && j.waitsFor(w.key(10)) == nil)
        #expect(j.orderPressed == Self.t0)
        Self.look(&j, w, at: 6)
        #expect(w.log == ["pause 20,21"], "paused once, however often he looks")
        w.processes.removeAll { [10, 11].contains($0.pid) }
        Self.look(&j, w, at: 8)
        #expect(w.log == ["pause 20,21", "resume 20,21"] && !w.anySuspended && !j.isQueued(w.key(20)) && w.suspensions[20] == 0, "its turn")
    }

    /// First by his word: what Steinra had slowed of its own is given back; what stood there before waits.
    @Test func theFirstRunsAtFullSpeedAndTheOneItDisplacedWaits() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        Self.look(&j, w, at: 0)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(w.log == ["slow 30"], "the newest is the least needed")
        j.place(Self.entry(w, 30, "test"), at: 1, before: [Self.entry(w, 20, "build")], now: Self.t0, reading: Self.room)
        #expect(j.isSlowed(w.key(30)) && j.isPaused(w.key(30)), "second: it keeps what red memory did to it")
        #expect(j.place(Self.entry(w, 30, "test"), at: 0, now: Self.t0 + 1, reading: Self.room) == 0)
        #expect(!j.isSlowed(w.key(30)) && !j.isPaused(w.key(30)) && j.isPaused(w.key(20)) && j.waitsFor(w.key(20)) == "test" && j.orderPressed == Self.t0 + 1)
        // Taken out, it holds nobody: the next look, right after the press, wakes the one behind it.
        j.remove(w.key(30))
        Self.look(&j, w, at: 2)
        #expect(!w.anySuspended && !j.isQueued(w.key(20)))
    }

    /// Windows counts suspensions: with somebody else's on top of the order's, its turn would find it asleep for good.
    @Test func oneSomebodyElseStoppedIsWokenBeforeItIsPlaced() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        _ = w.set([w.key(20), w.key(21)], suspended: true)
        Self.look(&j, w, at: 0)
        j.place(Self.entry(w, 20, "build"), at: 1, before: [Self.entry(w, 10, "ffmpeg")], now: Self.t0, reading: Self.room)
        #expect(w.suspensions[20] == 1 && j.held[w.key(20)] != nil)
        // The one he paused himself is held already, and is the order's to wake from now on.
        j.pause(w.key(30), now: Self.t0)
        j.place(Self.entry(w, 30, "test"), at: 2, now: Self.t0, reading: Self.room)
        #expect(w.suspensions[30] == 1 && j.isQueued(w.key(30)))
        w.processes.removeAll { [10, 11, 20, 21].contains($0.pid) }
        Self.look(&j, w, at: 5)
        #expect(!w.anySuspended && w.suspensions[30] == 0)
    }

    @Test func anAgentsPatienceEndsTenMinutesAfterTheRowSaysSo() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        Self.look(&j, w, at: 0)
        j.place(Self.entry(w, 20, "build"), at: 1, before: [Self.entry(w, 10, "ffmpeg")], now: Self.t0, reading: Self.room)
        #expect(!j.hasStoodLong(w.key(20), now: Self.t0 + WinJobs.standsLong - 1) && j.hasStoodLong(w.key(20), now: Self.t0 + WinJobs.standsLong))
        #expect(!j.hasStoodLong(w.key(10), now: Self.t0 + 9_000), "it runs")
        j.pause(w.key(30), now: Self.t0)
        #expect(!j.hasStoodLong(w.key(30), now: Self.t0 + 9_000), "his own pause is his")
    }

    @Test func quittingWakesWhatItsPlaceHeld() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        Self.look(&j, w, at: 0)
        j.place(Self.entry(w, 20, "build"), at: 1, before: [Self.entry(w, 10, "ffmpeg")], now: Self.t0, reading: Self.room)
        #expect(j.wakeAll(keepingOwnerPauses: true).isEmpty && !w.anySuspended, "a place is no pause of his own")
        #expect(j.place(Self.entry(w, 20, "build"), at: 0, now: Self.t0, reading: Self.room) == nil && !w.anySuspended, "nobody is left to wake it")
        var unread = WinJobsTests.jobs(w)
        #expect(unread.place(.init(key: JobKey(pid: 20, started: nil), name: "x", gpu: false), at: 0, now: Self.t0, reading: Self.room) == nil && unread.orderPressed == .distantPast)
    }

    // MARK: the gate's jobs

    /// A chat -> bash -> the suite's `steinra run` (700) -> the suite (701), in it a second `steinra run` (801) -> its build (802) -> a compiler (803); beside it a render of the gate's
    /// (711), and a third asker (720) that waits. - The suite's compiler hangs under a shell that is gone (905): only the job object knows it.
    static func gateWorld() -> WinJobsTests.World {
        let p = WinGateJobsTests.p
        return WinJobsTests.World([
            p(2964, 11564, WinWorkTests.code, 3000, 100, 3000, false), p(13584, 2964, WinWorkTests.bash, 0, 100, 700, false),
            p(700, 13584, WinGateJobsTests.steinra, 0, 100, 300, false), p(701, 700, WinWorkTests.bash, 0, 100, 299, false), p(905, 904, "C:\\tools\\cl.exe", 0, 100, 250, false),
            p(801, 701, WinGateJobsTests.steinra, 0, 100, 200, false), p(802, 801, WinWorkTests.bash, 0, 100, 199, false), p(803, 802, "C:\\tools\\link.exe", 0, 100, 198, false),
            p(710, 13584, WinGateJobsTests.steinra, 0, 100, 600, false), p(711, 710, "C:\\tools\\ffmpeg.exe", 0, 100, 599, false),
            p(720, 13584, WinGateJobsTests.steinra, 0, 100, 20, false),
        ])
    }
    static let members: [Int32: Set<Int32>] = [701: [701, 905, 801, 802, 803], 711: [711], 802: [802, 803]]

    static func state(running: [(String, Int32, Int32)] = [("suite", 701, 700), ("build", 802, 801), ("render", 711, 710)], waiting: [(String, Int32)] = [("stills", 720)]) -> GateState {
        GateState(time: t0, availableRAM: 8 << 30, pressure: .normal, gpuBusy: 5, waiting: waiting.enumerated().map { .init(id: "r-" + $1.0, name: $1.0, place: $0 + 1, wait: nil, client: $1.1) },
                  running: running.map { .init(id: "r-" + $0.0, name: $0.0, pid: $0.1, gpu: false, needRAM: 1 << 30, grantedAt: t0 - 300, paused: false, client: $0.2) })
    }

    static func rows(_ w: WinJobsTests.World) -> [WorkItem] {
        WinWork.find(w.processes, previous: [:], interval: 0, now: t0, cwd: { _ in nil }, gateNames: [701: "suite", 802: "build", 711: "render"], gateMembers: members)
    }

    static func gateJobs(_ w: WinJobsTests.World, _ state: GateState = state(), stuck: Set<String> = []) -> WinJobs {
        var j = WinJobsTests.jobs(w)
        (j.gateMembers, j.gate, j.gateStuck) = (members, state, stuck)
        j.observe(processes: w.processes, work: rows(w), readAt: t0, reading: room)
        return j
    }
    static func see(_ j: inout WinJobs, _ w: WinJobsTests.World, at s: Double) { j.observe(processes: w.processes, work: rows(w), readAt: t0 + s, reading: room) }
    static func row(_ j: WinJobs, _ pid: Int32) throws -> JobCards.Row { JobCards.Row(job: .work(try #require(j.work.first { $0.pid == pid })), standing: .running) }

    @Test func aRowsButtonIsTheOutermostJobsWhoseStepItIs() throws {
        let w = Self.gateWorld(), j = Self.gateJobs(w)
        #expect(try j.entry(Self.row(j, 711))?.name == "render" && j.entry(Self.row(j, 701))?.key == w.key(701))
        #expect(try j.entry(Self.row(j, 802))?.key == w.key(701), "sent behind its own suite, each would wait for the other's end")
        #expect(try j.entry(Self.row(j, 2964)) == nil, "a chat is no job")
        let line = JobCards.Row(job: .waiting(try #require(Self.state().waiting.first), place: 1), standing: .waiting)
        #expect(j.entry(line) == RunOrder.Entry(key: w.key(720), name: "stills", gpu: false, request: "r-stills"))
        // Asked inside the suite, its place is the suite's.
        let inner = JobCards.Row(job: .waiting(.init(id: "r-x", name: "x", place: 1, wait: nil, client: 801), place: 1), standing: .waiting)
        #expect(j.entry(inner)?.key == w.key(701))
        #expect(j.entry(.init(job: .waiting(.init(id: "r-y", name: "y", place: 1, wait: nil, client: 4_242), place: 1), standing: .waiting)) == nil, "no process of that number: nothing to go by")
        #expect(j.entry(.init(job: .starting(Self.state().running[0]), standing: .running)) == nil)
    }

    /// Each of them has a row and a Pause of its own, but the suite's work is done in its build: with that running on, "second" said nothing.
    @Test func whatRunsInsideAJobStandsStillWithIt() throws {
        let w = Self.gateWorld()
        var j = Self.gateJobs(w)
        j.place(try #require(try j.entry(Self.row(j, 802))), at: 1, before: [try #require(try j.entry(Self.row(j, 711)))], now: Self.t0, reading: Self.room)
        #expect(w.log == ["pause 701,905,802,803"], "never a `steinra run`: \(w.log)")
        Self.see(&j, w, at: 30)
        for pid in [Int32(701), 802] { #expect(j.isQueued(w.key(pid)) && j.waitsFor(w.key(pid)) == "render" && j.isPaused(w.key(pid)), "\(pid)") }
        #expect(!j.isQueued(w.key(711)))
        #expect(j.pausedSeconds(w.key(701)) == 30 && j.pausedSeconds(w.key(802)) == 30 && j.pausedSeconds(w.key(711)) == 0, "no work of the build's either")
        #expect(j.hasStoodLong(w.key(802), now: Self.t0 + WinJobs.standsLong) && w.log.count == 1)
        w.processes.removeAll { [710, 711].contains($0.pid) }
        Self.see(&j, w, at: 32)
        #expect(w.log == ["pause 701,905,802,803", "resume 701,905,802,803"] && !w.anySuspended)
    }

    /// Granted in the moment its suite was held, it worked on in a job that said it waits.
    @Test func aStepLetRunMeanwhileIsHeldTooAndTheRestNotTwice() throws {
        let w = Self.gateWorld()
        let inner = w.processes.filter { [801, 802, 803].contains($0.pid) }
        w.processes.removeAll { [801, 802, 803].contains($0.pid) }
        var j = Self.gateJobs(w, Self.state(running: [("suite", 701, 700), ("render", 711, 710)]))
        j.place(try #require(try j.entry(Self.row(j, 701))), at: 1, before: [try #require(try j.entry(Self.row(j, 711)))], now: Self.t0, reading: Self.room)
        w.processes += inner
        j.gate = Self.state()
        Self.see(&j, w, at: 3)
        #expect(w.log == ["pause 701,905", "pause 802,803"] && w.suspensions[701] == 1)
        #expect(j.hasStoodLong(w.key(802), now: Self.t0 + WinJobs.standsLong), "for as long as its suite")
        w.processes.removeAll { [710, 711].contains($0.pid) }
        Self.see(&j, w, at: 6)
        #expect(!w.anySuspended && w.suspensions[701] == 0 && w.suspensions[802] == 0)
        // One he paused himself keeps his pause when its suite goes on.
        let v = Self.gateWorld()
        var k = Self.gateJobs(v)
        k.pause(v.key(802), now: Self.t0)
        k.place(try #require(try k.entry(Self.row(k, 701))), at: 1, before: [try #require(try k.entry(Self.row(k, 711)))], now: Self.t0, reading: Self.room)
        v.processes.removeAll { [710, 711].contains($0.pid) }
        Self.see(&k, v, at: 5)
        #expect(v.suspensions[701] == 0 && v.suspensions[802] == 1 && k.held[v.key(802)] != nil)
    }

    /// A job in the gate's line is held by the gate, by its request; its `steinra run`, stopped, would never see it start.
    @Test func aWaitingJobHasItsPlaceAtTheGate() throws {
        let w = Self.gateWorld()
        var j = Self.gateJobs(w)
        #expect(j.gatePlaces.placed.isEmpty && j.gatePlaces.pressed == .distantPast && j.linePlaces.isEmpty, "no order")
        let stills = try #require(j.entry(.init(job: .waiting(Self.state().waiting[0], place: 1), standing: .waiting)))
        j.place(stills, at: 1, before: [try #require(try j.entry(Self.row(j, 711)))], now: Self.t0 + 1, reading: Self.room)
        #expect(w.log.isEmpty && j.gatePlaces.placed == ["r-render", "r-stills"] && j.gatePlaces.behind == ["r-stills": "render"] && j.gatePlaces.pressed == Self.t0 + 1)
        #expect(j.linePlaces == ["r-stills": 2])
        // First: the running render stands still for it, once it can start.
        j.gateStuck = ["r-stills"]
        j.place(stills, at: 0, now: Self.t0 + 2, reading: Self.room)
        #expect(w.log.isEmpty && j.gatePlaces.behind.isEmpty && j.linePlaces == ["r-stills": 1], "short of memory: the render may hold what it waits for")
        j.gateStuck = []
        Self.see(&j, w, at: 4)
        #expect(w.log == ["pause 711"])
        // Let run: the order goes by the job's own process from now on.
        w.processes.append(WinGateJobsTests.p(721, 720, "C:\\tools\\still.exe", 0, 100, 1, false))
        j.gate = Self.state(running: [("suite", 701, 700), ("build", 802, 801), ("render", 711, 710), ("stills", 721, 720)], waiting: [])
        Self.see(&j, w, at: 6)
        #expect(j.order.entries.map(\.key) == [w.key(721), w.key(711)] && j.isPaused(w.key(711)) && !j.isPaused(w.key(721)) && j.linePlaces.isEmpty)
        w.processes.removeAll { [720, 721].contains($0.pid) }
        Self.see(&j, w, at: 8)
        #expect(!w.anySuspended && j.order.entries.count == 1)
    }

    /// The gate would let run what a paused suite asked for before: named with it, it waits.
    @Test func whatAHeldJobAsksForWaitsWithIt() throws {
        let w = Self.gateWorld()
        w.processes.removeAll { [802, 803].contains($0.pid) }
        var j = Self.gateJobs(w, Self.state(running: [("suite", 701, 700), ("render", 711, 710)], waiting: [("build", 801), ("stills", 720)]))
        j.place(try #require(try j.entry(Self.row(j, 701))), at: 1, before: [try #require(try j.entry(Self.row(j, 711)))], now: Self.t0, reading: Self.room)
        #expect(j.gatePlaces.behind == ["r-suite": "render", "r-build": "render"] && j.gatePlaces.placed == ["r-render", "r-build", "r-suite"] && j.linePlaces == ["r-build": 2])
        #expect(w.log == ["pause 701,905"])
    }

    /// The suite's only work waits at the gate for memory, and the render behind it may hold that memory.
    @Test func nobodyStandsStillForAJobWhoseOnlyWorkCannotStart() throws {
        let w = Self.gateWorld()
        w.processes.removeAll { [802, 803].contains($0.pid) }
        let state = Self.state(running: [("suite", 701, 700), ("render", 711, 710)], waiting: [("build", 801), ("stills", 720)])
        func placed(_ state: GateState, stuck: Set<String>) throws -> WinJobs {
            var j = Self.gateJobs(w, state, stuck: stuck)
            j.place(try #require(try j.entry(Self.row(j, 711))), at: 1, before: [try #require(try j.entry(Self.row(j, 701)))], now: Self.t0, reading: Self.room)
            return j
        }
        #expect(try placed(state, stuck: ["r-build"]).waitsFor(w.key(711)) == nil && !w.anySuspended)
        #expect(try placed(state, stuck: ["r-stills"]).waitsFor(w.key(711)) == "suite", "its step can start")
        #expect(try placed(Self.state(running: [("suite", 701, 700), ("render", 711, 710)], waiting: []), stuck: ["r-stills"]).waitsFor(w.key(711)) == "suite", "it works itself")
        // Another step of it is at work meanwhile.
        let busy = Self.gateWorld()
        var j = Self.gateJobs(busy, Self.state(waiting: [("second", 801)]), stuck: ["r-second"])
        j.place(try #require(try j.entry(Self.row(j, 711))), at: 1, before: [try #require(try j.entry(Self.row(j, 701)))], now: Self.t0, reading: Self.room)
        #expect(j.waitsFor(busy.key(711)) == "suite")
    }
}
