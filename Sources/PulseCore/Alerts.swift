import Foundation

// M5 alerts (PLAN.md): memory pressure red for more than 30 s, startup disk under 15 % free, a heavy job over its budget
// (memory taken > its need, or running longer than 1.5 × the middle of its earlier runs). Pure rules; the app delivers them.

public enum AlertKind: String, Codable, Sendable, CaseIterable {
    case pressure, disk, jobMemory, jobTime
    /// T43: one process grew for hours without coming down (`LeakWatch`). Rung once per process, not by `AlertEngine`.
    case leak
    /// T44: an agent set a timed job (`TimedNotices`). A notice, not a problem: the weekly report does not count it.
    case timedJob
    /// A crash reporter left spinning by a program that ended (`StuckWatch`, owner 2026-12-13), or on Windows a program that has ended itself (T343). Rung once per process.
    case stuckReporter
    /// T133: an agent's job waited 30 min for memory (`MemoryWaitNotices`). A notice, not a problem: the weekly report
    /// does not count it.
    case memoryWait
    /// T361: the whole computer crashed and is up again (`SystemCrash`). Told once, by the Steinra that starts after it.
    case systemCrash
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
    /// T299: the disk fills up now (`DiskFall`). `leftSeconds`: until nothing is left at the last minute's pace. `writer`: nil when nobody could say.
    case diskFilling(free: UInt64, total: UInt64, leftSeconds: Int, writer: DiskWriter?)
    case jobMemory(job: String, usedGB: Double, needGB: Double)
    case jobTime(job: String, elapsedSeconds: Double, typicalSeconds: Double)
    /// T43: the app's name as RAM per app shows it, and the lowest footprint of the run's first and last hour.
    case leak(app: String, fromBytes: UInt64, toBytes: UInt64, hours: Int)
    /// T44: the job's name as its agent gave it, and the time it may start.
    case timedJob(job: String, at: Date)
    /// The reporter's executable name, its share of one core in percent, and the minutes it has held it. `hasEnded`: it is no reporter, the program itself has ended and not gone;
    /// nil in a log written before.
    case stuckReporter(app: String, percent: Int, minutes: Int, hasEnded: Bool? = nil)
    /// T133: the job's name as its agent gave it, the free memory it starts at, the free memory now, and how long it
    /// has waited. `promised` as in `GateWait.memory`: `free` is what Windows can still promise.
    case memoryWait(job: String, startsAt: UInt64, free: UInt64, waitedSeconds: Int, promised: Bool? = nil)
    case systemCrash(SystemCrash)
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
    /// How long the earlier runs of its name took (`PastRuns.of`).
    public var runs: [Double]
    /// Their middle; nil under three of them — then no time alert: half of all second runs take longer than the first.
    public var typicalSeconds: Double? { PastRuns.usual(runs) }
    /// heavy-run's own process, and whose it is (`JobOwners`); nil when nobody can say.
    public var pid: Int32 = 0
    public var agent: String?

    public init(name: String, needGB: Double, usedGB: Double?, started: Date?, runs: [Double], pid: Int32 = 0, agent: String? = nil) {
        self.name = name; self.needGB = needGB; self.usedGB = usedGB; self.started = started; self.runs = runs
        self.pid = pid; self.agent = agent
    }
}

public struct AlertInput: Sendable {
    public var pressure: PressureLevel
    public var diskFree: UInt64?
    public var diskTotal: UInt64?
    /// The disk on its way to full (`DiskFall`), and who writes.
    public var filling: DiskFall.Filling?
    public var writer: DiskWriter?
    /// macOS clears old files after a restart (`RestartClearing`): a low disk is not told of before it is done, for the number still rises. One that fills up is.
    public var isClearing = false
    public var job: RunningJob?
    /// The biggest app group right now, named in the pressure alert when known.
    public var biggestGroup: GroupMemory?

    public init(pressure: PressureLevel, diskFree: UInt64? = nil, diskTotal: UInt64? = nil, job: RunningJob? = nil,
                biggestGroup: GroupMemory? = nil, filling: DiskFall.Filling? = nil, writer: DiskWriter? = nil) {
        self.pressure = pressure; self.diskFree = diskFree; self.diskTotal = diskTotal; self.job = job
        self.biggestGroup = biggestGroup; self.filling = filling; self.writer = writer
    }
}

/// Rings once for each time a condition holds, and never the same key twice within an hour: a disk that stays at 12 % free for
/// a week rings once (the plan's "at most once per hour" is a ceiling, not a repeat). A condition that clears and comes back
/// within the hour rings when the hour is up, if it still holds then: dropped for good, red memory that came back after ten
/// calm minutes and stayed for six hours never rang (T206). A disk around its line is one low disk, told once (`diskClear`, T255).
public struct AlertEngine: Sendable {
    public static let redSeconds: TimeInterval = 30
    public static let diskFreeFraction = 0.15
    /// A disk once told of as low is over it when it has stayed over the line this long, or has had twice the line free. Every build and render takes it over the
    /// line and back, and macOS's own number takes some 40 GB it could purge in and out within a minute: from 2026-12-22 to 24 it crossed the line 61 times, and
    /// Steinra told of it 20 times.
    public static let diskClear: TimeInterval = 6 * 3600
    /// Under this it is told of once more: the first notice may be days old by then.
    public static let diskLowFraction = 0.05
    /// And under this: the next build has no room.
    public static let diskOutFraction = 0.01
    /// The disk's lines, each under the one before it.
    static let diskLines: [(key: String, under: Double)] = [("disk", diskFreeFraction), ("diskLow", diskLowFraction), ("diskOut", diskOutFraction)]
    /// A disk that fills up is told of again this soon: it is over in minutes, and the next time may be the one that ends in a full disk.
    public static let fillingCooldown: TimeInterval = 600
    static let fillingKey = "filling"
    public static let jobTimeFactor = 1.5
    public static let cooldown: TimeInterval = 3600
    /// Two looks further apart than this had a sleep between them (they come every 2 to 5 s): that time is neither red nor
    /// running time. A lid closed for the night read as "red for 8 hours" and as a job that ran too long (T206).
    public static let maxGap: TimeInterval = 60

    /// How old the list of what holds the memory may be: a minute, and while memory is red eight seconds. The notice comes `redSeconds` into the red, and named what
    /// had been biggest before the program came that filled it: "Claude, 1.8 GB" on a PC where Unreal held 14 (T266).
    public static let listAge: TimeInterval = 60, redListAge: TimeInterval = 8
    /// Whether that list has to be read again. A time that lies ahead of now is a clock set back: read again too.
    public static func wantsList(readAt: Date?, pressure: PressureLevel, now: Date) -> Bool {
        readAt.map { !$0.isWithin(pressure == .critical ? redListAge : listAge, of: now) } ?? true
    }

    private var redSince: Date?
    private var firstLook: Date?, lastLook: Date?
    /// The sleeps seen: when each ended and how long it was, for jobs that began before them.
    private var sleeps: [(end: Date, seconds: TimeInterval)] = []
    /// When each condition that holds now began to hold.
    private var began: [String: Date] = [:]
    /// Keys told of since their condition began to hold; the others still owe a ring.
    private var told: Set<String> = []
    private var lastFired: [String: Date] = [:]
    /// Since when the disk is back over a line it was told of; whether it has had twice the line free since the last notice.
    private var overLine: [String: Date] = [:]
    private var hadRoom = false
    /// The first look that judged the disk's lines: not one while macOS clears after a restart.
    private var firstLines: Date?
    /// The kinds whose condition holds at the last evaluation, fired or not (a cooldown silences the notification, not
    /// the condition). The menu bar warning reads this, so it and the alerts share one rule (T24). A disk that fills up is not among them: over its lines
    /// "under 15 % free" would be wrong, and `DiskFall` says how soon.
    public private(set) var holding: Set<AlertKind> = []

    /// `recent`: alerts already delivered (the log), so a relaunch inside the hour does not ring again.
    public init(recent: [Alert] = []) {
        for a in recent where (lastFired[a.key] ?? .distantPast) < a.time { lastFired[a.key] = a.time }
    }

    public mutating func evaluate(_ input: AlertInput, now: Date) -> [Alert] {
        var conditions: [(key: String, kind: AlertKind, facts: AlertFacts)] = []
        if let last = lastLook, now.timeIntervalSince(last) > Self.maxGap {
            // Told before the sleep and red at the first look after it: one red, told once.
            redSince = told.contains("pressure") && input.pressure == .critical ? now - Self.redSeconds : nil
            sleeps = sleeps.suffix(200) + [(now, now.timeIntervalSince(last))]
        }
        lastLook = now

        // Unknown is not red: a failed read neither starts nor continues a red streak.
        // A start later than now: the clock was set back, and the streak counts from here.
        if input.pressure == .critical {
            redSince = min(redSince ?? now, now)
        } else {
            redSince = nil
        }
        if let since = redSince, now.timeIntervalSince(since) >= Self.redSeconds {
            let secs = Int(now.timeIntervalSince(since))
            conditions.append(("pressure", .pressure, .pressure(redSeconds: secs, biggest: input.biggestGroup)))
        }

        if let free = input.diskFree, let total = input.diskTotal, total > 0 {
            let fraction = Double(free) / Double(total), facts = AlertFacts.disk(percentFree: Int((fraction * 100).rounded(.down)), free: free, total: total)
            if fraction >= 2 * Self.diskFreeFraction { hadRoom = true }
            // Before the lines it is about to pass: told of, it says them too.
            if let f = input.filling {
                conditions.append((Self.fillingKey, .disk, .diskFilling(free: f.free, total: total, leftSeconds: Int(min(f.left, DiskFall.calm)), writer: input.writer)))
            }
            for line in Self.diskLines where fraction < line.under && !input.isClearing { conditions.append((line.key, .disk, facts)) }
        }

        if let job = input.job {
            // A lock that names no memory (0) sets no line to pass.
            if let used = job.usedGB, job.needGB > 0, used > job.needGB {
                conditions.append(("jobMemory:" + job.name, .jobMemory, .jobMemory(job: job.name, usedGB: used, needGB: job.needGB)))
            }
            if let started = job.started, let typical = job.typicalSeconds, typical > 0 {
                let elapsed = now.timeIntervalSince(started) - sleeps.filter { $0.end > started && $0.end <= now }.reduce(0) { $0 + min($1.seconds, $1.end.timeIntervalSince(started)) }
                if elapsed > typical * Self.jobTimeFactor {
                    conditions.append(("jobTime:" + job.name, .jobTime,
                                       .jobTime(job: job.name, elapsedSeconds: elapsed, typicalSeconds: typical)))
                }
            }
        }

        let holds = Set(conditions.map(\.key)), first = firstLook ?? now
        firstLook = first
        if !input.isClearing, firstLines == nil { firstLines = now }
        began = began.filter { holds.contains($0.key) }
        // A moment later than now: the clock was set back, and the wait begins again.
        overLine = overLine.filter { !holds.contains($0.key) }.mapValues { min($0, now) }
        for key in told.subtracting(holds) where key.hasPrefix("disk") && overLine[key] == nil { overLine[key] = now }
        told = told.filter { key in holds.contains(key) || !hadRoom && (overLine[key].map { now.timeIntervalSince($0) < Self.diskClear } ?? false) }
        holding = Set(conditions.filter { $0.key != Self.fillingKey }.map(\.kind))
        var fired: [Alert] = []
        for c in conditions {
            // Red memory holds from the moment it turned red, not from the 30 s it takes to be told.
            let since = began[c.key] ?? (c.kind == .pressure ? redSince ?? now : now)
            began[c.key] = since
            guard !told.contains(c.key) else { continue }
            // The lowest line says it for those above it, and a disk that fills up for them all.
            if let line = Self.diskLines.firstIndex(where: { $0.key == c.key }),
               told.contains(Self.fillingKey) || Self.diskLines[(line + 1)...].contains(where: { holds.contains($0.key) }) { told.insert(c.key); continue }
            // One that lies ahead by more than the hour says nothing: the clock was set back.
            let isLine = c.kind == .disk && c.key != Self.fillingKey
            if let last = lastFired[c.key], last.timeIntervalSince(now) < Self.cooldown,
               now.timeIntervalSince(last) < (isLine && !hadRoom ? Self.diskClear : c.key == Self.fillingKey ? Self.fillingCooldown : Self.cooldown) {
                // It held at the first look already and the log has its alert: the Steinra before this one told of it.
                if since <= (isLine ? firstLines ?? first : first) { told.insert(c.key) }
                continue
            }
            lastFired[c.key] = now
            told.insert(c.key)
            if isLine { hadRoom = false }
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
