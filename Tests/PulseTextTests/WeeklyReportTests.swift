import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

@Suite struct WeeklyReportTests {
    static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC
    init() { English.use() }

    /// `count` minutes ending now; `red` of them critical, browsers holding `browsersGB`.
    func minutes(_ count: Int, red: Int = 0, swap: Double? = 1, browsersGB: Double = 5, disk: (Double, Double)? = (200, 1000)) -> [MinuteRecord] {
        (0..<count).map { i in
            var r = MinuteRecord(t: now.timeIntervalSince1970 - Double(count - i) * 60)
            r.mem = 14; r.memMax = 15; r.swap = swap
            r.press = i < red ? PressureLevel.critical.rawValue : PressureLevel.normal.rawValue
            r.groups = ["browsers": browsersGB, "system": 9, "claude": 1]
            if let d = disk { r.diskFree = d.0 - Double(i) * 0.001; r.diskTotal = d.1 }
            return r
        }
    }

    func build(_ recs: [MinuteRecord], scans: [DiskScanRecord] = [], alerts: [Alert] = []) -> WeeklyReport {
        WeeklyReportBuilder.build(now: now, records: recs, scans: scans, alerts: alerts)
    }

    /// The clock set back an hour: the minute log holds those 60 minutes twice (the second time with the corrected
    /// time). The report counts each minute once and keeps the later reading.
    @Test func aMinuteLoggedTwiceCountsOnce() {
        let first = minutes(60)                                              // logged before the clock went back
        let again = minutes(60, red: 60)                                     // the same minutes, logged again after it
        let r = build(first + again)
        #expect(r.minutes == 60)
        #expect(r.memory.pressureMinutes == 60 && r.memory.redMinutes == 60)
    }

    /// T32: health and cycles from the first and the last minute with a battery reading, in the report and its file.
    @Test func batteryTrendSpansTheReadingsAndSaysItsPeriod() throws {
        var recs = minutes(120)
        recs[10].batHealth = 100; recs[10].cycles = 13
        recs[50].batHealth = 99.6       // no cycles read that minute: the first reading's cycles stay the first
        recs[119].batHealth = 99.4; recs[119].cycles = 14
        let r = build(recs)
        let b = try #require(r.battery)
        #expect(b.firstHealth == 100 && b.lastHealth == 99.4 && b.firstCycles == 13 && b.lastCycles == 14)
        #expect(b.seconds == 109 * 60)
        #expect(r.batteryPeriod == .overTheLast(seconds: 109 * 60))
        #expect(r.batteryText == "Health 100% → 99%, cycles 13 → 14 over the last 1 hr, 49 min")
        #expect(r.markdown(calendar: Self.utc).contains("## Battery\n- Health 100% → 99%"))
    }

    @Test func aWeekOfBatteryReadingsSaysThisWeek() throws {
        var first = MinuteRecord(t: now.timeIntervalSince1970 - 7 * 86_400 + 60); first.batHealth = 100; first.cycles = 10
        var last = MinuteRecord(t: now.timeIntervalSince1970 - 60); last.batHealth = 100; last.cycles = 12
        let r = build([first, last])
        #expect(r.batteryText == "Health 100% → 100%, cycles 10 → 12 this week")
    }

    /// T196: "about 30 sec" was the first scan's time, of nine categories; twenty took 52 s on the owner's Mac (2026-12-15)
    /// and eighteen 89 s on his laptop (2026-12-20).
    @Test func theScanIdeaNamesTheMinuteAScanTakes() throws {
        let scan = try #require(build(minutes(100, disk: (100, 1000))).ideas.first { $0.id == "disk:scan" })
        #expect(scan.effort == "one button, about 1 min")
    }

    /// A battery that counts no cycles (Windows' laptop reports 0, read as unknown): the line leaves cycles out.
    @Test func aBatteryWithoutCyclesSaysOnlyItsHealth() {
        var first = MinuteRecord(t: now.timeIntervalSince1970 - 7 * 86_400 + 60); first.batHealth = 69.7
        var last = MinuteRecord(t: now.timeIntervalSince1970 - 60); last.batHealth = 69.6
        #expect(build([first, last]).batteryText == "Health 70% → 70% this week")
        var later = MinuteRecord(t: first.t + 3600); later.batHealth = 69.7
        #expect(build([first, later]).batteryText == "Health 70% → 70% over the last 1 hr")
    }

    /// T94: the hottest die of the week and the minutes it spent at the hot line, over the minutes that read a die.
    @Test func heatSaysTheHottestAndTheMinutesAtTheHotLine() throws {
        var recs = minutes(120)
        for i in 0..<100 { recs[i].tMax = 70 }
        recs[10].tMax = 102.4; recs[11].tMax = Heat.hotAt; recs[12].tMax = 94.9
        let r = build(recs)
        let h = try #require(r.heat)
        #expect(h.maxC == 102.4 && h.hotMinutes == 2 && h.minutes == 100)
        #expect(r.heatText == "Hottest 102°C; at 99°C or hotter for 2 min (of 1 hr, 40 min read)")
        #expect(r.markdown(calendar: Self.utc, system: .mac).contains("## SoC temperature\n- Hottest 102°C"))
        // T116: Windows' heat is its hottest sensor, named as its strip and History name it.
        #expect(r.markdown(calendar: Self.utc, system: .windows).contains("## Temperature\n- Hottest 102°C"))
        #expect(build(minutes(60)).heat == nil && build(minutes(60)).heatText == nil, "no die read, no section")
    }

    /// One reading is no trend, and a Mac without a battery gets no section at all.
    @Test func noBatterySectionWithoutTwoReadings() {
        #expect(build(minutes(60)).battery == nil)
        #expect(!build(minutes(60)).markdown(calendar: Self.utc).contains("## Battery"))
        var recs = minutes(60)
        recs[5].batHealth = 100
        #expect(build(recs).battery == nil && build(recs).batteryText == nil)
    }

    @Test func percentileIsNearestRankAndMedianAveragesTheMiddle() {
        let v = (1...20).map(Double.init)
        #expect(WeeklyReportBuilder.percentile(v, 0.95) == 19)
        #expect(WeeklyReportBuilder.percentile([1, 2, 3, 4], 0.5) == 2.5)
        #expect(WeeklyReportBuilder.percentile([], 0.95) == nil)
    }

    @Test func groupsAreRankedByP95AndRecordsOutsideTheWeekAreLeftOut() {
        var old = MinuteRecord(t: now.timeIntervalSince1970 - 8 * 86_400)
        old.groups = ["electron": 50]
        let r = build(minutes(100) + [old])
        #expect(r.minutes == 100)
        #expect(r.groups.map(\.group) == [.system, .browsers, .claude])
        #expect(r.groups.first { $0.group == .browsers }?.p95GB == 5)
    }

    /// Less than a day of records is a snapshot: no memory idea, and the report says why instead of staying silent.
    @Test func memoryIdeaWaitsForADayOfRecords() {
        let r = build(minutes(600, red: 600, swap: 12))
        #expect(!r.ideas.contains { $0.id.hasPrefix("close:") })
        #expect(r.notes.contains(.fewHoursRecorded(10)))
        #expect(r.notes.contains { $0.text.contains("10 hr") })
    }

    @Test func squeezedWeekProposesClosingTheBiggestNonSystemGroup() throws {
        let r = build(minutes(1500, red: 40, swap: 9), alerts: [Alert(kind: .pressure, key: "pressure", facts: nil, time: now)])
        let i = try #require(r.ideas.first { $0.id.hasPrefix("close:") })
        #expect(i.id == "close:browsers")       // System (9 GB) is bigger but never proposed
        #expect(i.recommend)                    // 40 red minutes ≥ 30
        #expect(!i.measured && i.gain.hasPrefix("ESTIMATE"))
        #expect(i.gain.contains("pressure alerts: 1"))
        #expect(r.memory.redMinutes == 40)
    }

    /// T206: an app's percentiles counted only the minutes it ran, so the idea named Blender for 20 GB in five calm minutes, and Python's
    /// 30 GB in the red ones went unnamed. It names who held the most while memory ran short.
    @Test func theIdeaNamesWhoHeldTheMemoryWhileItRanShort() throws {
        func idea(_ recs: [MinuteRecord]) throws -> WeeklyReport.Idea { try #require(build(recs).ideas.first { $0.id.hasPrefix("close:") }) }
        var recs = minutes(1500, red: 40)
        for i in 1000..<1005 { recs[i].groups?["blenderUnreal"] = 20 }
        #expect(try idea(recs).kind == .closeGroup(.browsers, heldGB: 5, redMinutes: 40, maxSwapGB: 1, pressureAlerts: 0))
        #expect(build(recs).groups.first { $0.group == .blenderUnreal } == .init(group: .blenderUnreal, p95GB: 0, maxGB: 20, minutes: 5),
                "not running, it held nothing")
        for i in 0..<40 { recs[i].groups?["pythonAI"] = 30 }
        for i in 40..<1500 { recs[i].groups?["blenderUnreal"] = 12 }
        let python = try idea(recs)
        #expect(python.id == "close:pythonAI" && python.what(.mac) == "Close Python / AI when memory runs short (it held 30.0 GB then)")
        #expect(python.gain.contains("up to 30.0 GB freed") && python.gain.contains("pressure was red for 40 min"))
    }

    /// T206: with the swap past its line and no red minute, the idea said "pressure was red for 0 min" - and who held the memory then.
    @Test func aWeekOfSwapAloneIsNotCalledRed() throws {
        var recs = minutes(1500, swap: 1)
        for i in 700..<800 { recs[i].swap = 9; recs[i].groups?["pythonAI"] = 14 }
        let idea = try #require(build(recs).ideas.first { $0.id == "close:pythonAI" })
        #expect(!idea.gain.contains("red") && idea.gain.contains("swap reached 9.0 GB"), "\(idea.gain)")
        for i in recs.indices { recs[i].groups = nil }
        #expect(!build(recs).ideas.contains { $0.id.hasPrefix("close:") }, "nobody read who held it")
    }

    @Test func aCalmWeekHasNoMemoryIdea() {
        let r = build(minutes(1500, red: 2, swap: 1))
        #expect(!r.ideas.contains { $0.id.hasPrefix("close:") })
    }

    /// "Nothing crossed a line" only when the memory rules ran (owner, 2026-11-14: the report "says things that are
    /// not true").
    @Test func noIdeaSaysWhetherMemoryWasJudged() {
        // 30 % free: no disk idea either, so the section really is empty.
        let early = build(minutes(450, disk: (300, 1000)))
        #expect(early.ideas.isEmpty && early.noIdeaText.hasPrefix("No idea yet"))
        #expect(early.markdown(calendar: Self.utc).contains("No idea yet — memory is judged once 24 hr is recorded."))
        let calm = build(minutes(1500, red: 2, swap: 1, disk: (300, 1000)))
        #expect(calm.ideas.isEmpty && calm.noIdeaText == "No idea in the 25 hr recorded — nothing crossed a line.")
    }

    @Test func diskIdeaUsesTheLastScanAsAMeasurement() throws {
        let scan = DiskScanRecord(t: now.timeIntervalSince1970 - 86_400, bytes: ["derivedData": 33_900_000_000], tickedBytes: 38_000_000_000)
        let r = build(minutes(100), scans: [scan])
        let i = try #require(r.ideas.first { $0.id == "disk:caches" })
        #expect(i.measured && i.gain.hasPrefix("MEASURED: 38.0 GB"))
        #expect(i.recommend)                    // ≥ 20 GB
    }

    @Test func aStaleScanIsNotAMeasurementAndALowDiskAsksForAScan() {
        let stale = DiskScanRecord(t: now.timeIntervalSince1970 - 20 * 86_400, bytes: [:], tickedBytes: 38_000_000_000)
        let roomy = build(minutes(100, disk: (300, 1000)), scans: [stale])
        #expect(roomy.ideas.isEmpty)
        let low = build(minutes(100, disk: (150, 1000)), scans: [stale])
        #expect(low.ideas.map(\.id) == ["disk:scan"])
    }

    /// At 22 % free the Health check said "Free space needs attention" while the report, on a 20 % line of its own,
    /// offered no disk idea at all (T39 section 4).
    @Test func theReportCallsTheDiskLowWhereTheHealthCheckDoes() {
        let r = build(minutes(100, disk: (220, 1000)))
        #expect(HealthCheck.space(free: 220, total: 1000) == .attention)
        #expect(r.ideas.map(\.id) == ["disk:scan"])
        #expect(r.ideas.first?.what(.mac) == "Scan Clean up disk — the startup disk is under 25% free")
        #expect(r.ideas.first?.what(.windows) == "Scan Clean up disk — the system disk is under 25% free")
        #expect(build(minutes(100, disk: (260, 1000))).ideas.isEmpty)
    }

    /// T51: Windows records no swap and has no yellow pressure, names its own disk, caches and page file; the Mac's
    /// file of the same week keeps its words.
    @Test func windowsReportNamesWindowsThings() throws {
        let scan = DiskScanRecord(t: now.timeIntervalSince1970 - 86_400, bytes: ["temp": 3_000_000_000, "crashDumps": 1_000_000_000],
                                  tickedBytes: 38_000_000_000)
        let alerts = [Alert(kind: .disk, key: "disk", facts: nil, time: now), Alert(kind: .pressure, key: "pressure", facts: nil, time: now)]
        let r = build(minutes(1500, red: 40, swap: nil), scans: [scan], alerts: alerts)   // Windows logs no swap
        let win = r.markdown(calendar: Self.utc, system: .windows)
        #expect(win.contains("- Used, p95: 15.0 GB\n"))
        #expect(win.contains("- Pressure red for 40 min (of "))
        #expect(!win.lowercased().contains("swap") && !win.contains("yellow"))
        #expect(win.contains("  - Temporary files: 3.0 GB") && win.contains("  - Crash dumps: 1.0 GB"))
        #expect(win.contains("- System disk: 1") && !win.contains("Startup disk"))
        #expect(win.contains("Clean the caches Clean up disk ticks by default (Temp, npm, uv, pip, crash dumps, Steam)"))
        let close = try #require(r.ideas.first { $0.id.hasPrefix("close:") })
        #expect(win.contains(close.counter(.windows)) && close.counter(.windows).hasSuffix("costs more than the page file does"))
        let mac = build(minutes(1500, red: 40, swap: 9), scans: [scan], alerts: alerts).markdown(calendar: Self.utc, system: .mac)
        #expect(mac.contains("swap max: 9.0 GB") && mac.contains("yellow for") && mac.contains("- Startup disk: 1"))
        #expect(mac.contains("  - temp: 3.0 GB"))   // a key the Mac's page never wrote stays as written
    }

    /// The alerts Windows lists: its own rule's number and the page file, its own disk's name.
    @Test func windowsAlertsNameTheirRuleAndDisk() {
        let pressure = Alert(kind: .pressure, key: "pressure", facts: .pressure(redSeconds: 30, biggest: nil), time: now)
        #expect(pressure.bodyText(.windows).hasPrefix("Memory pressure has been red for 30 sec — under 7% of memory is available"))
        #expect(pressure.bodyText(.windows).contains("page file") && !pressure.bodyText(.windows).contains("macOS"))
        #expect(pressure.bodyText(.mac).contains("macOS"))
        let disk = Alert(kind: .disk, key: "disk", facts: .disk(percentFree: 9, free: 45_000_000_000, total: 500_000_000_000), time: now)
        #expect(disk.titleText(.windows) == "The system disk is 9% free")
        #expect(disk.titleText(.mac) == "Startup disk is 9% free")
        #expect(AlertKind.disk.title(.windows) == "System disk")
    }

    @Test func theAutomaticReportIsDueFromSundayAtSix() {
        let sunday = Date(timeIntervalSince1970: 1_800_208_800)   // 2027-01-17 18:00 UTC
        #expect(Self.utc.component(.weekday, from: sunday) == 1)
        #expect(WeeklyReport.automaticDue(sunday.addingTimeInterval(-60), calendar: Self.utc) == nil)
        #expect(WeeklyReport.automaticDue(sunday, calendar: Self.utc) == sunday)
        #expect(WeeklyReport.automaticDue(sunday.addingTimeInterval(5 * 3600), calendar: Self.utc) == sunday)
        #expect(WeeklyReport.automaticDue(sunday.addingTimeInterval(7 * 3600), calendar: Self.utc) == nil)   // Monday 01:00
    }

    /// T206: after a flight west Sunday 18:00 comes a second time: the week's report was saved and told again.
    @Test func aSecondSundayEveningMakesNoSecondReport() {
        let sunday = Date(timeIntervalSince1970: 1_800_208_800), week = WeeklyReport.weekID(sunday)
        #expect(WeeklyReport.automaticDue(sunday, calendar: Self.utc, made: week) == nil)
        var west = Self.utc; west.timeZone = TimeZone(secondsFromGMT: -2 * 3600)!
        let again = sunday.addingTimeInterval(2 * 3600)
        #expect(WeeklyReport.automaticDue(again, calendar: west) == again && WeeklyReport.automaticDue(again, calendar: west, made: WeeklyReport.weekID(again)) == nil)
        let before = WeeklyReport.weekID(sunday.addingTimeInterval(-7 * 86_400))
        #expect(WeeklyReport.automaticDue(sunday, calendar: Self.utc, made: before) == sunday, "last week's does not count")
    }

    /// A failed save was tried at every look, the whole week rebuilt every 2 s (T202, G5-12).
    /// An hour's wait lasted into Monday for one that failed at 23:10, and the week had no report (T223).
    @Test func aFailedAutomaticReportWaitsFiveMinutes() {
        #expect(WeeklyReport.mayTryAgain(failedAt: nil, now: now))
        #expect(!WeeklyReport.mayTryAgain(failedAt: now, now: now))
        #expect(!WeeklyReport.mayTryAgain(failedAt: now.addingTimeInterval(-4 * 60), now: now))
        #expect(WeeklyReport.mayTryAgain(failedAt: now.addingTimeInterval(-300), now: now))
        // The clock was set back: the failure lies in the future and holds nothing.
        #expect(WeeklyReport.mayTryAgain(failedAt: now.addingTimeInterval(60), now: now))
    }

    @Test func scanGrowthComparesTheLastTwoScans() {
        let a = DiskScanRecord(t: now.timeIntervalSince1970 - 5 * 86_400, bytes: ["npm": 2_000_000_000, "pip": 1], tickedBytes: 0)
        let b = DiskScanRecord(t: now.timeIntervalSince1970 - 86_400, bytes: ["npm": 3_500_000_000], tickedBytes: 0)
        let r = build([], scans: [b, a])
        #expect(r.disk.scanGrowth == ["npm": 1_500_000_000])
        #expect(r.disk.lastScan == b)
    }

    @Test func diskGrowthIsUsedSpaceEndMinusStart() {
        let r = build(minutes(1001))   // free falls 0.001 GB a minute
        #expect(r.disk.usedGrowthGB == 1)
    }

    /// T299: until 2026-12-25 the log's free space had in it what macOS could purge, some 50 GB. The week of the change must not tell of 50 GB of new files.
    @Test func freeSpaceCountedTwoWaysIsNoGrowth() {
        var recs = minutes(1001)
        for i in 600..<1001 { recs[i].diskFree! -= 50; recs[i].diskNow = true }
        let r = build(recs)
        #expect(r.disk.usedGrowthGB == 0.4 && r.disk.usedGrowthSeconds == 400 * 60, "since the new count began")
        #expect(r.disk.freeGB == recs[1000].diskFree)
        recs[1000].diskNow = nil
        #expect(build(recs).disk.usedGrowthGB == 51, "one way from end to end, as on Windows")
    }

    /// Owner, 2026-11-14: "weekly raport olmayan seyler soyluyor" — with 7.4 h recorded it said "+7.8 GB this week".
    @Test func diskGrowthSaysTheSpanItCoversUnlessItIsTheWholeWeek() throws {
        let short = build(minutes(1001))          // readings 1,000 minutes apart
        #expect(short.diskGrowthPeriod == .overTheLast(seconds: 60_000))
        let md = short.markdown(calendar: Self.utc)
        #expect(md.contains("- Used space change over the last 16 hr, 40 min: +1.0 GB"))
        #expect(md.contains("## Alerts\n- None in the 16 hr, 41 min recorded"))
        #expect(!md.contains("this week:"))
        var first = MinuteRecord(t: now.timeIntervalSince1970 - 7 * 86_400 + 60)
        first.diskFree = 210; first.diskTotal = 1000
        var last = MinuteRecord(t: now.timeIntervalSince1970)
        last.diskFree = 200; last.diskTotal = 1000
        #expect(build([first, last]).diskGrowthPeriod == .thisWeek)
    }

    /// Heavy-run's ledger is the owner's own tooling, not a store user's (owner, 2026-11-14): the report names no heavy
    /// job and no reservation, even in its busiest week.
    @Test func theReportSpeaksOnlyOfWhatPulseMeasured() {
        let scan = DiskScanRecord(t: now.timeIntervalSince1970 - 86_400, bytes: ["derivedData": 33_900_000_000], tickedBytes: 38_000_000_000)
        let r = build(minutes(1500, red: 40, swap: 9), scans: [scan],
                      alerts: [Alert(kind: .pressure, key: "pressure", facts: nil, time: now)])
        #expect(r.ideas.count == 2)
        let text = r.markdown(calendar: Self.utc).lowercased()
        for word in ["heavy", "reservation", "trellis", "ledger", "while a job runs"] {
            #expect(!text.contains(word), "\(word)")
        }
    }

    @Test func selftestAlertsAreNotCounted() {
        let a = [Alert(kind: .selftest, key: "selftest", facts: nil, time: now),
                 Alert(kind: .disk, key: "disk", facts: nil, time: now)]
        #expect(build([], alerts: a).alerts == [.disk: 1])
    }

    @Test func markdownCarriesTicksAndTheDFormat() {
        let scan = DiskScanRecord(t: now.timeIntervalSince1970 - 86_400, bytes: [:], tickedBytes: 38_000_000_000)
        let md = build([], scans: [scan]).markdown(ticked: ["disk:caches"], calendar: Self.utc)
        #expect(md.contains("# \(ThisApp.name) weekly report 2027-W02"))
        #expect(md.contains("1. [x] Clean the caches Clean up disk ticks by default"))
        #expect(md.contains("gain: MEASURED: 38.0 GB"))
        #expect(md.contains("— recommend: yes\n   counter-argument: "))
        #expect(md.contains("RAM per app group: not recorded yet"))
    }

    /// A Mac set to the Buddhist calendar (year 2570 for 2027): the report's dates stay Gregorian (MinuteLogTests).
    @Test func theReportsDatesAreGregorian() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC")!
        #expect(build([]).markdown(calendar: buddhist).contains("2027-01-08 08:00 → 2027-01-15 08:00"))
    }

    @Test func ledgerIsReadByColumnName() throws {
        let rows = Ledger.parse("date,name,need_gb,peak_gb,seconds,exit,host\n2026-11-13 07:55,noodlewhy-v1,7.0,2.92,390,0,Mac\n")
        let r = try #require(rows.first)
        #expect(r.name == "noodlewhy-v1" && r.peakGB == 2.92 && r.seconds == 390 && r.exit == 0)
        #expect(Ledger.parse("name,peak_gb,seconds,exit\nx,1,2,0\n").first?.name == "x")
    }
}
