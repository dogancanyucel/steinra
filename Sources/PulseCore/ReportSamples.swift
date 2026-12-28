import Foundation

/// Made-up weeks for the fit checks (Windows' FitCheck.swift): every text the Weekly report page can draw, since a
/// machine's own week holds only some. Its disk card lists a scan's five biggest categories, its groups card six groups,
/// and a note, an idea or a period's wording shows only when its case holds; Khmer's developer caches title and
/// Malayalam's "Saved to" line ran cut unseen until a week happened to hold them (F2, 2026-12-20). Each is made by
/// `WeeklyReportBuilder.build` from minutes, scans and alerts, so it is a report the rules could make.
public enum ReportSamples {
    /// Each group leads one week (its title and its close-the-group idea), the categories shared out in fives with
    /// growth both ways, the week whole or three days long in turn (each period's wording), cycles counted or not.
    /// Then: a few hours with an unreadable scan log; a calm whole week and calm three days, never scanned; little free
    /// space never scanned (the scan idea); a scan with the disk never read (the clean-up idea's unread counter).
    /// - groups: the groups the platform records (Windows: no Xcode or Electron, `WinGroups`).
    /// - categories: the disk categories' keys, as the platform's scan records them.
    public static func reports(now: Date, groups: [AppGroup], categories: [String]) -> [WeeklyReport] {
        let chunks = stride(from: 0, to: categories.count, by: 5).map { Array(categories[$0..<min($0 + 5, categories.count)]) }
        let alerts = alerts(now: now, name: "")
        var out: [WeeklyReport] = []
        for (n, lead) in groups.enumerated() {
            var sizes = [lead.rawValue: 6.4]
            for (m, other) in groups.filter({ $0 != lead }).enumerated() { sizes[other.rawValue] = 5.9 - Double(m) * 0.4 }
            let minutes = n % 2 == 0 ? WeeklyReport.windowDays * 1440 : 3 * 1440
            let records = minuteRecords(now: now, count: minutes) { i, r in
                r.groups = sizes
                r.memMax = 14.2
                r.press = i < 45 ? PressureLevel.critical.rawValue : PressureLevel.normal.rawValue
                // Little free and growing: the clean-up idea is recommended and names its growth.
                r.diskTotal = 1_862.4
                r.diskFree = 140.5 - 38.2 * Double(i) / Double(minutes)
                r.batHealth = 93.6 - 2.1 * Double(i) / Double(minutes)
                r.cycles = n % 4 < 2 ? 1_184 + i / 1440 : nil
                r.tMax = i % 97 == 0 ? 104.6 : 71.3
            }
            let chunk = chunks.isEmpty ? [] : chunks[n % chunks.count]
            out.append(WeeklyReportBuilder.build(now: now, records: records, badLines: 1_284, scans: scans(now: now, chunk),
                                          alerts: alerts))
        }
        // A few hours: the memory rules have not run, the scan log could not be read, the disk is fine.
        out.append(WeeklyReportBuilder.build(now: now, records: minuteRecords(now: now, count: 7 * 60) { _, r in calm(&r) },
                                      scans: [], badScanLines: 2, alerts: []))
        // A whole calm week and three calm days, never scanned: nothing crossed a line, over each period.
        for minutes in [WeeklyReport.windowDays * 1440, 3 * 1440] {
            out.append(WeeklyReportBuilder.build(now: now, records: minuteRecords(now: now, count: minutes) { _, r in calm(&r) },
                                          scans: [], alerts: []))
        }
        out.append(WeeklyReportBuilder.build(now: now, records: minuteRecords(now: now, count: WeeklyReport.windowDays * 1440) { _, r in
            calm(&r)
            r.diskFree = 96.3
        }, scans: [], alerts: []))
        out.append(WeeklyReportBuilder.build(now: now, records: minuteRecords(now: now, count: 3 * 1440) { _, r in
            calm(&r)
            r.diskFree = nil
            r.diskTotal = nil
        }, scans: scans(now: now, Array(categories.prefix(5))), alerts: []))
        return out
    }

    /// One alert of each kind this week, with long figures; `name` stands for a job's or an app's name.
    public static func alerts(now: Date, name: String) -> [Alert] {
        AlertKind.allCases.enumerated().map { n, kind in
            let facts: AlertFacts? = switch kind {
            case .pressure: .pressure(redSeconds: 3_725, biggest: GroupMemory(group: .blenderUnreal, bytes: 11_840_000_000))
            case .disk: .disk(percentFree: 9, free: 167_300_000_000, total: 1_862_400_000_000)
            case .jobMemory: .jobMemory(job: name, usedGB: 13.84, needGB: 8)
            case .jobTime: .jobTime(job: name, elapsedSeconds: 38_520, typicalSeconds: 21_960)
            case .leak: .leak(app: name, fromBytes: 1_284_000_000, toBytes: 11_906_000_000, hours: 23)
            case .timedJob: .timedJob(job: name, at: now.addingTimeInterval(37_800))
            case .stuckReporter: .stuckReporter(app: name, percent: 98, minutes: 2_160)
            // Its longer sentence, Windows' own: only Windows' fit check draws these.
            case .memoryWait: .memoryWait(job: name, startsAt: 23_600_000_000, free: 4_100_000_000, waitedSeconds: 3_840, promised: true)
            case .systemCrash: .systemCrash(SystemCrash(back: now, last: now.addingTimeInterval(-75), stop: "0x116", driver: "nvlddmkm.sys", jobs: [name, name]))
            case .selftest: nil
            }
            return Alert(kind: kind, key: "sample:\(kind.rawValue)", facts: facts, time: now.addingTimeInterval(-Double(n + 1) * 3_917))
        }
    }

    /// Two scans of these categories, five days apart: the first category shrinks, the rest grow, by sizes with every
    /// digit; 48.7 GB ticked, enough for the recommended clean-up.
    static func scans(now: Date, _ keys: [String]) -> [DiskScanRecord] {
        func bytes(_ n: Int, moved: Bool) -> UInt64 {
            let base = 188_400_000_000 - n * 23_700_000_000
            return UInt64(moved ? base + (n == 0 ? -9_870_000_000 : 1_230_000_000 * (n + 1)) : base)
        }
        let first = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, bytes($0, moved: false)) })
        let last = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, bytes($0, moved: true)) })
        return [DiskScanRecord(t: now.timeIntervalSince1970 - 5 * 86_400, bytes: first, tickedBytes: 0),
                DiskScanRecord(t: now.timeIntervalSince1970 - 3600, bytes: last, tickedBytes: 48_700_000_000)]
    }

    /// `count` minutes ending at `now`, one a minute, each filled by `fill(index, record)`.
    static func minuteRecords(now: Date, count: Int, _ fill: (Int, inout MinuteRecord) -> Void) -> [MinuteRecord] {
        let end = (now.timeIntervalSince1970 / 60).rounded(.down) * 60
        return (0..<count).map { i in
            var r = MinuteRecord(t: end - Double(count - 1 - i) * 60)
            fill(i, &r)
            return r
        }
    }

    static func calm(_ r: inout MinuteRecord) {
        r.groups = [AppGroup.apps.rawValue: 1.2]
        r.memMax = 6.1
        r.press = PressureLevel.normal.rawValue
        r.diskTotal = 1_862.4
        r.diskFree = 1_204.7
    }
}
