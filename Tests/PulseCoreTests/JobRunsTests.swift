import Foundation
import Testing
@testable import PulseCore

/// T226 (owner, 2026-12-23: each job says when it ends, by the earlier runs of its name), T351 (owner, 2026-12-28: from the first of them on).
@Suite struct JobRunsTests {
    static let now = Date(timeIntervalSince1970: 1_798_000_000), sinew = "/Users/o/Desktop/Projects/Steam-games"
    static func run(_ name: String, _ seconds: Double, in folder: String = sinew, exit: Int32? = 0) -> JobRun { JobRun(name: name, folder: folder, seconds: seconds, exit: exit, ended: now) }
    static func past(_ seconds: [Double], _ name: String = "suite") -> PastRuns { PastRuns(seconds.map { run(name, $0) }) }

    @Test func aTimeIsToldFromTheFirstRunThatEndedWell() {
        let bad = PastRuns([Self.run("suite", 5, exit: 1), Self.run("suite", 9, exit: nil), Self.run("suite", 0)])
        #expect(bad.of("suite", in: Self.sinew).isEmpty && TimeLeft.of([], worked: 60) == .unknown, "none that ended well tells none")
        #expect(Self.past([600]).of("suite", in: Self.sinew) == [600] && TimeLeft.of([600], worked: 60) == .about(540) && TimeLeft.of([600], worked: nil) == .unknown)
        // Longer than its one or two runs is no news yet: "past its typical 10m" is said of three.
        #expect(TimeLeft.of([600], worked: 700) == .unknown && TimeLeft.of([600, 620], worked: 700) == .unknown && TimeLeft.of([600, 620, 640], worked: 700) == .past(typical: 620))
        #expect(PastRuns.usual([600, 620]) == nil && PastRuns.usual([600, 640, 620]) == 620, "what rings or passes another asks for three")
        #expect(Self.past([600, 620, 640]).of("suite", in: Self.sinew) == [600, 620, 640])
        #expect(Self.past([9000, 9000, 10, 20, 30, 40, 50]).of("suite", in: Self.sinew) == [10, 20, 30, 40, 50], "the latest five: a job changes with its project")
        #expect(Self.past([600, 620, 640]).of("suite 2", in: Self.sinew).isEmpty)
    }

    /// "build" in two projects is two jobs; a temporary folder changes with every chat and tells nothing.
    @Test func aNameIsAJobOfItsProject() {
        let other = "/Users/o/Desktop/Projects/cairn"
        var past = PastRuns([10, 11, 12].map { Self.run("build", $0) } + [900, 910].map { Self.run("build", $0, in: other) })
        #expect(past.of("build", in: Self.sinew + "/") == [10, 11, 12] && past.of("build", in: other) == [900, 910])
        #expect(past.of("build", in: Self.sinew + "/.claude/worktrees/w1") == [10, 11, 12], "an agent's own copy of the project")
        past.add(Self.run("build", 920, in: "/private/tmp/claude-501/x/scratchpad"))
        #expect(past.of("build", in: other) == [900, 910, 920] && past.of("build", in: "/private/tmp/y").count == 5 && past.of("build", in: nil).count == 5)
        for _ in 0..<200 { past.add(Self.run("build", 5)) }
        #expect(past.of("build", in: other).isEmpty, "the runs kept of one name have an end")
    }

    /// T227 (owner, 2026-12-23: "shot-12" and "shot-13" are the same job for when they end). Only where they took about as long.
    @Test func namesThatDifferInANumberAreOneJob() {
        let shots = [600.0, 640, 700].enumerated().map { Self.run("shot-1\($0)", $1) }
        #expect(PastRuns(shots).of("shot-13", in: Self.sinew) == [600, 640, 700] && PastRuns(shots).of("shot-9", in: Self.sinew).count == 3)
        #expect(PastRuns(shots).of("shot-13", in: "/Users/o/Desktop/Projects/cairn").isEmpty, "another project's")
        #expect(PastRuns(shots).of("shot", in: Self.sinew).isEmpty && PastRuns(shots).of("shot-13b", in: Self.sinew).isEmpty && PastRuns(shots).of("still-13", in: Self.sinew).isEmpty)
        // One of them took more than twice as long as another: they only look alike. An old one does not count.
        #expect(PastRuns(shots + [Self.run("shot-13", 1_201)]).of("shot-14", in: Self.sinew).isEmpty && PastRuns(shots + [Self.run("shot-13", 1_200)]).of("shot-14", in: Self.sinew).count == 4)
        #expect(PastRuns([Self.run("shot-1", 9_000)] + shots + shots).of("shot-14", in: Self.sinew) == [640, 700, 600, 640, 700])
        // Its own name comes first.
        #expect(PastRuns(shots + (0..<3).map { _ in Self.run("shot-13", 60) }).of("shot-13", in: Self.sinew) == [60, 60, 60])
        let rows = Ledger.parse("date,name,need_gb,peak_gb,seconds,exit,host\nd,ep1_s2,1,1,100,0,m\nd,ep1_s3,1,1,110,0,m\nd,ep2_s1,1,1,120,0,m\n")
        #expect(PastRuns.heavy("ep7_s4", in: Ledger.runs(rows)) == [100, 110, 120] && PastRuns.heavy("ep7", in: Ledger.runs(rows)).isEmpty)
        // Two hours of shot-12 itself, then five one-minute shots: the next shot-12 goes by its own two (T233, T351). Two of a like name lend none.
        let runs = PastRuns([("shot-12", 3_600.0), ("shot-12", 3_500.0)].map { JobRun(name: $0, folder: "/f", seconds: $1, exit: 0, ended: .distantPast) }
            + (1...5).map { JobRun(name: "shot-\($0)", folder: "/f", seconds: 60, exit: 0, ended: .distantPast) })
        #expect(PastRuns(Array(shots.prefix(2))).of("shot-14", in: Self.sinew).isEmpty)
        #expect(runs.of("shot-12", in: "/f") == [3_600, 3_500] && runs.of("shot-9", in: "/f") == [60, 60, 60, 60, 60] && runs.of("shot-9", in: "/f", alike: false).isEmpty)
        #expect(PastRuns.numbered("ep10_finals4") == "ep\0_finals\0" && PastRuns.numbered("suite") == nil)
    }

    @Test func heavyRunsLedgerIsReadByTheSameRule() {
        let heavy = ["suite": [100.0, 110, 120, 130, 140, 150], "few": [1.0, 2]]
        #expect(PastRuns.heavy("suite", in: heavy) == [110, 120, 130, 140, 150] && PastRuns.heavy("few", in: heavy) == [1, 2] && PastRuns.heavy("none", in: heavy).isEmpty)
        let rows = Ledger.parse("date,name,need_gb,peak_gb,seconds,exit,host\n" + (1...7).map { "d,a,1,1,\($0),0,m\n" }.joined() + "d,a,1,1,99,1,m\nd,b,1,1,0,0,m\n")
        #expect(Ledger.runs(rows) == ["a": [3, 4, 5, 6, 7]])
    }

    /// By the middle of all five, 21 of 100 moments of a run had no time: it was past the middle and not yet at an end (2,050 real runs, 2026-12-23).
    @Test func theTimeLeftIsOfTheRunsThatLastedLonger() {
        let runs = [600.0, 660, 720, 900, 1500]
        #expect(TimeLeft.of(runs, worked: 0) == .about(720) && TimeLeft.of(runs, worked: 300) == .about(420))
        #expect(TimeLeft.of(runs, worked: 700) == .about(200), "720, 900 and 1500 lasted longer")
        #expect(TimeLeft.of(runs, worked: 1_000) == .about(500) && TimeLeft.of(runs, worked: 1_500) == .past(typical: 720))
        #expect(TimeLeft.of(runs, worked: nil) == .unknown && TimeLeft.of([], worked: 5) == .unknown)
        #expect(PastRuns.middle([4, 1, 3, 2]) == 2.5 && PastRuns.middle([]) == nil)
    }

    @Test func theMacIsFreeWhenTheLastOfThemEnds() {
        #expect(AllDone.seconds(left: [360, 420, 4_740], waiting: [240]) == 4_740, "the page he was shown")
        #expect(AllDone.seconds(left: [300, 900], waiting: [600, 600]) == 1_500, "the first to end makes room, then one after another")
        #expect(AllDone.seconds(left: [], waiting: [60, 30]) == 90 && AllDone.seconds(left: [], waiting: []) == 0)
        #expect(AllDone.seconds(left: [300, nil], waiting: []) == nil && AllDone.seconds(left: [300], waiting: [nil]) == nil, "one without an end: no time at all")
    }

    // MARK: - The rows' times

    typealias C = JobCardsTests
    static func row(_ job: JobCards.Row.Job, _ standing: JobCards.Row.Standing = .running) -> JobCards.Row { .init(job: job, standing: standing, from: nil) }

    @Test func aRowsTimeComesFromItsFramesOrItsOwnRuns() {
        let gate = GateState.Job(id: "g", name: "suite", pid: 20, gpu: false, needRAM: 1, grantedAt: C.ago(900), paused: false, folder: Self.sinew)
        func held(_ item: WorkItem, _ name: String, for seconds: Double) -> WorkItem {
            var item = item
            item.heavy = HeavyHold(name: name, began: C.ago(seconds))
            return item
        }
        let times = JobTimes(past: Self.past([600, 660, 720]), heavyRuns: ["trellis": [100, 100, 100], "x": [7, 7, 7]], renderHolds: [63: HeavyHold(name: "trellis", began: C.ago(40))],
                             granted: [gate], gateWorked: { $0 == 20 ? 240 : nil },
                             pausedFor: { $0.pid == 21 ? 30 : 0 }, renderPausedFor: { $0 == 60 ? 200 : 0 }, now: C.now)
        #expect(times.left(Self.row(.work(C.job(20, "heavy's name", nil, ran: 900, gate: true)))) == .about(420), "240 s of its 900 were work; the rest it stood paused")
        #expect(times.left(Self.row(.work(held(C.job(21, "trellis", nil, ran: 3_660), "trellis", for: 60)))) == .about(70), "heavy-run's: an hour of waiting for memory, then 60 s, 30 of them paused")
        #expect(times.worked(Self.row(.work(held(C.job(21, "trellis", nil, ran: 3_660), "trellis", for: 60)))) == 30)
        #expect(times.left(Self.row(.work(C.job(22, "x", nil, ran: 1)))) == .unknown, "a command that only shares a heavy job's name")
        #expect(times.left(Self.row(.render(C.render(60, "r", started: 1_200, done: 100), step: nil))) == .about(2_250), "1,000 s of work gave 100 of 325 frames")
        #expect(times.left(Self.row(.render(C.render(61, "r", done: 325), step: nil))) == .unknown && times.left(Self.row(.render(C.render(61, "r", done: 0), step: nil))) == .unknown)
        // Frames nobody counts: by its own name's runs, and never by a step's that is one of many.
        #expect(times.left(Self.row(.render(C.render(62, "script", frames: "", done: nil), step: C.job(20, "suite", nil, gate: true)))) == .unknown)
        #expect(times.left(Self.row(.render(C.render(62, "suite", frames: "", started: 300, done: nil), step: C.job(20, "suite", nil, gate: true)))) == .about(420), "its step's 240 s, by the gate's clock")
        #expect(times.left(Self.row(.render(C.render(63, "trellis", frames: "", started: 4_000, done: nil), step: nil))) == .about(60))
        // T224: all frames are written and it works on: what its earlier runs say, or nothing.
        #expect(times.left(Self.row(.render(C.render(62, "suite", started: 900, done: 325), step: C.job(20, "suite", nil, gate: true)))) == .about(420))
        #expect(times.left(Self.row(.render(C.render(63, "trellis", done: 325), step: nil))) == .about(60))
        #expect(times.typical(Self.row(.waiting(.init(id: "w", name: "suite", place: 1, wait: nil, folder: Self.sinew), place: 1), .waiting)) == 660)
        #expect(times.worked(Self.row(.waiting(.init(id: "w", name: "suite", place: 1, wait: nil), place: 1), .waiting)) == nil)
        #expect(times.left(Self.row(.starting(.init(id: "s", name: "suite", pid: nil, gpu: false, needRAM: 1, grantedAt: C.ago(5), paused: false, folder: Self.sinew)))) == .about(655))
    }

    /// T224: heavy-run's ledger knows no project. A first "build" at the gate had "about 1h left" from another project's three.
    @Test func aGateJobIsNotTimedByAnotherProjectsRuns() {
        let gate = GateState.Job(id: "g", name: "build", pid: 20, gpu: false, needRAM: 1, grantedAt: C.ago(60), paused: false, folder: Self.sinew)
        let times = JobTimes(heavyRuns: ["build": [3_600, 3_600, 3_600]], granted: [gate], gateWorked: { _ in 60 }, now: C.now)
        #expect(times.left(Self.row(.work(C.job(20, "build", nil, ran: 60, gate: true)))) == .unknown)
        #expect(times.typical(Self.row(.waiting(.init(id: "w", name: "build", place: 1, wait: nil, folder: Self.sinew), place: 1), .waiting)) == nil)
        var heavy = C.job(20, "build", nil, ran: 60, gate: true)
        heavy.heavy = HeavyHold(name: "build", began: C.ago(50))
        #expect(times.left(Self.row(.work(heavy))) == .about(3_550), "heavy-run runs this one")
        // The heavy job that waits for memory, and one with nothing but its reservation.
        let lock = HeavyLock(json: ["pid": 501, "name": "build", "need_gb": 24, "phase": "waiting", "t": C.ago(3_000).timeIntervalSince1970])!
        #expect(times.typical(Self.row(.heavy(lock), .waiting)) == 3_600 && times.left(Self.row(.heavy(lock))) == .unknown)
    }

    /// T235: under both wrappers its own runs in one ledger are asked before a like name's in the other are lent: after two hours of shot-12 the next was "past its typical 1m".
    @Test func itsOwnRunsInOneLedgerHaveASayInTheOther() throws {
        func left(own: [Double], like: [Double], heavyOwn: [Double], heavyLike: [Double], step: String? = "shot-12") -> TimeLeft {
            let gate = GateState.Job(id: "g", name: "shot-12", pid: 20, gpu: false, needRAM: 1, grantedAt: C.ago(600), paused: false, folder: Self.sinew)
            let past = PastRuns(own.map { Self.run("shot-12", $0) } + like.map { Self.run("shot-7", $0) })
            var job = C.job(20, "shot-12", nil, ran: 600, gate: true)
            job.heavy = step.map { HeavyHold(name: $0, began: C.ago(600)) }
            let times = JobTimes(past: past, heavyRuns: [step ?? "shot-12": heavyOwn, "shot-\0": heavyLike].filter { !$0.value.isEmpty }, granted: [gate], gateWorked: { _ in 600 }, now: C.now)
            return times.left(Self.row(.work(job)))
        }
        #expect(left(own: [3_600, 3_500], like: [], heavyOwn: [], heavyLike: [60, 60, 60, 60, 60]) == .about(2_950))
        #expect(left(own: [], like: [60, 60, 60], heavyOwn: [3_600, 3_500], heavyLike: []) == .about(2_950))
        #expect(left(own: [3_600], like: [], heavyOwn: [], heavyLike: [3_000, 3_100, 3_200]) == .about(3_000), "its own one before a like name's three (T351)")
        #expect(left(own: [900], like: [], heavyOwn: [1_200, 1_260, 1_320], heavyLike: []) == .about(660) && left(own: [900], like: [], heavyOwn: [1_200, 1_260], heavyLike: []) == .about(300),
                "the ledger that knows three runs of it, else Steinra's own (T351)")
        #expect(left(own: [], like: [60, 60, 60, 60, 60], heavyOwn: [900, 900, 900], heavyLike: []) == .about(300), "three of its own win, in whichever ledger")
        #expect(left(own: [900, 900, 900], like: [], heavyOwn: [], heavyLike: [60, 60, 60]) == .about(300))
        #expect(left(own: [], like: [3_000, 3_000, 3_000], heavyOwn: [100, 100], heavyLike: [], step: "trellis") == .about(2_400), "a step's own runs say nothing of the script around it")
        #expect(left(own: [], like: [900, 900, 900], heavyOwn: [100, 100], heavyLike: [], step: nil) == .unknown, "its own name in heavy-run's ledger, though that does not run it now: a wrong time costs trust, none does not (T239)")
        // The rows of one ledger alone ask the other too: "then about 1m" stood under a job of an hour.
        let long = PastRuns([3_600, 3_500].map { Self.run("shot-12", $0) }), times = JobTimes(past: PastRuns([60, 60, 60].map { Self.run("shot-7", $0) }), heavyRuns: ["shot-12": [3_600, 3_500]], now: C.now)
        let waits = Self.row(.waiting(.init(id: "w", name: "shot-12", place: 1, wait: nil, folder: Self.sinew), place: 1), .waiting), starts = GateState.Job(id: "s", name: "shot-12", pid: nil, gpu: false, needRAM: 1, grantedAt: C.ago(5), paused: false, folder: Self.sinew)
        #expect(times.typical(waits) == nil && times.left(Self.row(.starting(starts))) == .unknown && JobTimes(past: PastRuns([60, 60, 60].map { Self.run("shot-7", $0) }), now: C.now).typical(waits) == 60)
        let lock = HeavyLock(json: ["pid": 501, "name": "shot-12", "need_gb": 24, "phase": "waiting", "t": C.ago(3_000).timeIntervalSince1970])!, held = try #require(Reservation(json: ["pid": 5, "name": "shot-12", "need_gb": 8, "used_gb": 2]))
        let heavy = JobTimes(past: long, heavyRuns: ["shot-\0": [60, 60, 60]], now: C.now)
        #expect(heavy.typical(Self.row(.heavy(lock), .waiting)) == nil && heavy.typical(Self.row(.reserved(held))) == nil && JobTimes(heavyRuns: ["shot-\0": [60, 60, 60]], now: C.now).typical(Self.row(.heavy(lock), .waiting)) == 60)
    }

    /// "Mac free in 0m" stood there while a script put 325 frames together (T224).
    @Test func aRenderWithAllItsFramesStillKeepsTheMacBusy() {
        let times = JobTimes(now: C.now), page = C.cards([], renders: [C.render(60, "ep10", done: 325)])
        #expect(page.running == 1 && times.allDone(page) == nil)
    }

    /// The tile counts what works: not a server nobody asks, a job he paused, one set for the night, or the Claude app.
    @Test func theTileCountsTheJobsThatWork() {
        let gate = GateState.Job(id: "g", name: "suite", pid: 20, gpu: false, needRAM: 1, grantedAt: C.ago(100), paused: false, folder: Self.sinew)
        let times = JobTimes(past: Self.past([600, 600, 600]), granted: [gate], gateWorked: { $0 == 20 ? 100 : nil }, now: C.now)
        func free(_ work: [WorkItem], waiting: [GateState.Waiting] = [], paused: Set<Int32> = []) -> TimeInterval? { times.allDone(C.cards(work, waiting: waiting, paused: paused)) }
        let suite = C.job(20, "suite", nil, ran: 100, gate: true), server = C.job(30, "vite", nil, cpu: 0.2), busy = C.job(31, "train", nil, cpu: 80)
        #expect(free([suite, server]) == 500 && free([suite, busy]) == nil && free([suite, busy], paused: [31]) == 500)
        #expect(free([suite, C.job(32, "just seen", nil, cpu: nil)]) == nil, "what nobody has measured may work")
        #expect(free([WorkItem(kind: .claudeApp, name: "Claude", detail: "", cpuPercent: 90, bytes: 1, started: nil, pid: 90)]) == 0)
        let line = GateState.Waiting(id: "w", name: "suite", place: 1, wait: nil, folder: Self.sinew), night = GateState.Waiting(id: "n", name: "never ran", place: 2, wait: .timed(at: C.now + 9_000))
        #expect(free([suite], waiting: [line]) == 1_100 && free([suite], waiting: [line, night]) == 1_100)
        #expect(free([suite], waiting: [GateState.Waiting(id: "o", name: "never ran", place: 1, wait: nil)]) == nil)
        #expect(free([suite], waiting: [GateState.Waiting(id: "o", name: "never ran", place: 1, wait: nil, isStopped: true)]) == 500, "one stopped with Ctrl-Z keeps the Mac busy with nothing (T233)")
    }
}
