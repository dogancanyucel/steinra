import Foundation
import Testing
@testable import PulseCore
@testable import PulseStore
#if os(Windows)
import WinSDK
#endif

/// Both systems (T51): the Mac's History and weekly report and Windows' History keep one minute log.
@Suite struct ActivityStoreTests {
    static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-activity-\(UUID().uuidString)")
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC

    @Test func minutesLandInTheirDayFileAndTheWeekReadsThemBack() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        var a = MinuteRecord(t: now.timeIntervalSince1970 - 86_400); a.mem = 10
        var b = MinuteRecord(t: now.timeIntervalSince1970 - 60); b.mem = 12
        await s.append(a)
        await s.append(b)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("minutes").path).sorted()
        #expect(files == ["2027-01-14.jsonl", "2027-01-15.jsonl"])
        let w = await s.week(ending: now)
        #expect(w.records == [a, b] && w.badLines == 0)
    }

    @Test func alertsAndScansRoundTripWithTheirDates() async {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        let alert = Alert(kind: .jobTime, key: "jobTime:x", facts: .jobTime(job: "x", elapsedSeconds: 901, typicalSeconds: 600), time: now)
        let scan = DiskScanRecord(t: now.timeIntervalSince1970, bytes: ["npm": 2_000_000_000], tickedBytes: 2_000_000_000)
        await s.append(alert)
        await s.append(scan)
        let w = await s.week(ending: now)
        #expect(w.alerts == [alert] && w.scans == [scan])
    }

    @Test func pruneDropsOldDaysAndOldAlertsButKeepsForeignFiles() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        await s.append(MinuteRecord(t: now.timeIntervalSince1970 - 40 * 86_400))
        for day in 0..<36 { await s.append(MinuteRecord(t: now.timeIntervalSince1970 - Double(day) * 86_400)) }  // daily use
        let foreign = dir.appendingPathComponent("minutes/readme.txt")
        try Data("mine".utf8).write(to: foreign)
        let old = Alert(kind: .disk, key: "disk", facts: nil, time: now.addingTimeInterval(-40 * 86_400))
        let new = Alert(kind: .disk, key: "disk", facts: nil, time: now)
        await s.append(old)
        await s.append(new)
        await s.prune(now: now)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("minutes").path).sorted()
        #expect(files.count == 37 && files.first == "2026-12-11.jsonl" && files.suffix(2) == ["2027-01-15.jsonl", "readme.txt"])
        #expect(await s.alerts() == [new])
    }

    /// T202 (G7-8): an alert of a kind a newer Steinra wrote stays while it is young; an old one goes, whatever its kind; a
    /// torn line goes with the first clean-up that writes.
    @Test func theCleanUpGoesByTimeNotByKind() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        await s.append(MinuteRecord(t: now.timeIntervalSince1970))
        await s.append(Alert(kind: .disk, key: "disk", facts: nil, time: now))
        let url = dir.appendingPathComponent("alerts.jsonl")
        let t = now.timeIntervalSince1970
        let young = "{\"key\":\"x\",\"kind\":\"notKnownYet\",\"time\":\(t - 86_400)}\n", old = "{\"key\":\"x\",\"kind\":\"notKnownYet\",\"time\":\(t - 40 * 86_400)}\n"
        let own = try String(contentsOf: url, encoding: .utf8)
        try (own + young + "{\"time\":18").write(to: url, atomically: false, encoding: .utf8)
        await s.prune(now: now)
        #expect(try String(contentsOf: url, encoding: .utf8) == own + young + "{\"time\":18", "nothing old: nothing is written")
        try (own + old + young + "{\"time\":18").write(to: url, atomically: false, encoding: .utf8)
        await s.prune(now: now)
        #expect(try String(contentsOf: url, encoding: .utf8) == own + young)
    }

    /// T113 part 10: a laptop that changes time zone while Steinra runs names the next minute's day file in the new
    /// zone. 2027-01-15 23:30 UTC is still the 15th in UTC and already the 16th in Warsaw.
    @Test func aTimeZoneChangedWhileRunningNamesTheNextDayFileInTheNewZone() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        final class Zone: @unchecked Sendable {
            let lock = NSLock()
            var calendar = ActivityStoreTests.utc
            func now() -> Calendar { lock.lock(); defer { lock.unlock() }; return calendar }
            func set(_ id: String) { lock.lock(); calendar.timeZone = TimeZone(identifier: id)!; lock.unlock() }
        }
        let zone = Zone()
        let s = ActivityStore(base: dir, calendarNow: { zone.now() })
        let late = 1_800_000_000.0 + 15.5 * 3600   // 2027-01-15 23:30 UTC
        await s.append(MinuteRecord(t: late))
        zone.set("Europe/Warsaw")
        await s.append(MinuteRecord(t: late + 60))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("minutes").path).sorted()
        #expect(files == ["2027-01-15.jsonl", "2027-01-16.jsonl"])
    }

    /// A "Save as file" on Wednesday stopped Sunday's whole-week report: any file for the week counted as made.
    @Test func onlyAReportSavedSinceSundayEveningCountsAsTheAutomaticOne() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        let sunday = Date(timeIntervalSince1970: 1_800_208_800)   // 2027-01-17 18:00 UTC, a Sunday
        let url = try await s.saveReport("# wednesday\n", week: "2027-W02")
        try FileManager.default.setAttributes([.modificationDate: sunday.addingTimeInterval(-4 * 86_400)], ofItemAtPath: url.path)
        #expect(await s.hasReport("2027-W02"))
        #expect(await !s.hasReport("2027-W02", savedSince: sunday))
        try FileManager.default.setAttributes([.modificationDate: sunday.addingTimeInterval(60)], ofItemAtPath: url.path)
        #expect(await s.hasReport("2027-W02", savedSince: sunday))
        #expect(await !s.hasReport("2027-W03", savedSince: sunday))
    }

    @Test func reportsAndTicksPersistPerWeek() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        #expect(await !s.hasReport("2027-W02"))
        let url = try await s.saveReport("# r\n", week: "2027-W02")
        #expect(try String(contentsOf: url, encoding: .utf8) == "# r\n")
        #expect(await s.hasReport("2027-W02"))
        await s.setTicked(["disk:caches"], week: "2027-W02")
        #expect(await ActivityStore(base: dir, calendar: Self.utc).ticked("2027-W02") == ["disk:caches"])
        #expect(await s.ticked("2027-W03").isEmpty)
    }

    /// T206: Sunday's report, told of by a notification that opens the page, could be reached from no page from Monday on.
    @Test func theLastReportBeforeThisWeekIsFound() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        #expect(await s.lastReport(before: "2027-W02") == nil, "no folder yet")
        for week in ["2026-W09", "2026-W52", "2027-W01", "2027-W02", "2031-W07"] { _ = try await s.saveReport("# r\n", week: week) }
        for other in ["notes.md", "2027-W01.md.bak", "2027-W01 copy.md"] { try Data().write(to: dir.appendingPathComponent("reports/" + other)) }
        #expect(await s.lastReport(before: "2027-W02") == "2027-W01")
        #expect(await s.lastReport(before: "2027-W01") == "2026-W52")
        #expect(await s.lastReport(before: "2027-W03") == "2027-W02", "not the week a wrong clock left")
        #expect(await s.lastReport(before: "2026-W09") == nil)
    }

    /// Two quick ticks saved as whole sets could land in either order, and the later lost the other's (T202, G5-2).
    @Test func oneTickKeepsTheOthers() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        await s.setTicked(["a"], week: "2027-W01")
        await s.setTick("b", true, week: "2027-W02")
        await s.setTick("c", true, week: "2027-W02")
        #expect(await s.ticked("2027-W02") == ["b", "c"])
        await s.setTick("b", false, week: "2027-W02")
        await s.setTick("x", false, week: "2027-W02")
        #expect(await s.ticked("2027-W02") == ["c"])
        #expect(await s.ticked("2027-W01") == ["a"])
    }

    /// A scan line cut short (a crash mid-write) made the report say "No disk scan saved yet" (T14).
    @Test func unreadableAlertAndScanLinesAreCountedAndNamed() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        let alert = Alert(kind: .disk, key: "disk", facts: nil, time: now)
        await s.append(alert)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"t\":1800000000,\"by".utf8).write(to: dir.appendingPathComponent("disk-scans.jsonl"))
        let alerts = dir.appendingPathComponent("alerts.jsonl")
        try (String(contentsOf: alerts, encoding: .utf8) + "not json\n").write(to: alerts, atomically: false, encoding: .utf8)
        let w = await s.week(ending: now)
        #expect(w.alerts == [alert] && w.scans.isEmpty)
        #expect(w.badScanLines == 1 && w.badLines == 2)
        let r = WeeklyReportBuilder.build(now: now, records: w.records, badLines: w.badLines, scans: w.scans,
                                          badScanLines: w.badScanLines, alerts: w.alerts)
        #expect(r.notes.contains(.noScan(unreadable: true)), "an unreadable scan is not \"none saved\"")
        #expect(r.notes.contains(.unreadableLines(2)))
    }

    /// An old day file that cannot be removed is counted and logged, not passed over without a word (T14).
    @Test func aFailedPruneIsCounted() async throws {
        let s = ActivityStore(base: dir, calendar: Self.utc)
        await s.append(MinuteRecord(t: now.timeIntervalSince1970 - 40 * 86_400))
        for day in 1...36 { await s.append(MinuteRecord(t: now.timeIntervalSince1970 - Double(day) * 86_400)) }  // daily use
        let minutes = dir.appendingPathComponent("minutes")
        #if os(Windows)
        // Windows keeps no POSIX modes: a file held open without delete sharing is what cannot be removed there.
        let held = holdExclusively(minutes.appendingPathComponent("2026-12-06.jsonl"))
        defer { CloseHandle(held); try? FileManager.default.removeItem(at: dir) }
        #else
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: minutes.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: minutes.path)
            try? FileManager.default.removeItem(at: dir)
        }
        #endif
        #expect(await s.prune(now: now) == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: minutes.path).count == 37)
    }

    /// T206: the clock two months ahead past a midnight removed every day, alert and scan for good. A flight west: the minutes
    /// written before it are in "tomorrow's" file of the new zone and still in the week.
    @Test func aWrongClockOrAFlightLosesNoHistory() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        let old = Alert(kind: .disk, key: "disk", facts: nil, time: now.addingTimeInterval(-20 * 86_400))
        await s.append(old)
        for day in 0..<30 { await s.append(MinuteRecord(t: now.timeIntervalSince1970 - Double(day) * 86_400)) }
        for wrong in 60...62 {
            let then = now.addingTimeInterval(Double(wrong) * 86_400)
            await s.append(MinuteRecord(t: then.timeIntervalSince1970))
            #expect(await s.prune(now: then) == 0)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("minutes").path).count == 33)
        #expect(await s.alerts() == [old])

        var zone = Calendar(identifier: .gregorian); zone.timeZone = TimeZone(identifier: "America/New_York")!
        let west = ActivityStore(base: dir, calendar: zone)
        // 2027-01-15 08:00 UTC is 03:00 in New York; written at 23:59 UTC of the 14th, a minute stands in the file of the 14th there too,
        // one written in Tokyo's zone in the file of the 15th.
        var tokyo = Calendar(identifier: .gregorian); tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let flown = MinuteRecord(t: now.timeIntervalSince1970 - 5 * 3600)   // 12:00 of the 15th in Tokyo, 22:00 of the 14th in New York
        await ActivityStore(base: dir, calendar: tokyo).append(flown)
        #expect(await west.week(ending: now.addingTimeInterval(-4 * 3600)).records.contains(flown))
    }

    /// A last line cut short without its newline used to swallow the next good line too (change scan T14).
    @Test func aLineAfterAHalfWrittenOneStartsOnItsOwnLine() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"kind\":\"di".utf8).write(to: dir.appendingPathComponent("alerts.jsonl"))
        let s = ActivityStore(base: dir, calendar: Self.utc)
        let alert = Alert(kind: .disk, key: "disk", facts: nil, time: now)
        await s.append(alert)
        let w = await s.week(ending: now)
        #expect(w.alerts == [alert] && w.badLines == 1)
    }

    /// An alert log that exists but cannot be read is one bad line, not "no alerts".
    @Test func aFileThatCannotBeReadIsNotEmpty() async throws {
        let s = ActivityStore(base: dir, calendar: Self.utc)
        await s.append(Alert(kind: .disk, key: "disk", facts: nil, time: now))
        let alerts = dir.appendingPathComponent("alerts.jsonl")
        #if os(Windows)
        // Held open with no sharing, the file exists but no one else can read it.
        let held = holdExclusively(alerts)
        defer { CloseHandle(held); try? FileManager.default.removeItem(at: dir) }
        #else
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: alerts.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: alerts.path)
            try? FileManager.default.removeItem(at: dir)
        }
        #endif
        let w = await s.week(ending: now)
        #expect(w.alerts.isEmpty && w.badLines == 1)
    }

    /// T41: History's group card reads the minute log through hour folds; a day file that grew is read again, an
    /// unchanged one comes from the cache, and a day that is gone from disk is gone from the card.
    @Test func groupHoursFollowTheDayFilesAndReReadOneThatGrew() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        func rec(_ t: Double, _ gb: Double) -> MinuteRecord { var r = MinuteRecord(t: t); r.groups = ["apps": gb]; return r }
        let t0 = now.timeIntervalSince1970
        await s.append(rec(t0 - 86_400, 2))
        await s.append(rec(t0 - 120, 4))
        let from = now.addingTimeInterval(-7 * 86_400)
        var h = await s.groupHours(from: from, to: now)
        #expect(h.map(\.minutes) == [1, 1] && h.map { $0.sum[.apps] } == [2, 4])
        await s.append(rec(t0 - 60, 6))   // today's file grows: read again
        h = await s.groupHours(from: from, to: now)
        #expect(h.map(\.minutes) == [1, 2] && h.last?.sum[.apps] == 10)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("minutes/2027-01-14.jsonl"))
        h = await s.groupHours(from: from, to: now)
        #expect(h.map(\.minutes) == [2], "a removed day is not served from the cache")
    }
}
