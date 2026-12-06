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
        await s.append(MinuteRecord(t: now.timeIntervalSince1970))
        let foreign = dir.appendingPathComponent("minutes/readme.txt")
        try Data("mine".utf8).write(to: foreign)
        let old = Alert(kind: .disk, key: "disk", facts: nil, time: now.addingTimeInterval(-40 * 86_400))
        let new = Alert(kind: .disk, key: "disk", facts: nil, time: now)
        await s.append(old)
        await s.append(new)
        await s.prune(now: now)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("minutes").path).sorted()
        #expect(files == ["2027-01-15.jsonl", "readme.txt"])
        #expect(await s.alerts() == [new])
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

    /// A scan line cut short (a crash mid-write) made the report say "No disk scan saved yet" (T14).
    @Test func unreadableAlertAndScanLinesAreCountedAndNamed() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        let alert = Alert(kind: .disk, key: "disk", facts: nil, time: now)
        await s.append(alert)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"t\":1800000000,\"by".utf8).write(to: dir.appendingPathComponent("disk-scans.jsonl"))
        let alerts = dir.appendingPathComponent("alerts.jsonl")
        try (String(contentsOf: alerts, encoding: .utf8) + "not json\n").write(to: alerts, atomically: true, encoding: .utf8)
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
        #expect(try FileManager.default.contentsOfDirectory(atPath: minutes.path).count == 1)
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
