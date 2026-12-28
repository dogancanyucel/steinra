import Foundation
import Testing
@testable import PulseCore

/// T44 (owner, 2026-11-20: "AI agents should be able to set timer jobs in this app"; "no approval, only shown, and a job
/// that is set is told as a notification"; one-off, outlives Steinra quit, not a restart — DECISIONS 2026-11-20 T44).
@Suite struct TimedJobTests {
    static let t0 = GateTests.t0
    static let gb = GateTests.gb

    static func timed(_ id: String, asked: TimeInterval, at: TimeInterval, gb need: UInt64 = 4) -> GateRequest {
        var r = GateTests.request(id, at: asked, gb: need)
        r.startAfter = t0 + at
        return r
    }

    @Test func aTimedJobDoesNotStartBeforeItsTimeEvenWithRoom() {
        let job = Self.timed("night", asked: 0, at: 3600)
        #expect(Gate.next(waiting: [job], running: [], reading: GateTests.reading(), now: Self.t0 + 3599)
                == .wait("night", .timed(at: Self.t0 + 3600)))
        #expect(Gate.next(waiting: [job], running: [], reading: GateTests.reading(), now: Self.t0 + 3600) == .grant("night"))
    }

    /// Before its time My jobs says when it starts, not what it would wait for now: "needs 16 GB" at 23:40 for a job
    /// set for 03:00 reads as a job stuck on memory.
    @Test func beforeItsTimeTheReasonIsItsTimeEvenWithoutRoom() {
        let job = Self.timed("night", asked: 0, at: 3600, gb: 12)
        #expect(Gate.reasons(waiting: [job], running: [], reading: GateTests.reading(freeGB: 2), now: Self.t0 + 10)
                == ["night": .timed(at: Self.t0 + 3600)])
    }

    @Test func atItsTimeItStillWaitsForRoom() {
        let job = Self.timed("night", asked: 0, at: 60, gb: 12)
        guard case .wait("night", .memory) = Gate.next(waiting: [job], running: [], reading: GateTests.reading(freeGB: 10),
                                                       now: Self.t0 + 61) else {
            Issue.record("a due timed job without room must wait for memory")
            return
        }
    }

    /// Set last night for 03:00, it does not jump a job asked at 02:59 that has waited for room since.
    @Test func aDueTimedJobQueuesByItsTimeNotByWhenItWasSet() {
        let timed = Self.timed("night", asked: 0, at: 100)
        let asked = GateTests.request("build", at: 50, gb: 4)
        #expect(Gate.next(waiting: [timed, asked], running: [], reading: GateTests.reading(), now: Self.t0 + 200) == .grant("build"))
        #expect(Gate.places(waiting: [timed, asked]) == ["build": 1, "night": 2])
    }

    /// Before its time it is not the line's first: a job asked after it is not held for it.
    @Test func aTimedJobBeforeItsTimeHoldsNobody() {
        let timed = Self.timed("night", asked: 0, at: 7200)
        let later = GateTests.request("build", at: 10, gb: 4)
        #expect(Gate.next(waiting: [timed, later], running: [], reading: GateTests.reading(), now: Self.t0 + 660)
                == .grant("build"))
    }

    /// Come due and without room, it holds no later job that fits, like any first in the line (owner, 2026-12-14).
    @Test func aDueTimedJobWithoutRoomHoldsNoJobThatFits() {
        let first = Self.timed("big", asked: 0, at: 100, gb: 30)
        let small = GateTests.request("small", at: 150, gb: 2)
        let now = Self.t0 + 650
        #expect(Gate.next(waiting: [first, small], running: [], reading: GateTests.reading(freeGB: 10), now: now) == .grant("small"))
    }

    @Test func whileSteinraIsGoneATimedJobWaitsUntilItsTimeThenReopensIt() {
        let at = Self.t0 + 100
        #expect(Gate.whileStale(startAfter: at, state: nil, now: Self.t0 + 99, reopens: 0) == .keepWaiting)
        #expect(Gate.whileStale(startAfter: at, state: nil, now: Self.t0 + 100, reopens: 0) == .reopen)
        #expect(Gate.whileStale(startAfter: at, state: nil, now: Self.t0 + 100, reopens: Gate.maxReopens) == .countDown)
    }

    static func closed(_ by: GateState.ClosedBy?, at seconds: TimeInterval) -> GateState {
        GateState(time: t0 + seconds, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [], closedBy: by)
    }

    /// T343, 03:10 on 2026-12-28: one look hung for four minutes, and a job was refused as if there were no Steinra, which ran on.
    @Test func aSteinraThatRunsAndGivesNoSignIsWaitedFor() {
        let app = JobKey(pid: 61460, started: Self.t0 - 9000)
        var state = Self.closed(nil, at: 0)
        func does(_ at: TimeInterval, alive: Bool = true) -> Gate.WhileStale { Gate.whileStale(startAfter: nil, state: state, now: Self.t0 + at, reopens: 0) { $0 == app && alive } }
        #expect(does(30) == .reopen, "a state that does not say who wrote it")
        state.app = app
        #expect(does(30) == .slow && does(Gate.slowFor - 1) == .slow && does(Gate.slowFor) == .reopen, "a quarter of an hour, not for ever")
        #expect(does(30, alive: false) == .reopen, "it crashed")
        state.closedBy = .owner
        #expect(does(30) == .end, "his Quit is his word, whatever still runs")
    }

    /// T90 (owner 2026-11-29: My jobs must always run): a crash or End task writes nothing, so a job waiting for room
    /// opens Steinra again, a few times at most for a Steinra that dies on every start.
    @Test func aJobWaitingForRoomReopensSteinraAfterACrashAtMostThreeTimes() {
        let crashed = Self.closed(nil, at: 0)
        for n in 0..<Gate.maxReopens {
            #expect(Gate.whileStale(startAfter: nil, state: crashed, now: Self.t0 + 30, reopens: n) == .reopen)
        }
        #expect(Gate.whileStale(startAfter: nil, state: crashed, now: Self.t0 + 30, reopens: Gate.maxReopens) == .countDown)
        #expect(Gate.whileStale(startAfter: nil, state: nil, now: Self.t0, reopens: 0) == .reopen, "never ran: open it")
    }

    /// The owner's Quit, which asked first, ends the wait at once; a script's quit leaves Steinra to the script a while.
    @Test func theOwnersQuitEndsTheWaitAndAScriptsQuitHoldsItForTheGrace() {
        let owner = Self.closed(.owner, at: 10)
        #expect(Gate.whileStale(startAfter: nil, state: owner, now: Self.t0 + 11, reopens: 0) == .end)
        let script = Self.closed(.backSoon, at: 10)
        #expect(Gate.whileStale(startAfter: nil, state: script, now: Self.t0 + 10 + Gate.backSoonGrace - 1, reopens: 0) == .keepWaiting)
        #expect(Gate.whileStale(startAfter: nil, state: script, now: Self.t0 + 10 + Gate.backSoonGrace, reopens: 0) == .reopen)
        #expect(!owner.isFresh(now: Self.t0 + 10), "a closed Steinra's last state is not fresh, however new")
    }

    /// A timed job set before the owner quit still opens Steinra at its time (T44); one already due when he quit ends.
    @Test func theOwnersQuitBeforeATimedJobsTimeDoesNotEndIt() {
        let owner = Self.closed(.owner, at: 50)
        #expect(Gate.whileStale(startAfter: Self.t0 + 100, state: owner, now: Self.t0 + 60, reopens: 0) == .keepWaiting)
        #expect(Gate.whileStale(startAfter: Self.t0 + 100, state: owner, now: Self.t0 + 100, reopens: 0) == .reopen)
        #expect(Gate.whileStale(startAfter: Self.t0 + 40, state: owner, now: Self.t0 + 60, reopens: 0) == .end)
    }

    /// The preview's ⏻ asks first while a quit would end an agent's wait (T90): not for a timed job before its time,
    /// which outlives the quit (T44), nor for one the owner already cancelled.
    @Test func theOwnersQuitCountsOnlyTheWaitsItWouldEnd() {
        let waits: [GateState.Waiting] = [
            .init(id: "room", name: "j", place: 1, wait: .memory(need: 1, available: 0, startsAt: 1)),
            .init(id: "next", name: "j", place: 2, wait: nil),
            .init(id: "timed", name: "j", place: 3, wait: .timed(at: Self.t0 + 100)),
            .init(id: "cancelledHere", name: "j", place: 4, wait: nil),
            .init(id: "cancelledOnDisk", name: "j", place: 5, wait: nil),
        ]
        let state = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: waits, running: [],
                              cancelled: ["cancelledOnDisk"])
        #expect(state.endedByOwnerQuit(cancelled: ["cancelledHere"]) == 2)
        let onlyTimed = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [waits[2]], running: [])
        #expect(onlyTimed.endedByOwnerQuit(cancelled: []) == 0, "nothing to ask: ⏻ quits at once")
    }

    @Test func aTimedJobBeforeItsTimeDoesNotWaitForRoom() {
        func state(_ waits: [GateWait?]) -> GateState {
            GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil,
                      waiting: waits.enumerated().map { GateState.Waiting(id: "\($0)", name: "j", place: $0 + 1, wait: $1) },
                      running: [])
        }
        #expect(!state([]).waitsForRoom)
        #expect(!state([.timed(at: Self.t0 + 60)]).waitsForRoom)
        #expect(state([.timed(at: Self.t0 + 60), nil]).waitsForRoom)
        #expect(state([.gpuBusy(percent: 90)]).waitsForRoom)
    }

    // MARK: the time an agent gives

    static let warsaw: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()

    static func local(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = warsaw.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: text)!
    }

    @Test func aClockTimeIsItsNextMinute() {
        let now = Self.local("2026-11-20 23:40:10")
        #expect(Gate.startTime("03:00", now: now, calendar: Self.warsaw) == .success(Self.local("2026-11-21 03:00:00")))
        #expect(Gate.startTime("23:50", now: now, calendar: Self.warsaw) == .success(Self.local("2026-11-20 23:50:00")))
        // The minute that is running now has begun: its next is tomorrow's.
        #expect(Gate.startTime("23:40", now: now, calendar: Self.warsaw) == .success(Self.local("2026-11-21 23:40:00")))
    }

    @Test func aDateIsLocalUnlessItNamesItsZone() {
        let now = Self.local("2026-11-20 23:40:00")
        #expect(Gate.startTime("2026-11-21T03:00", now: now, calendar: Self.warsaw) == .success(Self.local("2026-11-21 03:00:00")))
        #expect(Gate.startTime("2026-11-21 03:00:30", now: now, calendar: Self.warsaw) == .success(Self.local("2026-11-21 03:00:30")))
        #expect(Gate.startTime("2026-11-21T02:00:00Z", now: now, calendar: Self.warsaw) == .success(Self.local("2026-11-21 03:00:00")))
    }

    @Test func aWrongPastOrFarTimeIsRefused() {
        let now = Self.local("2026-11-20 23:40:00")
        for text in ["25:00", "3pm", "tomorrow", "", "2026-13-01T00:00", "12:60"] {
            #expect(Gate.startTime(text, now: now, calendar: Self.warsaw) == .failure(.notATime), "\(text)")
        }
        #expect(Gate.startTime("2026-11-20T23:00", now: now, calendar: Self.warsaw) == .failure(.past))
        // T276: the same moment on a Mac that counts its years otherwise.
        for id in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura, .persian] {
            var other = Calendar(identifier: id)
            other.timeZone = Self.warsaw.timeZone
            #expect(Gate.startTime("2026-11-21T03:00", now: now, calendar: other) == .success(Self.local("2026-11-21 03:00:00")), "\(id)")
            #expect(Gate.startTime("03:00", now: now, calendar: other) == .success(Self.local("2026-11-21 03:00:00")), "\(id)")
        }
        #expect(Gate.startTime("2026-11-27T23:40", now: now, calendar: Self.warsaw) == .success(Self.local("2026-11-27 23:40:00")))
        #expect(Gate.startTime("2026-11-27T23:41", now: now, calendar: Self.warsaw) == .failure(.tooFar))
    }

    // MARK: the owner's notice

    @Test func eachTimedJobIsToldOnceAndNoneAgainAfterARelaunch() {
        let a = TimedJob(id: "a", name: "render", at: Self.t0), b = TimedJob(id: "b", name: "model", at: Self.t0)
        var notices = TimedNotices(last: nil)
        // The first look learns what was set before Steinra started: those were told already.
        #expect(notices.toTell([a]).isEmpty)
        #expect(notices.toTell([a, b]) == [b])
        #expect(notices.toTell([a, b]).isEmpty)
        #expect(notices.toTell([b]).isEmpty)
        let alert = TimedNotices.alert(b, now: Self.t0)
        #expect(alert.kind == .timedJob && alert.key == "timed-b" && alert.facts == .timedJob(job: "model", at: Self.t0))
    }

    /// T205: set in the seconds between the last Steinra's last look and its closing mark, or while none ran, a job was taken for told: the
    /// last state's own list says which were.
    @Test func aJobTheLastSteinraNeverListedIsTold() {
        func job(_ id: String) -> TimedJob { TimedJob(id: id, name: id, at: Self.t0 + 9000) }
        var last = GateState(time: Self.t0 + 3, availableRAM: nil, pressure: .unknown, gpuBusy: nil,
                             waiting: [.init(id: "told", name: "told", place: 1, wait: .timed(at: Self.t0 + 9000))], running: [])
        last.closedBy = .backSoon
        var notices = TimedNotices(last: last)
        #expect(notices.toTell([job("told"), job("between"), job("away")]).map(\.id) == ["between", "away"])
        #expect(notices.toTell([job("told"), job("between"), job("later")]).map(\.id) == ["later"])
        var first = TimedNotices(last: nil)
        #expect(first.toTell([job("told")]).isEmpty, "a first start learns what is there")
    }

    /// T205: when the next look must not go by an old process list.
    @Test func aLookThatDecidesReadsAFreshList() {
        func state(_ wait: GateWait?, paused: Bool = false) -> GateState {
            GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: wait.map { [.init(id: "w", name: "w", place: 1, wait: $0)] } ?? [],
                      running: [.init(id: "r", name: "r", pid: 1, gpu: true, needRAM: 1, grantedAt: Self.t0, paused: paused)])
        }
        #expect(!state(nil).wantsFreshList(asked: ["r"], now: Self.t0))
        #expect(state(nil).wantsFreshList(asked: ["r", "new"], now: Self.t0), "nobody has judged it yet")
        #expect(state(nil, paused: true).wantsFreshList(asked: ["r"], now: Self.t0) && state(.gamerMode).wantsFreshList(asked: ["r", "w"], now: Self.t0))
        #expect(!state(nil, paused: true).wantsFreshList(asked: ["r"], now: Self.t0, listTellsPauses: false), "the Mac's kernel says so")
        let timed = state(.timed(at: Self.t0 + 60))
        #expect(!timed.wantsFreshList(asked: ["r", "w"], now: Self.t0) && timed.wantsFreshList(asked: ["r", "w"], now: Self.t0 + 60), "its time has come")
    }

    @Test func theNoticeIsNotCountedAsTroubleInTheWeeklyReport() {
        let notice = TimedNotices.alert(TimedJob(id: "a", name: "render", at: Self.t0), now: Self.t0)
        let leak = Alert(kind: .leak, key: "leak:1:2", facts: nil, time: Self.t0)
        let report = WeeklyReportBuilder.build(now: Self.t0 + 60, records: [], scans: [], alerts: [notice, leak])
        #expect(report.alerts == [.leak: 1], "\(report.alerts)")
    }
}
