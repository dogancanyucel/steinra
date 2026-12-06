import Foundation
import Testing
@testable import PulseCore

@Suite struct AlertsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    @Test func pressureFiresOnlyAfterThirtySecondsOfRed() {
        var e = AlertEngine()
        #expect(e.evaluate(.init(pressure: .critical), now: at(0)).isEmpty)
        #expect(e.evaluate(.init(pressure: .critical), now: at(25)).isEmpty)
        let browsers = GroupMemory(group: .browsers, bytes: 6_657_199_309)
        let fired = e.evaluate(.init(pressure: .critical, biggestGroup: browsers), now: at(30))
        #expect(fired.map(\.kind) == [.pressure])
        #expect(fired[0].facts == .pressure(redSeconds: 30, biggest: browsers))
    }

    @Test func aBreakInTheRedRestartsTheThirtySeconds() {
        var e = AlertEngine()
        _ = e.evaluate(.init(pressure: .critical), now: at(0))
        _ = e.evaluate(.init(pressure: .warning), now: at(20))
        #expect(e.evaluate(.init(pressure: .critical), now: at(25)).isEmpty)
        #expect(e.evaluate(.init(pressure: .critical), now: at(50)).isEmpty)   // red since 25 s: 25 s, not 50
        #expect(e.evaluate(.init(pressure: .critical), now: at(55)).count == 1)
    }

    /// A failed read is not red: it must not carry a streak across it.
    @Test func unknownPressureBreaksTheStreak() {
        var e = AlertEngine()
        _ = e.evaluate(.init(pressure: .critical), now: at(0))
        _ = e.evaluate(.init(pressure: .unknown), now: at(20))
        #expect(e.evaluate(.init(pressure: .critical), now: at(31)).isEmpty)
    }

    @Test func diskUnderFifteenPercentFires() {
        var e = AlertEngine()
        let total: UInt64 = 1_000_000_000_000
        #expect(e.evaluate(.init(pressure: .normal, diskFree: 150_000_000_000, diskTotal: total), now: at(0)).isEmpty)
        let fired = e.evaluate(.init(pressure: .normal, diskFree: 149_000_000_000, diskTotal: total), now: at(60))
        #expect(fired.map(\.kind) == [.disk])
        #expect(fired[0].facts == .disk(percentFree: 14, free: 149_000_000_000, total: total))
    }

    /// Edge-triggered: a disk that stays low rings once, not every hour.
    @Test func aConditionThatStaysTrueRingsOnce() {
        var e = AlertEngine()
        let low = AlertInput(pressure: .normal, diskFree: 10, diskTotal: 100)
        #expect(e.evaluate(low, now: at(0)).count == 1)
        #expect(e.evaluate(low, now: at(3 * 3600)).isEmpty)
    }

    @Test func atMostOncePerHourWhenTheConditionComesBack() {
        var e = AlertEngine()
        let low = AlertInput(pressure: .normal, diskFree: 10, diskTotal: 100)
        let ok = AlertInput(pressure: .normal, diskFree: 50, diskTotal: 100)
        #expect(e.evaluate(low, now: at(0)).count == 1)
        _ = e.evaluate(ok, now: at(600))
        #expect(e.evaluate(low, now: at(1200)).isEmpty)          // back within the hour: silent
        _ = e.evaluate(ok, now: at(3000))
        #expect(e.evaluate(low, now: at(3700)).count == 1)       // back after the hour: rings
    }

    /// The log seeds the hour: Pulse relaunched ten minutes after an alert does not ring again.
    @Test func aRelaunchInsideTheHourStaysQuiet() {
        let old = Alert(kind: .disk, key: "disk", facts: nil, time: at(0))
        var e = AlertEngine(recent: [old])
        #expect(e.evaluate(.init(pressure: .normal, diskFree: 10, diskTotal: 100), now: at(600)).isEmpty)
        var fresh = AlertEngine(recent: [old])
        #expect(fresh.evaluate(.init(pressure: .normal, diskFree: 10, diskTotal: 100), now: at(3601)).count == 1)
    }

    @Test func jobOverItsMemoryFires() {
        var e = AlertEngine()
        let within = RunningJob(name: "trellis", needGB: 24, usedGB: 24, started: at(0), typicalSeconds: nil)
        #expect(e.evaluate(.init(pressure: .normal, job: within), now: at(10)).isEmpty)
        var over = within
        over.usedGB = 26.5
        let fired = e.evaluate(.init(pressure: .normal, job: over), now: at(20))
        #expect(fired.map(\.key) == ["jobMemory:trellis"])
        #expect(fired[0].facts == .jobMemory(job: "trellis", usedGB: 26.5, needGB: 24))
    }

    @Test func jobRunningOverOneAndAHalfTimesItsMedianFires() {
        var e = AlertEngine()
        let job = RunningJob(name: "blender-final", needGB: 8, usedGB: 4, started: at(0), typicalSeconds: 600)
        #expect(e.evaluate(.init(pressure: .normal, job: job), now: at(900)).isEmpty)   // exactly 1.5 × is not over
        let fired = e.evaluate(.init(pressure: .normal, job: job), now: at(901))
        #expect(fired.map(\.key) == ["jobTime:blender-final"])
        #expect(fired[0].facts == .jobTime(job: "blender-final", elapsedSeconds: 901, typicalSeconds: 600))
    }

    /// No ledger history means nothing to compare with — no alert, rather than a guess.
    @Test func jobWithoutHistoryNeverGetsATimeAlert() {
        var e = AlertEngine()
        let job = RunningJob(name: "new-job", needGB: 8, usedGB: nil, started: at(0), typicalSeconds: nil)
        #expect(e.evaluate(.init(pressure: .normal, job: job), now: at(86_400)).isEmpty)
    }

    /// "Alerts — last 7 days": judged against now, not against the latest alert.
    @Test func thePageListsOnlyTheLastSevenDaysNewestFirst() {
        func a(_ days: Double) -> Alert { Alert(kind: .disk, key: "disk", facts: nil, time: at(-days * 86_400)) }
        let list = [a(8), a(1), a(6.9), a(30)]
        #expect(AlertEngine.lastWeek(list, now: t0).map(\.time) == [at(-86_400), at(-6.9 * 86_400)])
        #expect(AlertEngine.lastWeek([a(8)], now: t0).isEmpty, "a quiet week shows no alert, not last month's")
    }

    /// The log keeps facts since T20; a line written before keeps its English words and still reads (alerts.jsonl).
    @Test func aLineFromBeforeTheFactsStillDecodes() throws {
        let old = #"{"kind":"disk","key":"disk","title":"Startup disk is 9 % free","body":"x","time":800000000}"#
        let a = try JSONDecoder().decode(Alert.self, from: Data(old.utf8))
        #expect(a.facts == nil && a.title == "Startup disk is 9 % free")
        let new = Alert(kind: .disk, key: "disk", facts: .disk(percentFree: 9, free: 9, total: 100), time: at(0))
        #expect(try JSONDecoder().decode(Alert.self, from: JSONEncoder().encode(new)) == new)
    }
}
