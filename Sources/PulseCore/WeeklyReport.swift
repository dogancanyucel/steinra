import Foundation

// M5 weekly report (PLAN.md): top RAM groups by p95, the disk and its growth, the alerts, then numbered optimization
// ideas made by rules — no AI, no network — in budget-first §D form (owner, 2026-11-12, DECISIONS.md). The owner ticks
// ideas; Pulse still does nothing by itself. The words — the ideas' lines, the notes, the saved Markdown — are PulseText's. Only what Pulse measured on this Mac: heavy-run's ledger is the owner's
// own tooling, not something a user of a store app has (owner, 2026-11-14: "heavy jobs are for me, not for an app that will
// go to the store" — the jobs list and the reservation ideas left the report; My jobs and the alerts keep theirs).

/// One finished disk scan, appended by the Clean up disk page: bytes per category (categories with an unknown size,
/// like snapshots, are absent rather than zero).
public struct DiskScanRecord: Codable, Sendable, Equatable {
    public var t: Double
    public var bytes: [String: UInt64]
    /// What the page ticks by default (regenerable caches) — the part an idea can promise without a judgement call.
    public var tickedBytes: UInt64
    public init(t: Double, bytes: [String: UInt64], tickedBytes: UInt64) {
        self.t = t; self.bytes = bytes; self.tickedBytes = tickedBytes
    }
}

public struct WeeklyReport: Sendable, Equatable {
    public struct GroupStat: Sendable, Equatable {
        public var group: AppGroup
        public var p95GB: Double
        public var maxGB: Double
        public var minutes: Int
    }

    public struct MemoryStat: Sendable, Equatable {
        public var p95UsedGB: Double?
        public var maxSwapGB: Double?
        public var redMinutes: Int
        public var yellowMinutes: Int
        public var pressureMinutes: Int   // minutes where pressure was read at all
    }

    public struct DiskStat: Sendable, Equatable {
        public var freeGB: Double?
        public var totalGB: Double?
        /// Used space at the end minus at the start of the week's records; nil with fewer than two readings.
        public var usedGrowthGB: Double?
        /// How long those two readings are apart. A report made a day after Pulse was installed covers that day, not the
        /// week: "+7.8 GB this week" was untrue on 2026-11-14 with 7.4 h recorded.
        public var usedGrowthSeconds: Double?
        public var lastScan: DiskScanRecord?
        /// Per category, last scan minus the one before it (only categories in both).
        public var scanGrowth: [String: Int64]
        /// Scan log lines that could not be read; with no readable scan, the report must not say none was saved.
        public var unreadableScans = 0
    }

    /// Battery health and cycles at the first and the last minute of the window that read them (T32). A capacity trend:
    /// health moves a point or two a year, so a week usually shows none — the line says so rather than hide it.
    public struct BatteryStat: Sendable, Equatable {
        public var firstHealth: Double
        public var lastHealth: Double
        public var firstCycles: Int?
        public var lastCycles: Int?
        /// How far apart the two readings are.
        public var seconds: Double
    }

    /// T94: the chip's heat over the minutes that read it — the hottest die, and the minutes it reached `Heat.hotAt`.
    public struct HeatStat: Sendable, Equatable {
        public var maxC: Double
        public var hotMinutes: Int
        public var minutes: Int
    }

    /// One §D line: `N. <what> — gain — cost/risk — effort — recommend` + `counter-argument:`. The rule's numbers are
    /// kept here; PulseText writes the line in the app's language (`Idea.what`, `gain`, … there).
    public struct Idea: Sendable, Equatable, Identifiable {
        /// Stable across rebuilds of the same week, so a tick stays on the right idea.
        public var id: String
        public var kind: Kind
        public var measured: Bool
        public var recommend: Bool

        public enum Kind: Sendable, Equatable {
            /// Close the app group that held the most while memory ran short; `heldGB` on average then.
            case closeGroup(AppGroup, heldGB: Double, redMinutes: Int, maxSwapGB: Double?, pressureAlerts: Int)
            /// The startup disk is low and no recent scan says what could go.
            case scanDisk
            /// The last scan found this much in caches the page ticks by default.
            case cleanCaches(gb: Double, growthGB: Double?, growth: Period?, freeFraction: Double?)
        }
    }

    /// The span a sentence speaks of: the whole week, or less when less is recorded.
    public enum Period: Sendable, Equatable {
        case thisWeek
        /// Over the last span between two disk readings ("over the last 16 h 40 min").
        case overTheLast(seconds: Double)
        /// The recorded span ("in the 7 h 30 min recorded").
        case recorded(seconds: Double)
    }

    /// Why some ideas could not be judged, shown instead of silence.
    public enum Note: Sendable, Equatable {
        case unreadableLines(Int)
        case fewHoursRecorded(Double)
        case noScan(unreadable: Bool)
    }

    public var from: Date
    public var to: Date
    /// Minutes recorded in the window and lines that could not be read.
    public var minutes: Int
    public var badLines: Int
    public var groups: [GroupStat]
    public var memory: MemoryStat
    public var disk: DiskStat
    public var alerts: [AlertKind: Int]
    public var ideas: [Idea]
    /// Why some ideas could not be judged ("only 3 h recorded"), shown instead of silence.
    public var notes: [Note]
    /// False while less than `minMinutesForMemoryIdeas` is recorded: the memory rules were not run at all.
    public var memoryJudged = true
    /// nil on a Mac without a battery, and until two minutes with a battery reading are recorded.
    public var battery: BatteryStat? = nil
    /// nil until a minute with a die reading is recorded.
    public var heat: HeatStat? = nil

    public static let windowDays = 7
    /// Memory ideas need a full day of records; less than that is a snapshot, not a week.
    public static let minMinutesForMemoryIdeas = 24 * 60

    /// The period the disk growth covers: "this week" only when its first and last readings span the week (to within
    /// an hour), otherwise that span, "over the last 7 h 24 min" — not "recorded": Pulse may have been off in between.
    /// nil without a growth.
    public var diskGrowthPeriod: Period? {
        guard let secs = disk.usedGrowthSeconds, disk.usedGrowthGB != nil else { return nil }
        return Self.period(spanning: secs)
    }

    /// The period the battery line covers, by the same rule as the disk growth.
    public var batteryPeriod: Period? { battery.map { Self.period(spanning: $0.seconds) } }

    static func period(spanning secs: Double) -> Period {
        secs >= Double(windowDays) * 86_400 - 3600 ? .thisWeek : .overTheLast(seconds: secs)
    }

    /// What Pulse watched: "this week" only with the week recorded (to within an hour), otherwise "in the 7 h 30 min
    /// recorded" — alerts and idea rules run only while Pulse runs, so "none this week" after 7 hours is not true.
    public var recordedPeriod: Period {
        minutes >= Self.windowDays * 1440 - 60 ? .thisWeek : .recorded(seconds: Double(minutes) * 60)
    }

    // The words (noScanText, noIdeaText, markdown) are PulseText's.

    /// The automatic report's moment, Sunday 18:00 (most of the week is in by then): this Sunday's when `now` is at or
    /// past it, else nil. A report counts as made only if saved since this moment — a "Save as file" from Wednesday is
    /// the same week's file and used to stop Sunday's whole-week report and its notification (T39 section 4).
    /// - made: the week whose automatic report was made last (`weekID`). After a flight west Sunday 18:00 comes a second time, and the
    ///   report was saved and told again (T206).
    public static func automaticDue(_ now: Date, calendar: Calendar, made: String? = nil) -> Date? {
        guard made != weekID(now), calendar.component(.weekday, from: now) == 1,
              let due = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now), now >= due else { return nil }
        return due
    }

    /// Whether the automatic report is tried now: five minutes after a failed save (a full disk, a folder refused). Tried at
    /// every look, a failure rebuilt the whole week every 2 s all Sunday evening (T202, G5-12); an hour later, one after 23:00 was never
    /// tried again and the week had no report (T223). A failure in the future (the clock was set back) holds nothing.
    public static func mayTryAgain(failedAt: Date?, now: Date) -> Bool {
        failedAt.map { $0 > now || now.timeIntervalSince($0) >= 300 } ?? true
    }

    /// "2026-W46" — the ISO week the report ends in; the saved file's name.
    public static func weekID(_ date: Date) -> String {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", c.yearForWeekOfYear!, c.weekOfYear!)
    }
}

public enum WeeklyReportBuilder {
    // Thresholds of the idea rules — named here so the report and the tests read the same numbers.
    static let redMinutesForIdea = 5
    static let redMinutesToRecommend = 30
    static let swapGBForIdea = 8.0
    static let groupGBForIdea = 2.0
    /// "Low" is the Health check's line (25 % free), so the report and the page that says "Free space needs attention"
    /// agree: at 20-25 % free the page asked for a cleanup while the report, on its own 20 %, offered nothing (T39
    /// section 4).
    public static var diskFreeFractionToRecommend: Double { HealthCheck.spaceAttention }
    static let scanGBForIdea = 5.0
    static let scanGBToRecommend = 20.0
    static let scanMaxAgeDays = 14.0

    public static func build(now: Date, records: [MinuteRecord], badLines: Int = 0,
                             scans: [DiskScanRecord], badScanLines: Int = 0, alerts: [Alert]) -> WeeklyReport {
        let from = now.addingTimeInterval(-Double(WeeklyReport.windowDays) * 86_400)
        // One record per minute, the last one read: a clock set back logs the same minutes again, and counting both
        // would inflate every minute count. The later lines carry the corrected time.
        var byMinute: [Double: MinuteRecord] = [:]
        for r in records where r.t >= from.timeIntervalSince1970 && r.t <= now.timeIntervalSince1970 { byMinute[r.t] = r }
        let recs = byMinute.values.sorted { $0.t < $1.t }

        // Groups: p95 over the minutes the groups were read. One that did not run then held nothing: over its own minutes alone an app
        // open for an hour a week stood above the one that was always there, and History's card said otherwise (T206).
        let perGroup = perMinute(recs)
        let groups = perGroup.map { g, vs in
            WeeklyReport.GroupStat(group: g, p95GB: percentile(vs, 0.95)!, maxGB: vs.max()!, minutes: vs.count { $0 > 0 })
        }.sorted { $0.p95GB != $1.p95GB ? $0.p95GB > $1.p95GB : $0.group < $1.group }

        let pressures = recs.compactMap(\.press)
        let memory = WeeklyReport.MemoryStat(
            p95UsedGB: percentile(recs.compactMap(\.memMax), 0.95), maxSwapGB: recs.compactMap(\.swap).max(),
            redMinutes: pressures.filter { $0 == PressureLevel.critical.rawValue }.count,
            yellowMinutes: pressures.filter { $0 == PressureLevel.warning.rawValue }.count,
            pressureMinutes: pressures.count)

        let diskReads = recs.filter { $0.diskFree != nil && $0.diskTotal != nil }
        var growth: Double?, growthSeconds: Double?
        // Two ways of counting what is free (`MinuteRecord.diskNow`) are some 50 GB apart: growth is told within the newest one.
        if let b = diskReads.last, let a = diskReads.first(where: { $0.diskNow == b.diskNow }), a.t < b.t {
            growth = (((b.diskTotal! - b.diskFree!) - (a.diskTotal! - a.diskFree!)) * 100).rounded() / 100
            growthSeconds = b.t - a.t
        }
        let sortedScans = scans.filter { $0.t <= now.timeIntervalSince1970 }.sorted { $0.t < $1.t }
        var scanGrowth: [String: Int64] = [:]
        if sortedScans.count >= 2 {
            let last = sortedScans[sortedScans.count - 1], prev = sortedScans[sortedScans.count - 2]
            // Sizes come from disk-scans.jsonl, which any program can write: one past Int64 trapped the report (T202).
            for (k, v) in last.bytes {
                if let p = prev.bytes[k], let now = Int64(exactly: v), let before = Int64(exactly: p) { scanGrowth[k] = now - before }
            }
        }
        let disk = WeeklyReport.DiskStat(freeGB: diskReads.last?.diskFree, totalGB: diskReads.last?.diskTotal,
                                         usedGrowthGB: growth, usedGrowthSeconds: growthSeconds,
                                         lastScan: sortedScans.last, scanGrowth: scanGrowth, unreadableScans: badScanLines)

        var alertCounts: [AlertKind: Int] = [:]
        // The test alert and the timed-job (T44) and long memory wait (T133) notices are not trouble the week had.
        for a in alerts where a.kind != .selftest && a.kind != .timedJob && a.kind != .memoryWait && a.time >= from && a.time <= now { alertCounts[a.kind, default: 0] += 1 }

        var notes: [WeeklyReport.Note] = []
        if badLines > 0 { notes.append(.unreadableLines(badLines)) }
        var ideas: [WeeklyReport.Idea] = []
        if recs.count >= WeeklyReport.minMinutesForMemoryIdeas {
            if let i = memoryIdea(recs, memory: memory, pressureAlerts: alertCounts[.pressure] ?? 0) { ideas.append(i) }
        } else {
            notes.append(.fewHoursRecorded(Double(recs.count) / 60))
        }
        var report = WeeklyReport(from: from, to: now, minutes: recs.count, badLines: badLines, groups: groups, memory: memory,
                                  disk: disk, alerts: alertCounts, ideas: [], notes: [])
        if let i = diskIdea(disk, period: report.diskGrowthPeriod, now: now) { ideas.append(i) }
        if disk.lastScan == nil { notes.append(.noScan(unreadable: disk.unreadableScans > 0)) }
        report.ideas = ideas
        report.notes = notes
        report.memoryJudged = recs.count >= WeeklyReport.minMinutesForMemoryIdeas
        let batteryReads = recs.filter { $0.batHealth != nil }
        if let a = batteryReads.first, let b = batteryReads.last, a.t < b.t {
            report.battery = WeeklyReport.BatteryStat(firstHealth: a.batHealth!, lastHealth: b.batHealth!,
                                                      firstCycles: a.cycles, lastCycles: b.cycles, seconds: b.t - a.t)
        }
        let heats = recs.compactMap(\.tMax)
        if let hottest = heats.max() {
            report.heat = WeeklyReport.HeatStat(maxC: hottest, hotMinutes: heats.filter { $0 >= Heat.hotAt }.count,
                                                minutes: heats.count)
        }
        return report
    }

    // MARK: rules

    /// What each group held in each minute the groups were read, 0 while it did not run; the groups seen at least once.
    static func perMinute(_ recs: [MinuteRecord]) -> [AppGroup: [Double]] {
        let read = recs.compactMap(\.groups), seen = Set(read.flatMap(\.keys)).compactMap(AppGroup.init(rawValue:))
        return Dictionary(uniqueKeysWithValues: seen.map { g in (g, read.map { $0[g.rawValue] ?? 0 }) })
    }

    /// The minutes memory ran short: the red ones, else those with the swap past its line.
    static func shortMinutes(_ recs: [MinuteRecord]) -> [MinuteRecord] {
        let red = recs.filter { $0.press == PressureLevel.critical.rawValue }
        return red.count >= redMinutesForIdea ? red : recs.filter { ($0.swap ?? 0) >= swapGBForIdea }
    }

    /// Names the group that held the most memory while it ran short. Named by the week's percentiles it was Blender, calm all week,
    /// while Python held 30 GB in the red minutes (this Mac's log, 2026-12-22, T206).
    static func memoryIdea(_ recs: [MinuteRecord], memory m: WeeklyReport.MemoryStat, pressureAlerts: Int) -> WeeklyReport.Idea? {
        let held = perMinute(shortMinutes(recs)).mapValues { $0.reduce(0, +) / Double($0.count) }
        guard let most = held.filter({ $0.key != .system }).max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }),
              most.value >= groupGBForIdea else { return nil }
        return .init(id: "close:\(most.key.rawValue)",
                     kind: .closeGroup(most.key, heldGB: most.value, redMinutes: m.redMinutes, maxSwapGB: m.maxSwapGB,
                                       pressureAlerts: pressureAlerts),
                     measured: false, recommend: m.redMinutes >= redMinutesToRecommend)
    }

    /// - period: what the disk growth covers (`WeeklyReport.diskGrowthPeriod`).
    static func diskIdea(_ d: WeeklyReport.DiskStat, period: WeeklyReport.Period?, now: Date) -> WeeklyReport.Idea? {
        let lowFraction = (d.freeGB != nil && (d.totalGB ?? 0) > 0) ? d.freeGB! / d.totalGB! : nil
        let low = lowFraction.map { $0 < diskFreeFractionToRecommend } ?? false
        guard let scan = d.lastScan, now.timeIntervalSince1970 - scan.t <= scanMaxAgeDays * 86_400 else {
            guard low else { return nil }
            return .init(id: "disk:scan", kind: .scanDisk, measured: false, recommend: true)
        }
        let gb = Double(scan.tickedBytes) / 1e9
        guard gb >= scanGBForIdea || low else { return nil }
        let growth = d.usedGrowthGB.flatMap { $0 > 0 && period != nil ? $0 : nil }
        return .init(id: "disk:caches",
                     kind: .cleanCaches(gb: gb, growthGB: growth, growth: growth == nil ? nil : period, freeFraction: lowFraction),
                     measured: true, recommend: low || gb >= scanGBToRecommend)
    }

    // MARK: helpers

    /// Nearest-rank percentile (p95 of 20 values is the 19th); the median of an even count is the mean of the middle two.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        if p == 0.5 { return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2 }
        let rank = Int((p * Double(s.count)).rounded(.up))
        return s[max(0, min(s.count - 1, rank - 1))]
    }
}
