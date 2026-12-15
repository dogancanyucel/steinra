import Foundation

// M5 alerts (PLAN.md): memory pressure red for more than 30 s, startup disk under 15 % free, a heavy job over its budget
// (memory taken > its need, or running longer than 1.5 × its ledger median). Pure rules; the app delivers them.

public enum AlertKind: String, Codable, Sendable, CaseIterable {
    case pressure, disk, jobMemory, jobTime
    /// T43: one process grew for hours without coming down (`LeakWatch`). Rung once per process, not by `AlertEngine`.
    case leak
    /// T44: an agent set a timed job (`TimedNotices`). A notice, not a problem: the weekly report does not count it.
    case timedJob
    /// A crash reporter left spinning by a program that ended (`StuckWatch`, owner 2026-12-13). Rung once per process.
    case stuckReporter
    /// T133: an agent's job waited 30 min for memory (`MemoryWaitNotices`). A notice, not a problem: the weekly report
    /// does not count it.
    case memoryWait
    /// Delivered by `--alert-selftest` only, so the notification path can be seen without real memory pressure.
    /// Kept in the log so the page shows it, and left out of the weekly report.
    case selftest
}

public struct Alert: Codable, Sendable, Equatable, Identifiable {
    public var kind: AlertKind
    /// What "at most once per hour" counts: the kind, plus the job name for job alerts.
    public var key: String
    /// What happened, as facts; PulseText writes the title and body in the app's language when it is shown (T20).
    /// nil on a line written before T20, which carries its English `title` and `body` instead.
    public var facts: AlertFacts?
    /// The words of a line written before T20 (`alerts.jsonl`); nil on newer lines.
    public var title: String?
    public var body: String?
    public var time: Date
    public var id: String { key + "@\(time.timeIntervalSince1970)" }

    public init(kind: AlertKind, key: String, facts: AlertFacts?, time: Date) {
        self.kind = kind; self.key = key; self.facts = facts; self.time = time
    }
}

/// What an alert says, as numbers and names (T20: the log keeps facts, so a line reads in whatever language the app
/// speaks when it is shown).
public enum AlertFacts: Codable, Sendable, Equatable {
    case pressure(redSeconds: Int, biggest: GroupMemory?)
    case disk(percentFree: Int, free: UInt64, total: UInt64)
    case jobMemory(job: String, usedGB: Double, needGB: Double)
    case jobTime(job: String, elapsedSeconds: Double, typicalSeconds: Double)
    /// T43: the app's name as RAM per app shows it, and the lowest footprint of the run's first and last hour.
    case leak(app: String, fromBytes: UInt64, toBytes: UInt64, hours: Int)
    /// T44: the job's name as its agent gave it, and the time it may start.
    case timedJob(job: String, at: Date)
    /// The reporter's executable name, its share of one core in percent, and the minutes it has held it.
    case stuckReporter(app: String, percent: Int, minutes: Int)
    /// T133: the job's name as its agent gave it, the free memory it starts at, the free memory now, and how long it
    /// has waited.
    case memoryWait(job: String, startsAt: UInt64, free: UInt64, waitedSeconds: Int)
}

/// An app group and what it holds — "Browsers 6.2 GB" in the pressure alert.
public struct GroupMemory: Codable, Sendable, Equatable {
    public var group: AppGroup
    public var bytes: UInt64
    public init(group: AppGroup, bytes: UInt64) { self.group = group; self.bytes = bytes }
}

/// The heavy job holding the lock, as far as the alert rules need it.
public struct RunningJob: Sendable, Equatable {
    public var name: String
    public var needGB: Double
    /// What the job holds now (heavy-run writes it into its reservation); nil when no reservation was found.
    public var usedGB: Double?
    public var started: Date?
    /// Median duration of the name's successful runs; nil when it never finished before — then no time alert.
    public var typicalSeconds: Double?

    public init(name: String, needGB: Double, usedGB: Double?, started: Date?, typicalSeconds: Double?) {
        self.name = name; self.needGB = needGB; self.usedGB = usedGB; self.started = started; self.typicalSeconds = typicalSeconds
    }
}

public struct AlertInput: Sendable {
    public var pressure: PressureLevel
    public var diskFree: UInt64?
    public var diskTotal: UInt64?
    public var job: RunningJob?
    /// The biggest app group right now, named in the pressure alert when known.
    public var biggestGroup: GroupMemory?

    public init(pressure: PressureLevel, diskFree: UInt64? = nil, diskTotal: UInt64? = nil, job: RunningJob? = nil,
                biggestGroup: GroupMemory? = nil) {
        self.pressure = pressure; self.diskFree = diskFree; self.diskTotal = diskTotal; self.job = job
        self.biggestGroup = biggestGroup
    }
}

/// Fires an alert when its condition **starts**, and never the same key twice within an hour. Edge-triggered on purpose:
/// a disk that stays at 12 % free for a week would otherwise ring every hour (the plan's "at most once per hour" is a
/// ceiling, not a repeat). A condition that clears and returns after the hour fires again.
public struct AlertEngine: Sendable {
    public static let redSeconds: TimeInterval = 30
    public static let diskFreeFraction = 0.15
    public static let jobTimeFactor = 1.5
    public static let cooldown: TimeInterval = 3600

    private var redSince: Date?
    /// Keys whose condition was true at the last evaluation — an alert fires only on the false → true step.
    private var active: Set<String> = []
    private var lastFired: [String: Date] = [:]
    /// The kinds whose condition holds at the last evaluation, fired or not (a cooldown silences the notification, not
    /// the condition). The menu bar warning reads this, so it and the alerts share one rule (T24).
    public private(set) var holding: Set<AlertKind> = []

    /// `recent`: alerts already delivered (the log), so a relaunch inside the hour does not ring again.
    public init(recent: [Alert] = []) {
        for a in recent where (lastFired[a.key] ?? .distantPast) < a.time { lastFired[a.key] = a.time }
    }

    public mutating func evaluate(_ input: AlertInput, now: Date) -> [Alert] {
        var conditions: [(key: String, kind: AlertKind, facts: AlertFacts)] = []

        // Unknown is not red: a failed read neither starts nor continues a red streak.
        if input.pressure == .critical {
            if redSince == nil { redSince = now }
        } else {
            redSince = nil
        }
        if let since = redSince, now.timeIntervalSince(since) >= Self.redSeconds {
            let secs = Int(now.timeIntervalSince(since))
            conditions.append(("pressure", .pressure, .pressure(redSeconds: secs, biggest: input.biggestGroup)))
        }

        if let free = input.diskFree, let total = input.diskTotal, total > 0 {
            let fraction = Double(free) / Double(total)
            if fraction < Self.diskFreeFraction {
                let pct = Int((fraction * 100).rounded(.down))
                conditions.append(("disk", .disk, .disk(percentFree: pct, free: free, total: total)))
            }
        }

        if let job = input.job {
            if let used = job.usedGB, used > job.needGB {
                conditions.append(("jobMemory:" + job.name, .jobMemory, .jobMemory(job: job.name, usedGB: used, needGB: job.needGB)))
            }
            if let started = job.started, let typical = job.typicalSeconds, typical > 0 {
                let elapsed = now.timeIntervalSince(started)
                if elapsed > typical * Self.jobTimeFactor {
                    conditions.append(("jobTime:" + job.name, .jobTime,
                                       .jobTime(job: job.name, elapsedSeconds: elapsed, typicalSeconds: typical)))
                }
            }
        }

        let nowActive = Set(conditions.map(\.key))
        defer { active = nowActive; holding = Set(conditions.map(\.kind)) }
        var fired: [Alert] = []
        for c in conditions where !active.contains(c.key) {
            if let last = lastFired[c.key], now.timeIntervalSince(last) < Self.cooldown { continue }
            lastFired[c.key] = now
            fired.append(Alert(kind: c.kind, key: c.key, facts: c.facts, time: now))
        }
        return fired
    }

    /// What the Weekly report page lists: the alerts of the last 7 days before `now`, newest first. One rule for
    /// Monitor's list and the page — Pulse runs for weeks, and the list was trimmed only when a new alert came, so a
    /// quiet week kept showing older alerts under "last 7 days".
    public static let pageWindow: TimeInterval = 7 * 86_400
    public static func lastWeek(_ alerts: [Alert], now: Date) -> [Alert] {
        alerts.filter { $0.time >= now.addingTimeInterval(-pageWindow) && $0.time <= now }.sorted { $0.time > $1.time }
    }
}
