import Foundation

/// The gate (T27, owner 2026-11-16): agents such as Claude Code and Cursor ask Steinra before they start a heavy job
/// ("agents like Claude or Cursor should work in touch with this app"), and Steinra starts each one, in the order
/// asked, when the GPU and RAM are enough ("it should start and manage them when the GPU/RAM is enough"). A job asks *before* it starts, so
/// a waiting job holds no memory — unlike the run order, whose waiting jobs are paused processes that keep theirs.
///
/// The files (`gate/` under Application Support) have one writer each: a request is written and removed only by the
/// client that asked (the `steinra` command), a grant only by Steinra. Steinra removes a request only when its client
/// process is gone (it can no longer remove its own).

/// One job an agent asked to run.
public struct GateRequest: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// What the owner sees in My jobs, e.g. "trellis" or "render-shot-12".
    public var name: String
    public var folder: String
    public var command: [String]
    /// The most memory the job is expected to take, in bytes; nil when the caller did not say (`Gate.defaultNeed`).
    public var needRAM: UInt64?
    /// The job keeps the GPU busy (a render, a local model): it starts only while the GPU is not.
    public var gpu: Bool
    /// The waiting `steinra` process; a request whose client is gone is dropped.
    public var client: JobKey
    public var askedAt: Date
    /// The job's own process, written by the client once it started it — what Steinra pauses and resumes.
    public var child: JobKey?
    /// "cli" or "mcp": how the agent reached Steinra.
    public var via: String
    /// T44: a timed job (`steinra run --at`) — not started before this; nil for a job that may start now. Optional, so a
    /// request written before T44 reads as untimed.
    public var startAfter: Date?

    public init(id: String, name: String, folder: String, command: [String], needRAM: UInt64?, gpu: Bool,
                client: JobKey, askedAt: Date, child: JobKey? = nil, via: String, startAfter: Date? = nil) {
        self.id = id; self.name = name; self.folder = folder; self.command = command; self.needRAM = needRAM
        self.gpu = gpu; self.client = client; self.askedAt = askedAt; self.child = child; self.via = via
        self.startAfter = startAfter
    }

    /// Never above what `Gate.ramProblem` takes: a request file is another program's, and a need near `UInt64.max` plus the
    /// margin ended Steinra at every look (T150).
    public var need: UInt64 { min(needRAM ?? Gate.defaultNeed, Gate.mostNeed) }
    /// When the job joined the line for real: its time for a timed job, else when it asked. The line is in this order,
    /// so a timed job set last night does not jump the jobs asked before it came due (DECISIONS 2026-11-20 T44).
    public var dueAt: Date { max(askedAt, startAfter ?? askedAt) }
    /// A timed job before its time: not in the line yet. Judged by the time it was given, never by when it asked: once the
    /// clock is set back every waiting job had asked "later than now", and was held as a timed one until the clock was
    /// back where it had been (T196).
    public func isEarly(at now: Date) -> Bool { startAfter.map { $0 > now } ?? false }
}

/// Steinra's answer to one request.
public struct GateGrant: Codable, Sendable, Equatable {
    public var id: String
    public var grantedAt: Date
    public init(id: String, grantedAt: Date) { self.id = id; self.grantedAt = grantedAt }
}

/// What the gate needs to know about the Mac at one moment.
public struct GateReading: Sendable, Equatable {
    /// Memory a new job can take while pressure stays normal (`MemorySnapshot.forJobs`: free plus inactive pages).
    public var availableRAM: UInt64?
    /// What Windows can still promise: its commit limit (memory and page file) less all that programs have asked for, touched or not. At its end every
    /// program's next ask fails, however much memory is free. nil on the Mac, which has no such limit.
    public var commitFree: UInt64?
    public var pressure: PressureLevel
    /// The GPU's busy percent, averaged over the last few samples; nil when it could not be read.
    public var gpuBusy: Double?
    /// The Mac's memory; nil when unknown (then no cap applies).
    public var totalRAM: UInt64?
    /// A render runs now and is not paused — one the gate or the run order let run, render-run's, or one found in the
    /// process list that nobody queued (`ActiveWork.renderRunning`). It sets the stricter GPU limit (`Gate.gpuLimit`).
    public var renderRunning: Bool
    /// The CPU's busy percent over the same samples as `gpuBusy`, and the hottest temperature read, in °C (T105): the
    /// idle start's readings. nil where not read - the Mac until its own session passes them: then no idle start.
    public var cpuBusy: Double?
    public var celsius: Double?
    /// T94: the heat `Heat`'s lines are read on, in °C; nil when unread. At `Heat.hotAt` nothing new starts. The Mac's
    /// hottest SoC die; on Windows the hottest sensor, the same value as `celsius` (T116, owner 2026-12-06: one rule on
    /// both).
    public var hottestSoC: Double?
    /// T101: the owner turned gamer mode on — nothing new starts, whatever room the machine has.
    public var gamerMode: Bool

    public init(availableRAM: UInt64?, pressure: PressureLevel, gpuBusy: Double?, totalRAM: UInt64? = nil,
                renderRunning: Bool = false, cpuBusy: Double? = nil, celsius: Double? = nil, hottestSoC: Double? = nil,
                gamerMode: Bool = false, commitFree: UInt64? = nil) {
        self.commitFree = commitFree
        self.availableRAM = availableRAM; self.pressure = pressure; self.gpuBusy = gpuBusy; self.totalRAM = totalRAM
        self.renderRunning = renderRunning; self.cpuBusy = cpuBusy; self.celsius = celsius
        self.hottestSoC = hottestSoC; self.gamerMode = gamerMode
    }
}

extension GateReading {
    /// Windows' reading: its one temperature, the hottest sensor (T107), is both the idle start's `celsius` and `Heat`'s
    /// `hottestSoC` (T116), so the two rules never judge different sensors.
    public static func windows(availableRAM: UInt64?, pressure: PressureLevel, gpuBusy: Double?, totalRAM: UInt64?,
                               renderRunning: Bool, cpuBusy: Double?, celsius: Double?, gamerMode: Bool, commitFree: UInt64?) -> GateReading {
        GateReading(availableRAM: availableRAM, pressure: pressure, gpuBusy: gpuBusy, totalRAM: totalRAM,
                    renderRunning: renderRunning, cpuBusy: cpuBusy, celsius: celsius, hottestSoC: celsius,
                    gamerMode: gamerMode, commitFree: commitFree)
    }
}

/// Why a waiting job does not start yet. Unknown is never read as "free" (an unread sensor would otherwise start every
/// job at once).
public enum GateWait: Sendable, Equatable, Codable {
    case pressure(PressureLevel)
    /// T94: the heat (`GateReading.hottestSoC`) is at `Heat.hotAt` or above; the job starts once it is under that line.
    case heat(celsius: Double)
    /// `startsAt`: the free memory it starts at (`Gate.wanted`: its need plus the headroom) — what the owner is shown,
    /// since a row reading "needs 12 GB, 15 GB free" looked like a job that fits (T39). nil in a state written before.
    /// `promised`: true when `available` is what Windows can still promise (`GateReading.commitFree`), the smaller of the two then: called free
    /// memory, it stood beside a page that shows more free (T223, J7). Else nil, so an older `steinra` reads the state it knows.
    case memory(need: UInt64, available: UInt64, startsAt: UInt64? = nil, promised: Bool? = nil)
    /// The GPU is at or over `limit` (`Gate.gpuLimit`); nil in a state written before the limit was told.
    case gpuBusy(percent: Double, limit: Double? = nil)
    /// A GPU job started less than `Gate.warmup` ago and has not reached its load yet.
    case gpuJobStarting
    case unread
    /// T44: a timed job whose time has not come; at it, the job waits for room like any other.
    case timed(at: Date)
    /// T101: the owner's gamer mode is on; the job starts once he turns it off and the machine has room.
    case gamerMode
    /// T133: the job fits, but the first in line waits for memory and is `gap` short of its start — no more than this
    /// job would take — so it is held for at most `Gate.nearLineHold`. `first` is that job's name.
    case nearLine(first: String, gap: UInt64)
}

extension PressureLevel: Codable {}

public enum Gate {
    /// A job that does not say how much memory it takes is counted as this much (a mid-size local model or render).
    public static let defaultNeed: UInt64 = 4 << 30
    /// The largest ask there is (`ramProblem`).
    public static let mostNeed: UInt64 = 4096 << 30
    /// Memory left free after a new job's need, for the system and the apps the owner works in: 4 GB on the Mac (T30),
    /// 2 GB on Windows (owner, 2026-11-28, T81): the 15.7 GB laptop has ~6.7 GB available, so a 4 GB render waiting for
    /// 4 + 4 never started; 4 + 2 starts and stays ~1 GB above the red line.
    #if os(Windows)
    public static let margin: UInt64 = margin(windows: true)
    #else
    public static let margin: UInt64 = margin(windows: false)
    #endif
    public static func margin(windows: Bool) -> UInt64 { (windows ? 2 : 4) << 30 }
    /// A job granted less than this long ago is still loading: its declared need is held back from what is free, and a
    /// GPU job counts as busy even before the GPU meter shows it.
    public static let warmup: TimeInterval = 60
    /// A GPU job starts only while the GPU, averaged over the last samples, is under this — beside a running render.
    /// T30's limit: a second render on top of one only shares the GPU, neither finishes sooner.
    public static let gpuLimitBesideRender: Double = 50
    /// The same while no render runs (owner, T37, 2026-11-17: "80 % when idle"). Desktop load alone — WindowServer,
    /// Chrome, Photos' analysis — held the GPU at 59–66 % for 15+ minutes and starved two 4–6 GB Unreal jobs under the
    /// single 50 % limit. 80 is heavy-run's own "busy" line (`heavylib.GPU_BUSY` in claude-hooks), so `steinra status`
    /// and `heavy-run.sh status` call the same GPU busy.
    public static let gpuLimitIdle: Double = 80
    /// T105 (owner 2026-12-05, after job 107 waited 2 h for 5 GB with 3.9 GB free while the laptop sat idle; run outside
    /// the gate it peaked at 2.6 GB and free memory stayed 4.1 GB: start when CPU and GPU are idle, and check the
    /// temperature): an idle, cool machine starts a job once its own need is free, without `margin`. Idle is under these
    /// two (Levels.load calls 60 % busy attention), cool is Levels.soc's normal (under 75 °C).
    public static let idleCPU: Double = 30
    public static let idleGPU: Double = 20
    public static let coolCelsius: Double = 75

    /// Idle and cool, with nothing of the gate's still loading and no render running: T105's start without `margin`.
    /// Every reading must be there - an unread one is never read as idle.
    public static func idle(_ reading: GateReading, loading: [Loading]) -> Bool {
        guard let cpu = reading.cpuBusy, let gpu = reading.gpuBusy, let celsius = reading.celsius else { return false }
        return cpu < idleCPU && gpu < idleGPU && celsius < coolCelsius && loading.isEmpty && !reading.renderRunning
    }

    /// Why a job's memory ask is refused before it joins the line; nil when it may wait. One rule for `steinra run
    /// --ram` and MCP `run_job`'s `ram_gb` (T39, 2026-11-18: `run_job` with ram_gb 5000 answered "queued", its
    /// `steinra run` exited on the flag, and `job_status` read "starting" for ever).
    public enum RAMProblem: Sendable, Equatable {
        /// Not a number of GB above 0 and under 4096.
        case notAnAmount
        /// The ask plus `margin` is more than the Mac has: it would wait for ever.
        case neverFits(physical: UInt64)
    }

    public static func ramProblem(gb: Double, physical: UInt64) -> RAMProblem? {
        guard gb.isFinite, gb > 0, gb < 4096 else { return .notAnAmount }
        return UInt64(gb * Double(1 << 30)) + margin > physical ? .neverFits(physical: physical) : nil
    }

    /// T44: how far ahead a timed job may be set. A week covers "tonight" and "on Saturday"; further, the Mac has
    /// almost surely restarted (an update) and the waiting process with it (DECISIONS 2026-11-20 T44).
    public static let maxAhead: TimeInterval = 7 * 86_400

    /// Why a timed job's time is refused before it joins the line (one rule for `steinra run --at` and MCP `at`).
    public enum AtProblem: Error, Sendable, Equatable {
        /// Not `HH:MM`, `YYYY-MM-DDTHH:MM[:SS]` (local) or ISO 8601 with a zone.
        case notATime
        case past
        /// More than `maxAhead` from now.
        case tooFar
    }

    /// The moment a timed job may start. `HH:MM` is the next such minute (03:00 at 23:40 is tomorrow's); a full date
    /// without a zone is the Mac's local time; one with a zone (`Z`, `+01:00`) is that moment.
    /// - handedOn: the run carries the absolute time its starter (`steinra run --at`, MCP's run_job) already judged and
    ///   answered "set" for; a time that passed while it was handed on is taken, not refused (T113).
    public static func startTime(_ text: String, now: Date, calendar: Calendar = .current,
                                 handedOn: Bool = false) -> Result<Date, AtProblem> {
        let text = text.trimmingCharacters(in: .whitespaces)
        let date: Date
        if let clock = text.wholeMatch(of: /(\d{1,2}):(\d{2})/), let h = Int(clock.1), let m = Int(clock.2), h < 24, m < 60 {
            guard let next = calendar.nextDate(after: now, matching: DateComponents(hour: h, minute: m, second: 0),
                                               matchingPolicy: .nextTime) else { return .failure(.notATime) }
            date = next
        } else if let zoned = zonedFormatter.date(from: text) ?? zonedFormatter.date(from: text.replacingOccurrences(of: " ", with: "T")) {
            date = zoned
        } else if let local = localDate(text, calendar: calendar) {
            date = local
        } else {
            return .failure(.notATime)
        }
        if date <= now { return handedOn ? .success(date) : .failure(.past) }
        if date.timeIntervalSince(now) > maxAhead { return .failure(.tooFar) }
        return .success(date)
    }

    /// Made per call: a job's time is read once, and a shared formatter would need a lock in Swift 6.
    private static var zonedFormatter: ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    private static func localDate(_ text: String, calendar: Calendar) -> Date? {
        for pattern in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss"] {  // not words: date patterns
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = pattern
            f.isLenient = false
            if let d = f.date(from: text) { return d }
        }
        return nil
    }

    /// What a waiting client does while Steinra's state is stale (Steinra quit, crashed or not answering).
    public enum WhileStale: Sendable, Equatable {
        /// A timed job before its time (DECISIONS 2026-11-20 T44), or a script's quit that starts Steinra again itself.
        case keepWaiting
        /// Open Steinra: My jobs must always run while a job waits (owner, 2026-11-29, T90).
        case reopen
        /// The owner quit Steinra after being asked: the wait ends now, the job not started.
        case end
        /// Opening failed `maxReopens` times: count the stale time; past `giveUpAfter` the job ends without starting.
        case countDown
    }

    /// A Steinra that dies on every start is opened at most this often in one wait, then the wait counts down.
    public static let maxReopens = 3
    /// After a script's quit (`ClosedBy.backSoon`) a waiting client leaves Steinra to the script this long: quit.ps1 then
    /// install.ps1 takes ~40 s on the laptop; a client opening the old copy first would hold the file the install writes.
    public static let backSoonGrace: TimeInterval = 120

    /// `state` is the last state Steinra wrote (nil: none). A timed job before its time waits whatever happened; an
    /// owner's Quit before a timed job's time does not end it, since at its time it opens Steinra again (T44).
    public static func whileStale(startAfter: Date?, state: GateState?, now: Date, reopens: Int) -> WhileStale {
        if let startAfter, now < startAfter { return .keepWaiting }
        if let state, let closed = state.closedBy {
            if closed == .owner, state.time >= startAfter ?? .distantPast { return .end }
            if closed == .backSoon, state.time.isWithin(backSoonGrace, of: now) { return .keepWaiting }
        }
        return reopens < maxReopens ? .reopen : .countDown
    }

    /// The GPU limit a waiting GPU job is held to now.
    public static func gpuLimit(_ reading: GateReading) -> Double {
        reading.renderRunning ? gpuLimitBesideRender : gpuLimitIdle
    }
    /// A job never waits for more free memory than this share of the Mac: heavy-run measured that free memory on a busy
    /// 32 GB Mac rarely passes 60 %, and asking for more made every run wait its full time (heavy-job skill §1). macOS
    /// compresses and pages beyond that; pressure, which the gate also watches, says when it stops coping.
    public static let maxShareWaitedFor: Double = 0.6
    // Any job that fits starts, whatever waits before it (owner, 2026-12-14: "eger musaitse ram gpu baslasin"; it
    // replaced T36's 10 min no-pass cap and T132's 8 GB / 30 min window the same day; DECISIONS T36 row) - except
    // near the first's line (T133, below).

    /// T133 (owner, 2026-12-14): while the first in line waits for memory and is no further from its start than a later
    /// job that fits would take, that job is held - at most this long per approach, so a first the Mac never makes room
    /// for stalls nobody for long.
    public static let nearLineHold: TimeInterval = 600

    /// Since when the first in line has been near its start (T133). The caller keeps it between looks, as it keeps
    /// `gpuSeen`, and hands it back to `nearLine` and `reasons`.
    public struct NearLine: Sendable, Equatable {
        public var first: String
        public var since: Date
        public init(first: String, since: Date) { self.first = first; self.since = since }
    }

    /// The first's approach after this look. It begins when a later job that fits would be held, lasts while the same
    /// first waits for memory, and ends when it starts, stops waiting for memory, or every job that fits is far from
    /// it; with no later job that fits, nothing is decided and an approach under way goes on.
    public static func nearLine(previous: NearLine?, waiting: [GateRequest], running: [Running], reading: GateReading,
                                now: Date, owners: First = First()) -> NearLine? {
        let line = ordered(waiting.filter { !$0.isEarly(at: now) }, first: owners.ids)
        let why = reasons(waiting: line, running: running, reading: reading, now: now, owners: owners)
        // The owner's first project has its own hold (`reasons`): both together held a job for twenty minutes.
        guard let first = line.first, !owners.ids.contains(first.id), let gap = gap(of: first, why) else { return nil }
        let same = previous?.first == first.id ? previous : nil
        let fitting = line.dropFirst().filter { why[$0.id] == nil }
        if fitting.isEmpty { return same }
        guard fitting.contains(where: { gap <= $0.need }) else { return nil }
        return same ?? NearLine(first: first.id, since: now)
    }

    /// How much more must be free before the first starts, when it waits for memory.
    static func gap(of first: GateRequest, _ why: [String: GateWait]) -> UInt64? {
        guard case .memory(_, let available, let startsAt?, _) = why[first.id] else { return nil }
        return startsAt > available ? startsAt - available : 0
    }

    public struct Running: Sendable, Equatable {
        public var request: GateRequest
        public var grantedAt: Date
        public var paused: Bool
        /// T95: asked without `--gpu`, but its processes were seen using the GPU (`GPUUse`): a GPU job from then on.
        public var gpuSeen: Bool
        public init(request: GateRequest, grantedAt: Date, paused: Bool = false, gpuSeen: Bool = false) {
            self.request = request; self.grantedAt = grantedAt; self.paused = paused; self.gpuSeen = gpuSeen
        }
        /// Keeps the GPU busy: asked with `--gpu`, or seen on it.
        public var onGPU: Bool { request.gpu || gpuSeen }
    }

    public enum Decision: Sendable, Equatable {
        case grant(String)
        case wait(String, GateWait)
        case idle
    }

    /// The next step for the waiting line: the first request, in the order asked, that has room now. At most one per look, so the next reading already holds
    /// the job just started.
    /// - waiting: requests without a grant.
    /// - running: granted jobs whose client is still alive.
    /// - nearLine: the first's approach (`nearLine(previous:…)`); nil holds nobody.
    /// - owners: the requests of the project the owner put first (T209): they stand before the others.
    public static func next(waiting: [GateRequest], running: [Running], reading: GateReading, now: Date,
                            nearLine: NearLine? = nil, owners: First = First()) -> Decision {
        let line = ordered(waiting, first: owners.ids)
        guard let first = line.first else { return .idle }
        let why = reasons(waiting: line, running: running, reading: reading, now: now, nearLine: nearLine, owners: owners)
        if let starts = line.first(where: { why[$0.id] == nil }) { return .grant(starts.id) }
        return .wait(first.id, why[first.id] ?? .unread)
    }

    /// Why each waiting request does not start now; a request missing from the result may start. Each waits only for
    /// its own room (owner, 2026-12-14), never for a job asked before it - unless the first is near its start for
    /// under `nearLineHold` of its approach (`nearLine`, T133), or a job of the owner's first project waits, which holds every other for as
    /// long at most (T209).
    public static func reasons(waiting: [GateRequest], running: [Running], reading: GateReading, now: Date,
                               nearLine: NearLine? = nil, owners: First = First()) -> [String: GateWait] {
        var why: [String: GateWait] = [:]
        // A timed job before its time is not in the line yet: it neither starts nor holds the line as its first.
        for r in waiting where r.isEarly(at: now) { why[r.id] = .timed(at: r.dueAt) }
        let line = ordered(waiting.filter { !$0.isEarly(at: now) }, first: owners.ids)
        guard let first = line.first else { return why }
        let (reading, loading) = judged(reading, running: running, now: now)
        for r in line {
            let heatHolds = !(owners.ignoresHeat && owners.ids.contains(r.id))
            if let own = room(need: r.need, gpu: r.gpu, reading: reading, loading: loading, heatHolds: heatHolds) { why[r.id] = own }
        }
        // Said as T133's hold is: an older `steinra` that reads the state knows no other word for it, and would take Steinra for gone.
        // Ten minutes of the held job's own waiting: counted by the first project's, each new job of it began them again, and with two agents
        // on it another project's small job did not start in four hours.
        if let waits = line.first(where: { owners.ids.contains($0.id) && why[$0.id] != nil }) {
            let gap = gap(of: waits, why) ?? 0
            for r in line where !owners.ids.contains(r.id) && why[r.id] == nil && max(r.dueAt, owners.since).isWithin(nearLineHold, of: now) {
                why[r.id] = .nearLine(first: waits.name, gap: gap)
            }
        }
        if let nearLine, nearLine.first == first.id, nearLine.since.isWithin(nearLineHold, of: now),
           let gap = gap(of: first, why) {
            for r in line.dropFirst() where why[r.id] == nil && gap <= r.need { why[r.id] = .nearLine(first: first.name, gap: gap) }
        }
        return why
    }

    /// The reading and the loading jobs one look judges every waiting job with: a job granted under `warmup` ago is
    /// still loading, and the gate's own unpaused GPU job counts as a render (a local model is a command in the process
    /// list, not a render).
    static func judged(_ reading: GateReading, running: [Running], now: Date) -> (GateReading, [Loading]) {
        let loading = running.filter { $0.grantedAt.isWithin(warmup, of: now) }.map { Loading(need: $0.request.need, gpu: $0.onGPU) }
        var reading = reading
        // So does one asked without `--gpu` that was seen on the GPU (T95).
        if running.contains(where: { $0.onGPU && !$0.paused }) { reading.renderRunning = true }
        return (reading, loading)
    }

    /// The free memory a waiting job starts at now, as `reasons` judges it: what its row tells `steinra status` (T36),
    /// the same line its memory reason carries (T113: the row read the idle line while a granted job still loaded).
    public static func startsAt(need: UInt64, reading: GateReading, running: [Running], now: Date) -> UInt64 {
        let (reading, loading) = judged(reading, running: running, now: now)
        return wanted(need: need, totalRAM: reading.totalRAM, idle: idle(reading, loading: loading))
    }

    /// The free memory a job waits for: its need plus `margin` (only its need on an idle, cool machine, T105), but never
    /// more than `maxShareWaitedFor` of the Mac.
    public static func wanted(need: UInt64, totalRAM: UInt64?, idle: Bool = false) -> UInt64 {
        let wanted = idle ? need : need + margin
        guard let total = totalRAM else { return wanted }
        return min(wanted, UInt64(Double(total) * maxShareWaitedFor))
    }

    static func ordered(_ waiting: [GateRequest], first: Set<String> = []) -> [GateRequest] {
        func rank(_ r: GateRequest) -> Int { first.contains(r.id) ? 0 : 1 }
        return waiting.sorted { (rank($0), $0.dueAt, $0.id) < (rank($1), $1.dueAt, $1.id) }
    }

    /// A job let run less than `warmup` ago: still loading, so its need is held back and a GPU one blocks the next.
    public struct Loading: Sendable, Equatable {
        public var need: UInt64
        public var gpu: Bool
        public init(need: UInt64, gpu: Bool) { self.need = need; self.gpu = gpu }
    }

    /// The one room rule, for the gate's requests and for the run order's paused jobs (T30, owner 2026-11-16: "there is GPU and
    /// RAM, so why does it not start"): nil when a job needing `need` (and the GPU, when `gpu`) may start now, else why
    /// not. Unknown is never read as room.
    public static func room(need: UInt64, gpu: Bool, reading: GateReading, loading: [Loading], heatHolds: Bool = true) -> GateWait? {
        if reading.gamerMode { return .gamerMode }
        if reading.pressure != .normal { return reading.pressure == .unknown ? .unread : .pressure(reading.pressure) }
        if heatHolds, let c = reading.hottestSoC, Heat.isHot(c) { return .heat(celsius: c) }
        guard let physical = reading.availableRAM else { return .unread }
        // The smaller of the two (T228, laptop 2026-12-23): a build started beside a render with 6 GB free, and 4 min later 2.4 GB were free and 0.3 GB
        // left to promise, where its compiler could not go on. The page file, Windows' to grow, had not grown an hour later.
        let available = min(physical, reading.commitFree ?? .max)
        let held = loading.reduce(UInt64(0)) { $0 + $1.need }
        let free = available > held ? available - held : 0
        let startsAt = wanted(need: need, totalRAM: reading.totalRAM, idle: idle(reading, loading: loading))
        if free < startsAt { return .memory(need: need, available: free, startsAt: startsAt, promised: available < physical ? true : nil) }
        if gpu {
            if loading.contains(where: \.gpu) { return .gpuJobStarting }
            guard let busy = reading.gpuBusy else { return .unread }
            let limit = gpuLimit(reading)
            if busy >= limit { return .gpuBusy(percent: busy, limit: limit) }
        }
        return nil
    }

    /// Where each waiting request stands, for the owner and for the agent waiting on it.
    public static func places(waiting: [GateRequest], first: Set<String> = []) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: ordered(waiting, first: first).enumerated().map { ($1.id, $0 + 1) })
    }
}

/// What Steinra publishes on every look (`gate/state.json`), for `steinra status` and for a waiting client. Its time is
/// also the sign that Steinra is running.
public struct GateState: Codable, Sendable, Equatable {
    public struct Waiting: Codable, Sendable, Equatable {
        public var id: String, name: String, place: Int, wait: GateWait?
        /// The job's own ask and the free memory it starts at (`Gate.wanted`), so `steinra status` can tell a full Mac
        /// from a cautious rule (T36). Optional: a state written before them reads as unknown.
        public var need: UInt64?, startsAt: UInt64?
        /// The folder the job was asked from: which project, so which agent, asked it (owner, 2026-12-13). Optional: a
        /// state written before reads as unknown.
        public var folder: String?
        /// Its `steinra run`, for whose it is (T221). Optional for the same reason.
        public var client: Int32?
        /// That command stands still (Ctrl-Z, T231): it keeps its place, and is let run once it goes on. Optional for the same reason; its `wait` is nil.
        public var isStopped: Bool?
        public init(id: String, name: String, place: Int, wait: GateWait?, need: UInt64? = nil, startsAt: UInt64? = nil,
                    folder: String? = nil, client: Int32? = nil, isStopped: Bool? = nil) {
            self.id = id; self.name = name; self.place = place; self.wait = wait; self.need = need; self.startsAt = startsAt
            self.folder = folder; self.client = client; self.isStopped = isStopped
        }
    }
    public struct Job: Codable, Sendable, Equatable {
        public var id: String, name: String, pid: Int32?, gpu: Bool, needRAM: UInt64, grantedAt: Date, paused: Bool
        /// T95: asked without `--gpu` but seen using the GPU (`GPUUse`). Optional: a state written before reads as no.
        public var gpuSeen: Bool?
        /// As `Waiting.folder` and `Waiting.client`.
        public var folder: String?, client: Int32?
        /// Asked for the GPU, or seen on it.
        public var onGPU: Bool { gpu || gpuSeen == true }
        public init(id: String, name: String, pid: Int32?, gpu: Bool, needRAM: UInt64, grantedAt: Date, paused: Bool,
                    gpuSeen: Bool? = nil, folder: String? = nil, client: Int32? = nil) {
            self.id = id; self.name = name; self.pid = pid; self.gpu = gpu; self.needRAM = needRAM
            self.grantedAt = grantedAt; self.paused = paused; self.gpuSeen = gpuSeen; self.folder = folder; self.client = client
        }
    }
    public var time: Date
    public var availableRAM: UInt64?
    public var pressure: PressureLevel
    public var gpuBusy: Double?
    public var waiting: [Waiting]
    public var running: [Job]
    /// Waiting jobs the owner cancelled in My jobs: never granted, and their client, stopped, tells its agent why — so
    /// the agent does not simply ask again. Optional: a state written before this field reads as none.
    public var cancelled: [String]?
    /// How Steinra closed, in the last state it wrote (T90); nil while it runs, and after a crash or End task, which
    /// write nothing. Optional: a state written before this field reads as running.
    public var closedBy: ClosedBy?
    /// T82: who keeps the GPU busy, read only while a GPU job has waited `GPUHolders.askAfter` for it; nil otherwise,
    /// and in a state written before this field.
    public var gpuHolders: [GPUHolder]?
    /// T94: the heat in °C at this look (`GateReading.hottestSoC`), for `steinra status`; nil when unread, and in a state
    /// written before.
    public var hottestSoC: Double?

    /// T208: who uses the processor most, read only while a job waits for heat; nil otherwise, and in a state written before.
    public var heatMakers: [HeatMaker]?
    /// T228: as `GateReading.commitFree`, for `steinra status`; nil on the Mac, and in a state written before.
    public var commitFree: UInt64?
    /// T209: the folder of the project the owner put first, and until when; nil while he put none, and in a state written before.
    public var firstProject: String?
    public var firstUntil: Date?

    /// Who closed Steinra, which tells a waiting client what to do (`Gate.whileStale`).
    public enum ClosedBy: String, Codable, Sendable {
        /// The owner's Quit, which asked first while a job waited (owner, 2026-11-29): the waits end at once.
        case owner
        /// A script that starts it again in a moment (quit.ps1 before an install or a test copy, the Mac's SIGTERM):
        /// the waits hold for `Gate.backSoonGrace` before they open Steinra themselves.
        case backSoon
    }

    public init(time: Date, availableRAM: UInt64?, pressure: PressureLevel, gpuBusy: Double?, waiting: [Waiting], running: [Job],
                cancelled: [String]? = nil, closedBy: ClosedBy? = nil, gpuHolders: [GPUHolder]? = nil,
                hottestSoC: Double? = nil, heatMakers: [HeatMaker]? = nil) {
        self.time = time; self.availableRAM = availableRAM; self.pressure = pressure; self.gpuBusy = gpuBusy
        self.waiting = waiting; self.running = running; self.cancelled = cancelled; self.closedBy = closedBy
        self.gpuHolders = gpuHolders; self.hottestSoC = hottestSoC; self.heatMakers = heatMakers
    }

    /// The reading as the gate judges a waiting job by it (`Gate.judged`): a job of its own on the GPU counts as a render, whatever its
    /// program is. The run order judged by the bare one and started a render the gate would have held (T205).
    public func beside(_ reading: GateReading) -> GateReading {
        var judged = reading
        if running.contains(where: { $0.onGPU && !$0.paused }) { judged.renderRunning = true }
        return judged
    }

    public func wasCancelled(_ id: String) -> Bool { cancelled?.contains(id) ?? false }

    /// Whether the next look must judge by a process list read now: a job waits for room, a timed one's time has come, a request nobody has
    /// judged is there, or a running job was told as paused. An old list let a GPU job in beside a render it did not know (T205).
    /// - listTellsPauses: whether a pause is known by the list alone; the Mac asks its kernel, and a paused job had it read every look, for days.
    public func wantsFreshList(asked: Set<String>, now: Date, listTellsPauses: Bool = true) -> Bool {
        waitsForRoom || listTellsPauses && running.contains(where: \.paused) || !asked.isSubset(of: Set(waiting.map(\.id) + running.map(\.id)))
            || waiting.contains { if case .timed(let at) = $0.wait { at <= now } else { false } }
    }

    /// A job waits for room now — not a timed one before its time (T44): only these need the process list read every
    /// look (2.3 ms a read), which a job set for 03:00 would otherwise cost all evening.
    public var waitsForRoom: Bool {
        waiting.contains { w in
            if case .timed = w.wait { return false }
            // Nor one that stands still (Ctrl-Z): it is asked of the kernel, and had the list read every look for as long as it stood (T233).
            return w.isStopped != true
        }
    }

    /// The waiting jobs the owner's Quit would end (T90), which the preview's ⏻ asks about first: not a timed job before
    /// its time, which outlives the quit (T44), nor one the owner already cancelled in My jobs.
    public func endedByOwnerQuit(cancelled: Set<String>) -> Int {
        waiting.filter { w in
            if case .timed = w.wait { return false }
            return !cancelled.contains(w.id) && !wasCancelled(w.id)
        }.count
    }

    /// Steinra writes the state at least every `Monitor.historyStep` (5 s); older than this, it is not running.
    public static let staleAfter: TimeInterval = 20
    /// A closed Steinra's last state is never fresh, however new: nobody looks any more.
    public func isFresh(now: Date) -> Bool { closedBy == nil && time.isWithin(Self.staleAfter, of: now) }
}

/// Why a gate job ended without starting — written in its done record, so `job_status` and the MCP agent can tell a
/// job the owner cancelled from one that is still starting (Fable review, 2026-11-17: a cancelled `run_job` read
/// "starting" for ever).
public enum GateWaitEnd: String, Codable, Sendable, CaseIterable {
    /// The owner pressed Cancel on its waiting row in My jobs.
    case cancelledByOwner
    /// Its `steinra run` was stopped (Ctrl-C, SIGTERM, the MCP `cancel_job`) while it waited.
    case stoppedWhileWaiting
    /// Steinra stopped answering for `giveUpAfter` while it waited, opening it again having failed.
    case steinraGone
    /// The owner quit Steinra while it waited, after Steinra asked (T90).
    case steinraQuit
    /// Its request left Steinra's folder while it waited: Steinra took this `steinra run` for one that had ended (T205).
    case dropped

    /// The line the client prints and `job_status` shows. English: it is read by agents, not shown in the app.
    public var note: String {
        switch self {
        case .cancelledByOwner:
            "cancelled by the owner in Steinra (My jobs) — the job was not started; do not run it again unless the owner asks"  // not words: read by agents, never shown in the app
        case .stoppedWhileWaiting: "stopped while waiting — the job was not started"  // not words: read by agents
        case .steinraGone: "Steinra stopped answering — the job was not started"  // not words: read by agents
        case .dropped: "Steinra no longer lists this job (it could not see this steinra process - started as administrator?) — the job was not started; run it again"  // not words: read by agents
        case .steinraQuit: "the owner quit Steinra — the job was not started; ask again when Steinra runs"  // not words: read by agents
        }
    }

    /// How a wait that was stopped by a signal ended: the owner's Cancel names the job in the state first.
    public static func afterSignal(id: String, state: GateState?) -> GateWaitEnd {
        state?.wasCancelled(id) == true ? .cancelledByOwner : .stoppedWhileWaiting
    }
}

/// The owner's Cancels on waiting gate jobs, and when they may go out (Fable review, 2026-11-17: this ordering held the
/// "never kill a granted job" promise but lived untested in the app). A grant is written only by a look; so a Cancel is
/// sent only while no look runs — at once between looks, else when the look in progress has finished — and every look
/// started after the click carries its id, so it is never granted.
public struct GateCancels: Sendable, Equatable {
    public struct Job: Sendable, Equatable {
        public var id: String, name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    /// Cancelled ids whose request still exists: no look grants them, and the page hides their rows.
    public private(set) var ids: Set<String> = []
    private var pending: [Job] = []
    private var inLook = false

    public init() {}

    /// The owner's click. Returns the jobs to send now ([] while a look runs, or for a repeated click).
    public mutating func ask(_ job: Job) -> [Job] {
        guard !ids.contains(job.id) else { return [] }
        ids.insert(job.id)
        pending.append(job)
        return inLook ? [] : take()
    }

    /// A look starts; it carries `ids`.
    public mutating func lookStarted() { inLook = true }

    /// The look's result is in: a cancelled request that is gone (its client left the line) is forgotten.
    public mutating func lookApplied(asked: Set<String>) { ids.formIntersection(asked) }

    /// The look is over: the Cancels clicked during it go out now.
    public mutating func lookFinished() -> [Job] {
        inLook = false
        return take()
    }

    /// A Cancel that did not happen (the job had started, or its client could not be stopped): its row comes back.
    public mutating func undo(_ id: String) { ids.remove(id) }

    private mutating func take() -> [Job] {
        defer { pending = [] }
        return pending
    }
}
