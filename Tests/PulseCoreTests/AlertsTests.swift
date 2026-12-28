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

    /// T266, the owner's laptop on 2026-12-24: Unreal came at 06:36:25 and held 14 GB a minute later. The notice of 06:37:23 named Claude, by a list 59 s old.
    @Test func theRedNoticeNamesWhatHoldsTheMemoryNow() {
        let claude = GroupMemory(group: .claude, bytes: 1_936_195_584), unreal = GroupMemory(group: .blenderUnreal, bytes: 7_300_000_000)
        var e = AlertEngine(), list: (at: Date, biggest: GroupMemory)?, fired: [Alert] = [], reads = 0
        // Two seconds a tick, as the strip's; what a tick reads the next one knows. Unreal passes Claude at 12 s, and memory is red from 28 s on.
        for t in stride(from: 0.0, through: 58, by: 2) {
            let pressure: PressureLevel = t >= 28 ? .critical : .normal
            fired += e.evaluate(.init(pressure: pressure, biggestGroup: list?.biggest), now: at(t))
            if AlertEngine.wantsList(readAt: list?.at, pressure: pressure, now: at(t)) { list = (at(t), t < 12 ? claude : unreal); reads += 1 }
        }
        #expect(fired.map(\.facts) == [.pressure(redSeconds: 30, biggest: unreal)])
        #expect(reads == 5, "one as it began, then one every eight seconds of the red: \(reads)")
        // Calm, the minute's own pace; a clock set back reads again.
        #expect(!AlertEngine.wantsList(readAt: at(0), pressure: .normal, now: at(58)) && AlertEngine.wantsList(readAt: at(0), pressure: .normal, now: at(60)))
        #expect(!AlertEngine.wantsList(readAt: at(0), pressure: .unknown, now: at(30)), "unread is not red")
        #expect(AlertEngine.wantsList(readAt: at(600), pressure: .normal, now: at(0)) && AlertEngine.wantsList(readAt: nil, pressure: .normal, now: at(0)))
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
        for s in stride(from: 5.0, through: 3 * 3600, by: 5) { #expect(e.evaluate(low, now: at(s)).isEmpty) }
        #expect(e.evaluate(low, now: at(9 * 3600)).isEmpty, "nor after a night asleep")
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

    /// T255: the owner's SSD from 2026-12-22 06:08 to 12-24 06:26, each time its free space went over the 15 % line of 994.61 GB or under it (minute, GB). It rang 20 times.
    @Test func aDiskAroundItsLineIsToldOfOnce() {
        let crossings: [(Double, Double)] = [
            (0, 147.42), (3, 149.47), (729, 141.94), (731, 181.89), (870, 144.25), (897, 182.40), (898, 144.73), (902, 184.64), (919, 145.42), (953, 149.37),
            (1032, 126.63), (1033, 163.70), (1038, 125.03), (1063, 167.51), (1067, 127.62), (1075, 163.58), (1082, 123.45), (1084, 163.70), (1088, 124.60), (1098,
            155.99), (1099, 117.13), (1100, 153.50), (1103, 110.76), (1111, 156.35), (1119, 116.49), (1133, 152.55), (1177, 148.69), (1206, 150.19), (1245,
            148.62), (1246, 152.18), (1362, 148.03), (1365, 150.98), (1371, 149.13), (1372, 149.36), (1376, 140.72), (1384, 177.90), (1402, 139.00), (1407,
            175.34), (1413, 135.54), (1415, 168.62), (1416, 130.47), (1442, 170.63), (1984, 130.70), (1997, 168.10), (2067, 122.66), (2080, 160.33), (2097,
            119.66), (2099, 157.89), (2116, 117.34), (2132, 150.78), (2177, 109.67), (2562, 151.17), (2734, 149.10), (2736, 149.72), (2776, 148.74), (2781,
            149.85), (2783, 144.07), (2786, 149.67), (2806, 148.65), (2837, 150.94), (2865, 148.98)
        ]
        var e = AlertEngine(), rung: [Double] = []
        for (n, (minute, gb)) in crossings.enumerated() {
            let end = n + 1 < crossings.count ? crossings[n + 1].0 : minute + 60
            for m in stride(from: minute, to: end, by: 1) {
                rung += e.evaluate(.init(pressure: .normal, diskFree: UInt64(gb * 1e9), diskTotal: 994_610_000_000), now: at(m * 60)).map { $0.time.timeIntervalSince(t0) / 60 }
            }
        }
        #expect(rung == [0, 729, 1984], "once each time it had been over the line for six hours")
    }

    /// T299: 43 GB went in six minutes at 03:02, and the notice of 03:04 ("3 %") was the last one.
    @Test func aDiskThatFillsUpIsToldOfAtOnce() throws {
        let f = DiskFall.Filling(free: 30_000_000_000, lost: 12_600_000_000, seconds: 60), writer = DiskWriter.program(name: "java", of: "Shop", bytes: 6_200_000_000)
        func disk(_ gb: Double, _ filling: DiskFall.Filling?) -> AlertInput {
            AlertInput(pressure: .normal, diskFree: UInt64(gb * 1e9), diskTotal: 1_000_000_000_000, filling: filling, writer: filling == nil ? nil : writer)
        }
        var e = AlertEngine()
        #expect(e.evaluate(disk(43, nil), now: at(0)).map(\.key) == ["diskLow"])
        let fired = e.evaluate(disk(30, f), now: at(60))
        #expect(fired.map(\.facts) == [.diskFilling(free: 30_000_000_000, total: 1_000_000_000_000, leftSeconds: 142, writer: writer)] && fired.map(\.kind) == [.disk])
        #expect(try JSONDecoder().decode(Alert.self, from: JSONEncoder().encode(fired[0])) == fired[0])
        #expect(e.evaluate(disk(5, f), now: at(65)).isEmpty, "it passes the last line on the way: told of already")
        #expect(e.evaluate(disk(44, nil), now: at(400)).isEmpty)
        // It is over in minutes: the next one is told of after ten, not after an hour.
        #expect(e.evaluate(disk(30, f), now: at(500)).isEmpty)
        #expect(e.evaluate(disk(29, f), now: at(660)).map(\.key) == ["filling"], "and one that still holds then")
        // A Steinra started in between has the log.
        var next = AlertEngine(recent: fired)
        #expect(next.evaluate(disk(30, f), now: at(300)).map(\.key).contains("filling") == false)
    }

    @Test func aFillingDiskWithRoomIsNotUnderItsLine() {
        var e = AlertEngine()
        let f = DiskFall.Filling(free: 300, lost: 60, seconds: 60)
        #expect(e.evaluate(AlertInput(pressure: .normal, diskFree: 300, diskTotal: 1000, filling: f), now: at(0)).map(\.key) == ["filling"])
        #expect(e.holding.isEmpty, "the menu bar's warning says \"under 15 %\"")
        // Its lines are told of as before once it is no longer filling.
        #expect(e.evaluate(AlertInput(pressure: .normal, diskFree: 100, diskTotal: 1000), now: at(60)).map(\.key) == ["disk"])
        #expect(e.holding == [.disk])
    }

    @Test func theLastPercentIsToldOfOnItsOwn() {
        func disk(_ free: UInt64) -> AlertInput { AlertInput(pressure: .normal, diskFree: free, diskTotal: 1000) }
        var e = AlertEngine()
        #expect(e.evaluate(disk(140), now: at(0)).map(\.key) == ["disk"])
        #expect(e.evaluate(disk(40), now: at(60)).map(\.key) == ["diskLow"])
        #expect(e.evaluate(disk(10), now: at(120)).isEmpty)
        #expect(e.evaluate(disk(9), now: at(180)).map(\.key) == ["diskOut"])
        #expect(e.evaluate(disk(9), now: at(8000)).isEmpty)
        var full = AlertEngine()
        #expect(full.evaluate(disk(5), now: at(0)).map(\.key) == ["diskOut"], "one notice, not three")
    }

    @Test func aDiskThatHadRoomInBetweenIsToldOfAgain() {
        func disk(_ percent: UInt64) -> AlertInput { AlertInput(pressure: .normal, diskFree: percent, diskTotal: 100) }
        var e = AlertEngine()
        #expect(e.evaluate(disk(14), now: at(0)).count == 1)
        _ = e.evaluate(disk(29), now: at(3600))
        #expect(e.evaluate(disk(14), now: at(2 * 3600)).isEmpty, "a build's worth over the line")
        _ = e.evaluate(disk(30), now: at(2 * 3600 + 60))
        #expect(e.evaluate(disk(14), now: at(3 * 3600)).count == 1, "he had cleaned up, and it is full again")
        _ = e.evaluate(disk(16), now: at(3 * 3600 + 60))
        #expect(e.evaluate(disk(14), now: at(3 * 3600 + 60 + AlertEngine.diskClear - 1)).isEmpty)
        _ = e.evaluate(disk(16), now: at(10 * 3600))
        _ = e.evaluate(disk(16), now: at(10 * 3600 + AlertEngine.diskClear))
        #expect(e.evaluate(disk(14), now: at(10 * 3600 + AlertEngine.diskClear + 60)).count == 1)
        #expect(e.holding == [.disk], "the warning in the menu bar goes by the disk as it is")
    }

    /// One notice for days would say nothing of a disk that goes on to its end.
    @Test func aNearlyFullDiskIsToldOfOnceMore() {
        func disk(_ percent: UInt64) -> AlertInput { AlertInput(pressure: .normal, diskFree: percent, diskTotal: 100) }
        var e = AlertEngine()
        #expect(e.evaluate(disk(14), now: at(0)).map(\.key) == ["disk"])
        #expect(e.evaluate(disk(5), now: at(60)).isEmpty)
        #expect(e.evaluate(disk(4), now: at(120)).map(\.facts) == [.disk(percentFree: 4, free: 4, total: 100)])
        #expect(e.evaluate(disk(6), now: at(180)).isEmpty && e.evaluate(disk(3), now: at(240)).isEmpty)
        var full = AlertEngine()
        #expect(full.evaluate(disk(4), now: at(0)).map(\.key) == ["diskLow"], "one notice, not two")
        #expect(full.evaluate(disk(8), now: at(60)).isEmpty, "nor one as it gets better")
    }

    /// T206: red for 10 minutes, calm for 10, then red for six hours: the second time never rang, since the hour had silenced
    /// its start for good. It rings when the hour is up, once.
    @Test func aConditionBackWithinTheHourRingsWhenTheHourIsUpIfItStays() {
        var e = AlertEngine(), rung: [Double] = []
        for s in stride(from: 0.0, through: 7 * 3600, by: 5) {
            let red = s <= 600 || s >= 1200
            rung += e.evaluate(.init(pressure: red ? .critical : .normal), now: at(s)).map { $0.time.timeIntervalSince(t0) }
        }
        #expect(rung == [30, 3630])
    }

    /// Red all through a relaunch: the alert ten minutes ago told of it, so neither the next minute nor the end of the hour rings.
    @Test func aRelaunchInTheMiddleOfTheRedStaysQuiet() {
        var e = AlertEngine(recent: [Alert(kind: .pressure, key: "pressure", facts: nil, time: at(-600))])
        var rung = 0
        for s in stride(from: 0.0, through: 7200, by: 5) { rung += e.evaluate(.init(pressure: .critical), now: at(s)).count }
        #expect(rung == 0)
        // Red that began after the relaunch is news, told when the hour is up.
        var late = AlertEngine(recent: [Alert(kind: .pressure, key: "pressure", facts: nil, time: at(-600))]), times: [Double] = []
        for s in stride(from: 0.0, through: 7200, by: 5) {
            times += late.evaluate(.init(pressure: s < 60 ? .normal : .critical), now: at(s)).map { $0.time.timeIntervalSince(t0) }
        }
        #expect(times == [3000])
    }

    /// T206: two minutes of sleep in one long red made it ring a second time when the hour was up.
    @Test func oneRedWithASleepInItRingsOnce() {
        func rings(redAtWake: Bool) -> [Double] {
            var e = AlertEngine(), rung: [Double] = []
            for s in Array(stride(from: 0.0, through: 600, by: 5)) + Array(stride(from: 720, through: 7200, by: 5)) {
                rung += e.evaluate(.init(pressure: s == 720 && !redAtWake ? .normal : .critical), now: at(s)).map { $0.time.timeIntervalSince(t0) }
            }
            return rung
        }
        #expect(rings(redAtWake: true) == [30])
        #expect(rings(redAtWake: false) == [30, 3630], "calm at the wake: the red after it is another")
    }

    /// T206: a lid closed on red memory rang "red for 8 hours" at the wake, and a job seemed to run over the whole night.
    @Test func aSleepIsNeitherRedNorRunningTime() {
        var e = AlertEngine()
        #expect(e.evaluate(.init(pressure: .critical), now: at(0)).isEmpty)
        #expect(e.evaluate(.init(pressure: .critical), now: at(28_800)).isEmpty)
        let fired = e.evaluate(.init(pressure: .critical), now: at(28_830))
        #expect(fired.map(\.facts) == [.pressure(redSeconds: 30, biggest: nil)])

        var j = AlertEngine()
        let job = RunningJob(name: "bake", needGB: 0, usedGB: nil, started: at(-100), runs: [500, 600, 900])
        #expect(j.evaluate(.init(pressure: .normal, job: job), now: at(0)).isEmpty)
        #expect(j.evaluate(.init(pressure: .normal, job: job), now: at(10_000)).isEmpty, "asleep for 10,000 s, it ran 100 s")
        for s in stride(from: 10_005.0, through: 10_800, by: 5) { #expect(j.evaluate(.init(pressure: .normal, job: job), now: at(s)).isEmpty) }
        #expect(j.evaluate(.init(pressure: .normal, job: job), now: at(10_805)).map(\.facts)
                == [.jobTime(job: "bake", elapsedSeconds: 905, typicalSeconds: 600)])
    }

    /// The log seeds the hour: Pulse relaunched ten minutes after an alert does not ring again.
    @Test func aRelaunchInsideTheHourStaysQuiet() {
        let old = Alert(kind: .disk, key: "disk", facts: nil, time: at(0))
        var e = AlertEngine(recent: [old])
        #expect(e.evaluate(.init(pressure: .normal, diskFree: 10, diskTotal: 100), now: at(600)).isEmpty)
        var fresh = AlertEngine(recent: [old])
        #expect(fresh.evaluate(.init(pressure: .normal, diskFree: 10, diskTotal: 100), now: at(AlertEngine.diskClear + 1)).count == 1)
        var red = AlertEngine(recent: [Alert(kind: .pressure, key: "pressure", facts: nil, time: at(0))])
        _ = red.evaluate(.init(pressure: .critical), now: at(3601))
        #expect(red.evaluate(.init(pressure: .critical), now: at(3631)).count == 1, "red memory after the hour, as ever")
    }

    /// T196: a clock set back put the last alert, and the start of the red, later than now: Steinra stayed silent until the
    /// clock was back where it had been.
    @Test func aClockSetBackNeitherSilencesNorHoldsAnAlert() {
        let low = AlertInput(pressure: .normal, diskFree: 10, diskTotal: 100)
        var e = AlertEngine()
        #expect(e.evaluate(low, now: at(0)).count == 1)
        _ = e.evaluate(.init(pressure: .normal, diskFree: 50, diskTotal: 100), now: at(60))
        #expect(e.evaluate(low, now: at(-3 * 3600)).count == 1, "an alert three hours ahead says nothing about the last hour")
        var red = AlertEngine()
        _ = red.evaluate(.init(pressure: .critical), now: at(0))
        #expect(red.evaluate(.init(pressure: .critical), now: at(-3600)).isEmpty, "how long it was red is not known")
        #expect(red.evaluate(.init(pressure: .critical), now: at(-3600 + 30)).map(\.key) == ["pressure"], "30 s of red by the new clock")
    }

    /// T196: heavy-run's lock without `need_gb` reads 0, and any use at all rang "over its memory" at once.
    @Test func aJobThatNamedNoMemoryIsNeverOverIt() {
        var e = AlertEngine()
        let job = RunningJob(name: "old-lock", needGB: 0, usedGB: 3.2, started: at(0), runs: [])
        #expect(e.evaluate(.init(pressure: .normal, job: job), now: at(10)).isEmpty)
    }

    @Test func jobOverItsMemoryFires() {
        var e = AlertEngine()
        let within = RunningJob(name: "trellis", needGB: 24, usedGB: 24, started: at(0), runs: [])
        #expect(e.evaluate(.init(pressure: .normal, job: within), now: at(10)).isEmpty)
        var over = within
        over.usedGB = 26.5
        let fired = e.evaluate(.init(pressure: .normal, job: over), now: at(20))
        #expect(fired.map(\.key) == ["jobMemory:trellis"])
        #expect(fired[0].facts == .jobMemory(job: "trellis", usedGB: 26.5, needGB: 24))
    }

    @Test func jobRunningOverOneAndAHalfTimesItsMedianFires() {
        var e = AlertEngine()
        let job = RunningJob(name: "blender-final", needGB: 8, usedGB: 4, started: at(0), runs: [500, 600, 900])
        #expect(e.evaluate(.init(pressure: .normal, job: job), now: at(900)).isEmpty)   // exactly 1.5 × is not over
        let fired = e.evaluate(.init(pressure: .normal, job: job), now: at(901))
        #expect(fired.map(\.key) == ["jobTime:blender-final"])
        #expect(fired[0].facts == .jobTime(job: "blender-final", elapsedSeconds: 901, typicalSeconds: 600))
    }

    /// No ledger history means nothing to compare with — no alert, rather than a guess.
    @Test func jobWithoutHistoryNeverGetsATimeAlert() {
        var e = AlertEngine()
        #expect(RunningJob(name: "young", needGB: 8, usedGB: nil, started: at(0), runs: [500, 600]).typicalSeconds == nil, "one or two runs ring for nothing (T351)")
        let job = RunningJob(name: "new-job", needGB: 8, usedGB: nil, started: at(0), runs: [])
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

/// T202 (G7-4): the clock set back while red, or after an alert, left times in the future; the alerts stayed silent
/// until the clock caught up.
@Suite struct AlertsAfterAClockSetBackTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aRedStreakCountsFromTheNewTime() {
        var engine = AlertEngine()
        let red = AlertInput(pressure: .critical, diskFree: nil, diskTotal: nil)
        #expect(engine.evaluate(red, now: t0).isEmpty)
        let back = t0.addingTimeInterval(-3600)
        #expect(engine.evaluate(red, now: back).isEmpty)
        #expect(engine.evaluate(red, now: back.addingTimeInterval(AlertEngine.redSeconds + 1)).map(\.kind) == [.pressure])
    }

    @Test func anAlertInTheFutureSilencesNothing() {
        let low = AlertInput(pressure: .normal, diskFree: 10, diskTotal: 100)
        var engine = AlertEngine(recent: [Alert(kind: .disk, key: "disk", facts: nil, time: t0)])
        #expect(engine.evaluate(low, now: t0.addingTimeInterval(-3600)).map(\.kind) == [.disk])
        var soon = AlertEngine(recent: [Alert(kind: .disk, key: "disk", facts: nil, time: t0)])
        #expect(soon.evaluate(low, now: t0.addingTimeInterval(60)).isEmpty, "a minute later it is still silent")
    }
}
