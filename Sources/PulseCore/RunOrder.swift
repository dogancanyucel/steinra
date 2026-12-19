import Foundation

/// A running process, told apart from a later process that reuses its pid by its start time. Every signal Pulse sends
/// checks both first, so a pid freed by a finished job is never hit.
public struct JobKey: Hashable, Codable, Sendable, CustomStringConvertible {
    public var pid: Int32
    /// Seconds since 1970 as the kernel reports the start; 0 when it could not be read. Such a key reaches no process
    /// (Pause, Resume and Stop check the start) and the run order never takes it (`RunOrder.add`, `step`); two of one pid
    /// are still equal by value, so nothing may keep one to stand for a later process.
    public var started: Double

    public init(pid: Int32, started: Date?) {
        self.pid = pid
        self.started = started?.timeIntervalSince1970 ?? 0
    }

    public init(_ row: ProcessRow) { self.init(pid: row.pid, started: row.started) }

    public var description: String { "pid \(pid)" }
}

extension Date {
    /// Less than `limit` from now. A moment that much later than now is a clock set back since: its age is unknown, never
    /// "just now" until the clock is back where it was (T148).
    public func isWithin(_ limit: TimeInterval, of now: Date) -> Bool { abs(now.timeIntervalSince(self)) < limit }
}

/// When the process list was read: the date rows and waits are judged by, and two clocks nobody can set. A clock set back
/// froze the page and the run order until it was back where it had been, and a gap with the Mac asleep read as CPU time
/// nobody used (T148).
public struct ReadTime: Sendable {
    public let date: Date
    /// Goes on while the Mac sleeps: which of two readings is newer, and how old one is.
    public let steady: ContinuousClock.Instant
    /// Stands still while the Mac sleeps, as a process's CPU time does.
    let awake: SuspendingClock.Instant

    public init(date: Date = Date(), steady: ContinuousClock.Instant = .now, awake: SuspendingClock.Instant = .now) {
        self.date = date; self.steady = steady; self.awake = awake
    }

    public func isNewer(than other: ReadTime) -> Bool { steady > other.steady }
    /// Seconds since it, sleep included.
    public func age(now: ContinuousClock.Instant = .now) -> TimeInterval { (now - steady) / .seconds(1) }
    /// Seconds the Mac was awake between an earlier reading and this one: what CPU percents divide by.
    public func awakeSince(_ earlier: ReadTime) -> TimeInterval { (awake - earlier.awake) / .seconds(1) }
}

/// Two readers feed the run order — My jobs' refresh and the order's own check — and each reads the process list before
/// it waits. A reading taken earlier can finish later; applied, it would not contain a job that just joined, and the
/// order would take that job for ended and wake it (change scan, 2026-11-14). Only a reading newer than the last one
/// applied is used.
public struct Freshness: Sendable {
    public private(set) var newest: ReadTime?
    public init() {}

    public mutating func accept(_ readAt: ReadTime) -> Bool {
        if let newest, !readAt.isNewer(than: newest) { return false }
        newest = readAt
        return true
    }
}

/// The processes one job's signal goes to.
public enum ProcessTree {
    /// The root and everything under it, except a subtree another listed job owns (that job has its own row, its own
    /// buttons and its own place in the order — pausing a Claude Code session must not pause the render it started
    /// when the render runs first), except a gate client's subtree (`ActiveWork.isRelay`: pausing a session must not
    /// freeze a client waiting for its grant — it would never start its job while the gate kept its memory reserved —
    /// nor stop the gate's job, which has its own row) and except `never` (Pulse itself). Only the owner's processes;
    /// the root is first.
    public static func members(of root: Int32, rows: [ProcessRow], myUID: UInt32, otherRoots: Set<Int32>,
                               never: Set<Int32>) -> [ProcessRow] {
        var children: [Int32: [ProcessRow]] = [:]
        for r in rows where r.pid != r.ppid { children[r.ppid, default: []].append(r) }
        guard let top = rows.first(where: { $0.pid == root }), top.uid == myUID, !never.contains(root) else { return [] }
        var out = [top], queue = [root], seen: Set<Int32> = [root]
        while let pid = queue.popLast() {
            for c in children[pid] ?? [] where !seen.contains(c.pid) {
                seen.insert(c.pid)
                if otherRoots.contains(c.pid) || never.contains(c.pid) || c.uid != myUID || ActiveWork.isRelay(c.path) { continue }
                out.append(c)
                queue.append(c.pid)
            }
        }
        return out
    }
}

extension ProcessTree {
    /// The processes other rows own, which a signal to `job` must not reach: their own and their pipelines' other commands.
    /// Without those, Pause on a session froze the `tail` of a `blender … | tail` under it and stalled the render.
    public static func otherRoots(_ work: [WorkItem], wrapped: [Int32], than job: JobKey) -> Set<Int32> {
        Set(work.filter { $0.key != job }.flatMap { [$0.pid] + $0.pipeline } + wrapped).subtracting([job.pid])
    }

    /// A row's processes when the row is a pipeline (`WorkItem.pipeline`, T144): its own tree and each other command's,
    /// so Pause on `python x.py | tail -15` holds the tail too instead of leaving it waiting on a frozen writer.
    public static func members(of root: Int32, pipeline: [Int32], rows: [ProcessRow], myUID: UInt32, otherRoots: Set<Int32>,
                               never: Set<Int32>) -> [ProcessRow] {
        guard let first = members(of: root, rows: rows, myUID: myUID, otherRoots: otherRoots, never: never).first else { return [] }
        var seen: Set<Int32> = []
        return ([first.pid] + pipeline).flatMap { members(of: $0, rows: rows, myUID: myUID, otherRoots: otherRoots, never: never) }
            .filter { seen.insert($0.pid).inserted }
    }
}

/// The owner's run order (2026-11-14, DECISIONS): the jobs in it run one after another, the rest wait paused. Since
/// T30 (owner 2026-11-16: "there is GPU and RAM, so why do jobs wait instead of starting" → "run the
/// laptop at full capacity but still let me use it freely") a waiting job runs as soon as the Mac has room for it by
/// the gate's rule (`Gate.room`): the order says who goes first, not that only one goes. While an order is on, work
/// that starts later joins its end after `joinDelay` seconds unless the owner adds it sooner or leaves it running.
public struct RunOrder: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public var key: JobKey
        public var name: String
        /// A render: it may keep the GPU busy, so it runs only while the GPU is not. A command needs memory only.
        public var gpu: Bool
        public var id: JobKey { key }
    }

    /// Owner: "if I do nothing for 10 seconds, let it join the order by itself".
    public static let joinDelay: TimeInterval = 10
    /// What a paused job is counted as needing to go on: nothing more than it holds — a paused process keeps its
    /// memory, which the reading already counts as used. The gate's margin (4 GB) stays free for the owner's own apps
    /// ("esnek kullanma"); a job that then grows is caught by memory pressure (`step`).
    public static let resumeNeed: UInt64 = 0

    public private(set) var entries: [Entry] = []
    /// Work the order leaves alone: what was running when the order started, and what the owner chose to leave running.
    public private(set) var settled: Set<JobKey> = []
    /// When the order's first look was: work started before it was running then, whenever it is first listed.
    private var began: Date?
    /// Work that started while the order was on → when it was first seen.
    public private(set) var arriving: [JobKey: Date] = [:]
    /// Entries after #1 that run because the Mac had room → when they were let run.
    public private(set) var roomy: [JobKey: Date] = [:]
    /// Why the first waiting entry waits; nil when none waits.
    public private(set) var waitReason: GateWait?
    /// The entries the last step let run.
    private var ranLast: Set<JobKey> = []
    /// A waiting entry the owner moved above the running #1: that one runs on, and this one starts when there is room or
    /// nothing else in the order runs (owner, 2026-12-19: a move decides only who starts next).
    private var movedUp: JobKey?
    /// #1 that does not run: gamer mode is on and it did not run before (T101 / T115: nothing new starts while the owner
    /// plays; one he adds as #1 meanwhile too, owner 2026-12-19), or it was `movedUp` and has no room yet. nil otherwise.
    public private(set) var heldFirst: JobKey?

    public init() {}

    /// The order itself, without the live numbers of why a job waits.
    public var withoutReason: RunOrder {
        var o = self
        o.waitReason = nil
        return o
    }

    public var isOn: Bool { !entries.isEmpty }

    public func position(of key: JobKey) -> Int? { entries.firstIndex { $0.key == key } }

    /// Runs now: first in the order (unless it is held, `heldFirst`), or let run because the Mac had room.
    public func isRunning(_ key: JobKey) -> Bool { (entries.first?.key == key && heldFirst != key) || roomy[key] != nil }

    /// When the arriving job joins on its own; nil when it is not arriving.
    public func joinsAt(_ key: JobKey) -> Date? { arriving[key].map { $0.addingTimeInterval(Self.joinDelay) } }

    /// - present: every listed job now. The first add starts the order, and what already runs is left alone — only
    ///   work that starts later joins by itself.
    ///   A key with an unread start is not taken (`JobKey.started`).
    public mutating func add(_ key: JobKey, name: String, gpu: Bool, present: [JobKey]) {
        guard key.started > 0, position(of: key) == nil else { return }
        if entries.isEmpty { settled = Set(present); arriving = [:] }
        entries.append(Entry(key: key, name: name, gpu: gpu))
        settled.remove(key)
        arriving[key] = nil
    }

    /// Out of the order for good: a job in it, or one still arriving that the owner paused, resumed or stopped himself
    /// before it had a place (T148: skipped, it joined at 10 s and the order woke his pause).
    public mutating func remove(_ key: JobKey) {
        entries.removeAll { $0.key == key }
        roomy[key] = nil
        arriving[key] = nil
        ranLast.remove(key)
        settled.insert(key)
        if entries.isEmpty { reset() }
    }

    public mutating func leaveRunning(_ key: JobKey) {
        arriving[key] = nil
        settled.insert(key)
    }

    /// Moves the job one place up (-1) or down (+1).
    public mutating func move(_ key: JobKey, by offset: Int) {
        guard let i = position(of: key) else { return }
        let j = i + offset
        guard entries.indices.contains(j), let first = entries.first?.key else { return }
        entries.swapAt(i, j)
        guard let next = entries.first?.key, next != first else { return }
        // Let run long ago: its load is in the reading already.
        if ranLast.contains(first) { roomy[first] = .distantPast }
        movedUp = ranLast.contains(next) ? nil : next
    }

    public mutating func reset() {
        entries = []; settled = []; began = nil; arriving = [:]; roomy = [:]; waitReason = nil; ranLast = []; movedUp = nil; heldFirst = nil
    }

    public struct Step: Sendable, Equatable {
        /// #1 when it runs; nil when the order is off or #1 is held (`heldFirst`).
        public var run: JobKey?
        /// Jobs after #1 that run because the Mac has room.
        public var alsoRun: [JobKey]
        public var wait: [JobKey]
        /// Arriving jobs that joined the end on this step, by themselves.
        public var joined: [JobKey]
        /// Entries whose process is gone (finished, stopped, crashed).
        public var ended: [JobKey]
    }

    /// One look at the Mac.
    /// - living: every process alive now.
    /// - work: the listed jobs now, with their names and whether they are renders, in the page's order.
    /// - reading: the gate's last reading of memory, pressure and GPU; nil when there is none (then nothing past #1
    ///   is let run: unknown is never read as room).
    /// - others: the gate's own jobs still loading, so the two lines do not hand out the same room twice.
    /// - paused: jobs the owner or somebody else paused (Ctrl-Z). One that is arriving does not join — the order would
    ///   wake a pause that is not its own — and its ten seconds start once it runs again.
    /// - gamerMode: the owner's switch itself, known while no reading is fresh; nil = as the reading says.
    public mutating func step(living: Set<JobKey>, work: [(key: JobKey, name: String, gpu: Bool)], now: Date,
                              reading: GateReading?, others: [Gate.Loading] = [], paused: Set<JobKey> = [],
                              gamerMode: Bool? = nil) -> Step {
        let ended = entries.filter { !living.contains($0.key) }.map(\.key)
        entries.removeAll { !living.contains($0.key) }
        guard isOn else {
            reset()
            return Step(run: nil, alsoRun: [], wait: [], joined: [], ended: ended)
        }
        // A moment later than now: the clock was set back. The wait it starts begins again, instead of lasting until the
        // clock is back where it was.
        arriving = arriving.filter { living.contains($0.key) }.mapValues { min($0, now) }
        roomy = roomy.filter { key, _ in entries.dropFirst().contains { $0.key == key } }.mapValues { min($0, now) }
        if movedUp != entries.first?.key || roomy.isEmpty { movedUp = nil }
        let start = min(began ?? now, now)
        began = start
        var joined: [JobKey] = []
        for (key, name, gpu) in work where position(of: key) == nil && !settled.contains(key) {
            // Older than the order, or of an unknown age (an unread start): never joins by itself.
            if key.started <= 0 || key.started < start.timeIntervalSince1970 { settled.insert(key); continue }
            if paused.contains(key) { arriving[key] = nil; continue }
            guard let seen = arriving[key] else { arriving[key] = now; continue }
            if now.timeIntervalSince(seen) >= Self.joinDelay {
                entries.append(Entry(key: key, name: name, gpu: gpu))
                arriving[key] = nil
                joined.append(key)
            }
        }
        // The press counts at once, not from the gate's next look on.
        let gamer = gamerMode ?? reading?.gamerMode ?? false
        var reading = reading
        reading?.gamerMode = gamer
        letRun(now: now, reading: reading, others: others)
        // #1 always runs, except one gamer mode holds (it did not run yet) and one moved up that has no room yet.
        let first = entries.first?.key
        if let first, gamer, !ranLast.contains(first) {
            heldFirst = first
            waitReason = .gamerMode
        } else {
            heldFirst = movedUp
        }
        let rest = entries.dropFirst()
        let wait = (heldFirst.map { [$0] } ?? []) + rest.filter { roomy[$0.key] == nil }.map(\.key)
        ranLast = Set(entries.map(\.key)).subtracting(wait)
        return Step(run: heldFirst == nil ? entries.first?.key : nil, alsoRun: rest.filter { roomy[$0.key] != nil }.map(\.key),
                    wait: wait, joined: joined, ended: ended)
    }

    /// Every waiting job the Mac has room for goes on, in order; a render let run less than `Gate.warmup` ago keeps the next
    /// render waiting until the GPU meter shows its load. A job that does not fit does not hold back one behind it
    /// that does — a command waits for nothing a render waits for ("tam kapasite"); the order decides who goes first
    /// when both fit. A job let run is not paused again here when room runs out: red pressure is the conductor's
    /// (`Conductor`), the one place that answers it.
    private mutating func letRun(now: Date, reading: GateReading?, others: [Gate.Loading]) {
        waitReason = nil
        let waiting = entries.enumerated().filter { i, e in i == 0 ? movedUp == e.key : roomy[e.key] == nil }.map(\.element)
        guard let reading else {
            if !waiting.isEmpty { waitReason = .unread }
            return
        }
        var loading = others + entries.filter { roomy[$0.key].map { now.timeIntervalSince($0) < Gate.warmup } ?? false }
            .map { Gate.Loading(need: Self.resumeNeed, gpu: $0.gpu) }
        for entry in waiting {
            if let why = Gate.room(need: Self.resumeNeed, gpu: entry.gpu, reading: reading, loading: loading) {
                waitReason = waitReason ?? why
                continue
            }
            if movedUp == entry.key { movedUp = nil } else { roomy[entry.key] = now }
            loading.append(Gate.Loading(need: Self.resumeNeed, gpu: entry.gpu))
        }
    }
}
