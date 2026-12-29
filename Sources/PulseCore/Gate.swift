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
    /// T269: the gate's job this one was asked in (`Gate.insideVariable`): a suite whose steps ask for themselves. Optional, so a request written
    /// before reads as asked in none.
    public var inside: String?
    /// T357: what it takes of the graphics card's own memory by the earlier runs. The gate's look puts it in, afresh each time; no client writes it.
    public var needCard: UInt64?

    public init(id: String, name: String, folder: String, command: [String], needRAM: UInt64?, gpu: Bool,
                client: JobKey, askedAt: Date, child: JobKey? = nil, via: String, startAfter: Date? = nil, inside: String? = nil) {
        self.id = id; self.name = name; self.folder = folder; self.command = command; self.needRAM = needRAM
        self.gpu = gpu; self.client = client; self.askedAt = askedAt; self.child = child; self.via = via
        self.startAfter = startAfter; self.inside = inside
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
    /// When the owner stopped the job himself in Steinra, for its client to tell its agent (`GateFiles.markStopped`, T258). Optional: a grant written before
    /// this field reads as none.
    public var stoppedByOwner: Date?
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
    /// T286: full as it is, memory takes a small job (`Gate.startsInFull`): Windows makes room by squeezing what programs hold and do not use, and nothing has strained it
    /// lately (`WinWarnings.takesSmall`). Never on the Mac, where it was not measured.
    public var takesSmall: Bool
    /// T316: the system moves memory to the SSD now, what does not fit in it (`SwapWatch`): nothing new starts, however calm the pressure reads.
    public var isSpilling = false
    /// T357: the graphics card's own memory; nil on the Mac, whose GPU works in the one memory, and on a PC without such a card or where Windows does not say.
    public var card: CardMemory?

    public init(availableRAM: UInt64?, pressure: PressureLevel, gpuBusy: Double?, totalRAM: UInt64? = nil,
                renderRunning: Bool = false, cpuBusy: Double? = nil, celsius: Double? = nil, hottestSoC: Double? = nil,
                gamerMode: Bool = false, commitFree: UInt64? = nil, takesSmall: Bool = false) {
        self.commitFree = commitFree; self.takesSmall = takesSmall
        self.availableRAM = availableRAM; self.pressure = pressure; self.gpuBusy = gpuBusy; self.totalRAM = totalRAM
        self.renderRunning = renderRunning; self.cpuBusy = cpuBusy; self.celsius = celsius
        self.hottestSoC = hottestSoC; self.gamerMode = gamerMode
    }
}

extension GateReading {
    /// Windows' reading: its one temperature, the hottest sensor (T107), is both the idle start's `celsius` and `Heat`'s
    /// `hottestSoC` (T116), so the two rules never judge different sensors.
    public static func windows(availableRAM: UInt64?, pressure: PressureLevel, gpuBusy: Double?, totalRAM: UInt64?,
                               renderRunning: Bool, cpuBusy: Double?, celsius: Double?, gamerMode: Bool, commitFree: UInt64?, takesSmall: Bool) -> GateReading {
        GateReading(availableRAM: availableRAM, pressure: pressure, gpuBusy: gpuBusy, totalRAM: totalRAM,
                    renderRunning: renderRunning, cpuBusy: cpuBusy, celsius: celsius, hottestSoC: celsius,
                    gamerMode: gamerMode, commitFree: commitFree, takesSmall: takesSmall)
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
    /// T269: the processor is full (`Gate.cpuFull`) and a job of the gate's, `behind`, works on it: this one takes its turn. Never written into the state's
    /// `wait`, which an older `steinra` reads too (`GateState.Waiting`).
    case cpuBusy(percent: Double, behind: String)
    /// T290: he put it behind `job` in his run order: it waits for that one's end. Never written into the state's `wait` either.
    case behind(job: String)
    /// T357: another job of the gate's is on the graphics card, whose own memory has not room for both. `free`: what those there leave of it. Never written into the state's `wait`.
    case card(need: UInt64, free: UInt64)

    var isMemory: Bool { if case .memory = self { true } else { false } }
    public var isCard: Bool { if case .card = self { true } else { false } }
}

extension PressureLevel: Codable {}

public enum Gate {
    /// A job that does not say how much memory it takes is counted as this much (a mid-size local model or render).
    public static let defaultNeed: UInt64 = 4 << 30
    /// The largest ask there is (`ramProblem`).
    public static let mostNeed: UInt64 = 4096 << 30
    /// Memory left free after a new job's need, for the system and the apps the owner works in: 4 GB on the Mac (T30), 1 GB on Windows (owner, 2026-12-28, T340; 2 before, T81). Two and three days of
    /// the 15.7 GB laptop's line replayed, 617 and 932 jobs: 25 h of waiting instead of 54, 41 instead of 79; 91 minutes under 1 GB free instead of 111, 121 instead of 149; and what does not fit into
    /// memory the same, for that is what jobs hold beyond their ask. It costs room for what he opens himself while jobs run, which no replay sees.
    #if os(Windows)
    public static let margin: UInt64 = margin(windows: true)
    #else
    public static let margin: UInt64 = margin(windows: false)
    #endif
    public static func margin(windows: Bool) -> UInt64 { (windows ? 1 : 4) << 30 }
    /// What Windows can still promise (`GateReading.commitFree`) keeps this much beside a new job, whatever stays free: short of memory a program is slow, short of a promise it fails (T228, T337).
    public static let promiseMargin: UInt64 = 2 << 30

    /// On the Mac half of it for the first in line once it has waited `patience` (T336; owner, 2026-12-27: the big ones wait too long): a job of 10 GB stood for an hour before 10 free
    /// ones, the processor at 21 %. Three days of jobs replayed over 14 to 22 GB of free memory (`build/probes/t336/replay.py`): those of 7 GB and more wait 21 % less, the longest 149
    /// minutes instead of 206, the others 16 % less. With 1 GB it was a third less, and nothing left for what a job takes beyond its earlier runs.
    /// On Windows no less than the 1 GB of every job: with half a GB for the first, more minutes had under 1 GB free (202 instead of 190, T337).
    public static let lateMargin: UInt64 = min(margin, 2 << 30)
    public static let patience: TimeInterval = 300

    /// The first of those that may start by their time; it alone gets the smaller reserve.
    public static func firstInLine(_ waiting: [GateRequest], owners: First = First(), now: Date) -> String? { ordered(waiting.filter { !$0.isEarly(at: now) }, owners).first?.id }
    static func reserve(for r: GateRequest, isFirst: Bool, now: Date) -> UInt64 { isFirst && !r.dueAt.isWithin(patience, of: now) && r.dueAt <= now ? lateMargin : margin }
    /// A job granted less than this long ago is still loading: its declared need is held back from what is free, and a
    /// GPU job counts as busy even before the GPU meter shows it.
    public static let warmup: TimeInterval = 60
    /// And this long what it has not taken yet of what it is known to come to (`Running.stillGrows`).
    public static let growsFor: TimeInterval = 600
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

    /// T269 (owner, 2026-12-24: the agents take no turns, all of them use it at once): at this much of the processor, over the same samples as the GPU's,
    /// a job waits for one of the gate's that works on it. The jobs of 2026-12-23 replayed, 292 of an agent's in the background: each ends as soon on the
    /// average (8.0 min instead of 8.1), three at once at most instead of seven, nine of ten wait under 6.1 min. It replaced T198's "no job is held for the
    /// processor": that measured the held job alone, on days with a full processor in 12 % of the minutes; it was 65 % on 2026-12-24.
    public static let cpuFull: Double = 85
    /// A job uses the processor from one whole core on. Under it, its end would make no room: a suite that waits for a lock, a server nobody asks.
    public static let wholeCore: Double = 100
    /// A job known to take no longer waits for another short one alone: a build of a minute behind a suite of forty would cost its agent most.
    public static let shortRun: TimeInterval = 120
    /// The longest a job is held for the processor: one that never ends must not keep the others for good.
    public static let cpuHold: TimeInterval = 1800
    /// What `steinra run` tells its job, so that a `steinra run` in it says whose it is: held for the job it belongs to, the two would wait for each other.
    public static let insideVariable = "STEINRA_JOB"

    /// The most a small job takes, by its ask and by what its earlier runs held (T286).
    public static let smallNeed: UInt64 = 2 << 30

    /// Who works on the processor, as one look knows it (T269). None given: nobody is held for it. And who is small (T286): none given, nobody starts in a full memory.
    public struct Turns: Sendable, Equatable {
        /// The running jobs that use it (`wholeCore`), or of which that is not known yet.
        public var working: Set<String>
        /// The jobs, waiting and running, that take no longer than `shortRun` by their earlier runs.
        public var short: Set<String>
        /// The jobs, waiting and running, that take `smallNeed` at the most.
        public var small: Set<String>
        public init(working: Set<String> = [], short: Set<String> = [], small: Set<String> = []) { self.working = working; self.short = short; self.small = small }
    }

    /// What each job's programs used of the processor over the last minute, at the most (T269): between two of its steps a suite uses nothing for a moment, and
    /// every such moment let one more job in.
    public struct RecentUse: Sendable, Equatable {
        public static let lasts: TimeInterval = 60
        private struct Look: Sendable, Equatable { var at: Date, percent: Double }
        private var looks: [Int32: [Look]] = [:]
        private var last: Date?
        public init() {}

        /// - at: when the process list was read. The same list again is no second look.
        public mutating func take(_ use: [Int32: Double], at: Date) {
            guard at != last else { return }
            last = at
            for (pid, percent) in use { looks[pid, default: []].append(Look(at: at, percent: percent)) }
            looks = looks.mapValues { $0.filter { $0.at.isWithin(Self.lasts, of: at) } }.filter { !$0.value.isEmpty }
        }
        /// nil for one nobody has read in that time.
        public func most(_ pid: Int32) -> Double? { looks[pid]?.map(\.percent).max() }
    }

    /// Whether the processor is full: what a job that waits in the owner's run order waits for (`RunOrder`), and one at the gate only while a job there works on it.
    /// Unread, it holds nobody: the memory and the heat are read beside it.
    public static func processorFull(_ reading: GateReading) -> Double? { reading.cpuBusy.flatMap { $0 >= cpuFull ? $0 : nil } }

    /// The running jobs a waiting one stands beside: all but its own suite, the job whose step it is (`GateRequest.inside`), and what that was asked in. Held for one of those,
    /// the two would wait for each other: for the processor (T269), and for the memory kept for a suite that has just started, of which its first step is a part (T280).
    static func beside(_ r: GateRequest, _ running: [Running]) -> [Running] {
        var around: Set<String> = [], up = r.inside
        while let id = up, around.insert(id).inserted { up = running.first { $0.request.id == id }?.request.inside }
        return around.isEmpty ? running : running.filter { !around.contains($0.request.id) }
    }

    /// Whom his order has wait for whom (T290), with the steps such a job has asked for inside it: its suite stands still, and a step let run would work on without it.
    public static func withSteps(_ behind: [String: String], of requests: [GateRequest]) -> [String: String] {
        guard !behind.isEmpty else { return behind }
        var out = behind
        for r in requests where out[r.id] == nil {
            var around: Set<String> = [], up = r.inside
            while let id = up, around.insert(id).inserted {
                if let job = behind[id] { out[r.id] = job; break }
                up = requests.first { $0.id == id }?.inside
            }
        }
        return out
    }

    /// Whether it asks no more than the running job it was asked in: a part of that one's turn, not a new job. Held for the first in line, its suite stood still with the very memory
    /// the first waited for (T280).
    static func isPart(_ r: GateRequest, of running: [Running]) -> Bool {
        running.contains { $0.request.id == r.inside && r.need <= $0.request.need && (!r.gpu || $0.onGPU) }
    }

    /// The running job a waiting one takes its turn after; nil when it is held for none. Not a `--gpu` one: the GPU has its own line, and would stand idle.
    static func ahead(of r: GateRequest, running: [Running], reading: GateReading, now: Date, turns: Turns, owners: First) -> Running? {
        guard !r.gpu, !owners.placed.contains(r.id), processorFull(reading) != nil, r.dueAt.isWithin(cpuHold, of: now) else { return nil }
        return beside(r, running).first { j in
            !j.paused && turns.working.contains(j.request.id)
                && turns.short.contains(j.request.id) == turns.short.contains(r.id)
                // The project he put first waits for its own alone: the others run slowed for it.
                && (!owners.ids.contains(r.id) || owners.ids.contains(j.request.id))
        }
    }

    /// T286 (owner, 2026-12-24: yes, asked with the numbers and what speaks against it): a small job starts beside a big one of the gate's though memory is full, without `margin`.
    /// Two of 1.2 and 1.5 GB had waited 20 minutes beside a test of 6.2, the processor at 13 to 16 %; beside a program of 12.7 GB a compile with its tests took 2 % longer.
    /// - One at a time, a paused one counted; and none while another job still loads, whose memory the reading does not show yet.
    /// - Only beside a big job that works. Should memory strain after all, the conductor eases off the newest job first, this one, and never the only one; and where the owner's own
    ///   programs fill the memory, `margin` is theirs.
    /// - Never for the GPU, whose share of the memory was not measured. What Windows can still promise is asked with `promiseMargin` as ever: squeezing makes no more of it.
    static func startsInFull(_ r: GateRequest, running: [Running], reading: GateReading, now: Date, turns: Turns) -> Bool {
        guard reading.takesSmall, !r.gpu, turns.small.contains(r.id), let promise = reading.commitFree, promise >= r.need + promiseMargin else { return false }
        return running.contains { !$0.paused && !turns.small.contains($0.request.id) }
            && !beside(r, running).contains { turns.small.contains($0.request.id) || $0.grantedAt.isWithin(warmup, of: now) }
    }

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
            // An agent writes the year as Gregorian: a Mac set to the Buddhist calendar read 2026 as a year of the 15th century, "already past" (T276).
            f.calendar = MinuteLog.dayCalendar(calendar)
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
        /// It runs and one of its looks takes long: opening it again would change nothing, and the job is not refused for it (T343).
        case slow
        /// Open Steinra: My jobs must always run while a job waits (owner, 2026-11-29, T90).
        case reopen
        /// The owner quit Steinra after being asked: the wait ends now, the job not started.
        case end
        /// Opening failed `maxReopens` times: count the stale time; past `giveUpAfter` the job ends without starting.
        case countDown
    }

    /// So long one that runs and gives no sign is waited for; after that it is opened again, as one that is gone.
    public static let slowFor: TimeInterval = 900

    /// A Steinra that dies on every start is opened at most this often in one wait, then the wait counts down.
    public static let maxReopens = 3
    /// After a script's quit (`ClosedBy.backSoon`) a waiting client leaves Steinra to the script this long: quit.ps1 then
    /// install.ps1 takes ~40 s on the laptop; a client opening the old copy first would hold the file the install writes.
    public static let backSoonGrace: TimeInterval = 120

    /// `state` is the last state Steinra wrote (nil: none). A timed job before its time waits whatever happened; an
    /// owner's Quit before a timed job's time does not end it, since at its time it opens Steinra again (T44).
    /// - isAlive: whether the Steinra that wrote it still runs. On 2026-12-28 one look hung from 03:09:40 to 03:13:43, and a job was refused as if there were no Steinra (T343).
    public static func whileStale(startAfter: Date?, state: GateState?, now: Date, reopens: Int, isAlive: (JobKey) -> Bool = { _ in false }) -> WhileStale {
        if let startAfter, now < startAfter { return .keepWaiting }
        if let state, state.closedBy == nil, let app = state.app, state.time.isWithin(slowFor, of: now), isAlive(app) { return .slow }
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
    /// for stalls nobody for long; and only while a job runs whose end could make that room (`NearLine.alone`).
    public static let nearLineHold: TimeInterval = 600

    /// Since when the first in line has been near its start (T133). The caller keeps it between looks, as it keeps
    /// `gpuSeen`, and hands it back to `nearLine` and `reasons`.
    public struct NearLine: Sendable, Equatable {
        public var first: String
        public var since: Date
        /// Since when no running job holds what the first still lacks (`gives`); nil while one does.
        public var alone: Date?
        public init(first: String, since: Date, alone: Date? = nil) { self.first = first; self.since = since; self.alone = alone }
        /// When it holds nobody any more.
        public var ends: Date { min(since.addingTimeInterval(nearLineHold), alone?.addingTimeInterval(roomComesBack) ?? .distantFuture) }
        func holds(at now: Date) -> Bool { since.isWithin(nearLineHold, of: now) && (alone?.isWithin(roomComesBack, of: now) ?? true) }
    }
    /// What a job held is free again within this time of its end; past it nobody at the gate brings the first any nearer. The hold went on for its ten minutes with nothing at work:
    /// the line stood from 23:00 to 23:10 on 2026-12-26 and from 00:14 on the next day, five jobs waiting and none running (T332).
    public static let roomComesBack: TimeInterval = 60

    /// Whether the jobs that run hold what the first lacks, so that an end of theirs lets it start. A paused one ends nothing.
    static func gives(_ running: [Running], gap: UInt64) -> Bool { running.filter { !$0.paused }.reduce(UInt64(0)) { $0 + min($1.held ?? $1.request.need, mostNeed) } >= max(gap, 1) }

    /// The first's approach after this look. It begins when a later job that fits would be held, lasts while the same
    /// first waits for memory, and ends when it starts, stops waiting for memory, or every job that fits is far from
    /// it; with no later job that fits, nothing is decided and an approach under way goes on.
    public static func nearLine(previous: NearLine?, waiting: [GateRequest], running: [Running], reading: GateReading,
                                now: Date, owners: First = First(), turns: Turns = Turns()) -> NearLine? {
        let line = ordered(waiting.filter { !$0.isEarly(at: now) }, owners)
        let why = reasons(waiting: line, running: running, reading: reading, now: now, owners: owners, turns: turns)
        // What goes first by his word has its own hold (`reasons`): both together held a job for twenty minutes.
        guard let first = line.first, !owners.goesFirst(first.id), let gap = gap(of: first, why) else { return nil }
        let same = previous?.first == first.id ? previous : nil
        let fitting = line.dropFirst().filter { why[$0.id] == nil && !isPart($0, of: running) }
        let gives = gives(running, gap: gap)
        // One that begins to hold what is lacking while nobody else fits: its end is waited for by a minute of its own.
        if fitting.isEmpty { return same.map { NearLine(first: $0.first, since: $0.since, alone: gives ? nil : $0.alone) } }
        guard fitting.contains(where: { gap <= $0.need }) else { return nil }
        var near = same ?? NearLine(first: first.id, since: now)
        near.alone = gives ? nil : near.alone ?? now
        return near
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
        /// The most it has held so far, and what it comes to by its earlier runs, else by its agent's word; nil where nobody counts or knows.
        public var held: UInt64?, expected: UInt64?
        /// T357: what it holds of the graphics card's own memory; nil where there is no such card.
        public var card: CardMemory.Use?
        public init(request: GateRequest, grantedAt: Date, paused: Bool = false, gpuSeen: Bool = false, held: UInt64? = nil, expected: UInt64? = nil, card: CardMemory.Use? = nil) {
            self.request = request; self.grantedAt = grantedAt; self.paused = paused; self.gpuSeen = gpuSeen; self.held = held; self.expected = expected; self.card = card
        }
        /// What it is still to take of the memory the reading calls free, once its first minute is over (T316). A suite that held 2 of its 7 GB after a minute had the other five
        /// handed to the next job, and as both grew macOS moved the rest to the SSD. For `growsFor` at the longest: one that takes less this time must not keep it for good.
        public func stillGrows(at now: Date) -> UInt64 {
            guard !paused, let held, let expected, expected > held, grantedAt.isWithin(Gate.growsFor, of: now) else { return 0 }
            return expected - held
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
    /// - turns: who works on the processor (T269).
    public static func next(waiting: [GateRequest], running: [Running], reading: GateReading, now: Date,
                            nearLine: NearLine? = nil, owners: First = First(), turns: Turns = Turns()) -> Decision {
        let line = ordered(waiting, owners)
        guard let first = line.first else { return .idle }
        let why = reasons(waiting: line, running: running, reading: reading, now: now, nearLine: nearLine, owners: owners, turns: turns)
        if let starts = line.first(where: { why[$0.id] == nil }) { return .grant(starts.id) }
        return .wait(first.id, why[first.id] ?? .unread)
    }

    /// Why each waiting request does not start now; a request missing from the result may start. Each waits only for
    /// its own room (owner, 2026-12-14), never for a job asked before it - unless the first is near its start for
    /// under `nearLineHold` of its approach (`nearLine`, T133), or a job of the owner's first project waits, which holds every other for as
    /// long at most (T209). On a full processor its room is its turn (`ahead`, T269), and beside a job that is on the graphics card what that one leaves there (`cardWait`, T357).
    public static func reasons(waiting: [GateRequest], running: [Running], reading: GateReading, now: Date,
                               nearLine: NearLine? = nil, owners: First = First(), turns: Turns = Turns()) -> [String: GateWait] {
        var why: [String: GateWait] = [:]
        // A timed job before its time is not in the line yet: it neither starts nor holds the line as its first.
        for r in waiting where r.isEarly(at: now) { why[r.id] = .timed(at: r.dueAt) }
        let line = ordered(waiting.filter { !$0.isEarly(at: now) }, owners)
        guard let first = line.first else { return why }
        for r in line {
            if let job = owners.behind[r.id] { why[r.id] = .behind(job: job); continue }
            let (reading, loading) = judged(reading, running: beside(r, running), now: now)
            let heatHolds = !(owners.ignoresHeat && owners.ids.contains(r.id))
            let own = room(need: r.need, gpu: r.gpu, reading: reading, loading: loading, heatHolds: heatHolds, reserve: reserve(for: r, isFirst: r.id == first.id, now: now))
            if let own, !(own.isMemory && startsInFull(r, running: running, reading: reading, now: now, turns: turns)) { why[r.id] = own }
            else if let card = cardWait(r, running: running, reading: reading) { why[r.id] = card }
            else if let ahead = ahead(of: r, running: running, reading: reading, now: now, turns: turns, owners: owners), let full = processorFull(reading) {
                why[r.id] = .cpuBusy(percent: full, behind: ahead.request.name)
            }
        }
        // Said as T133's hold is: an older `steinra` that reads the state knows no other word for it, and would take Steinra for gone.
        // Ten minutes of the held job's own waiting: counted by the first project's, each new job of it began them again, and with two agents
        // on it another project's small job did not start in four hours.
        if let waits = line.first(where: { owners.goesFirst($0.id) && owners.behind[$0.id] == nil && why[$0.id] != nil }) {
            let gap = gap(of: waits, why) ?? 0
            for r in line where !owners.goesFirst(r.id) && why[r.id] == nil && !isPart(r, of: running) && max(r.dueAt, owners.since).isWithin(nearLineHold, of: now) {
                why[r.id] = .nearLine(first: waits.name, gap: gap)
            }
        }
        if let nearLine, nearLine.first == first.id, nearLine.holds(at: now),
           let gap = gap(of: first, why) {
            for r in line.dropFirst() where why[r.id] == nil && gap <= r.need && !isPart(r, of: running) { why[r.id] = .nearLine(first: first.name, gap: gap) }
        }
        return why
    }

    /// Whether a waiting job is short of memory, however hot it is (its reason says heat first). The others hold what it waits for, and slowed for it they hold that many times as
    /// long: one piece of work took 19.9 s slowed and 0.7 s as it was, on a full processor (T289).
    public static func waitsForMemory(_ r: GateRequest, running: [Running], reading: GateReading, now: Date, isFirst: Bool = false) -> Bool {
        let (reading, loading) = judged(reading, running: beside(r, running), now: now)
        return switch room(need: r.need, gpu: r.gpu, reading: reading, loading: loading, heatHolds: false, reserve: reserve(for: r, isFirst: isFirst, now: now)) {
        case .memory, .pressure: true
        default: false
        }
    }

    /// What of the free memory is spoken for by the jobs that run: a whole ask in its first minute, then what is still to be taken.
    public static func loading(_ running: [Running], now: Date) -> [Loading] {
        running.compactMap { r in
            if r.grantedAt.isWithin(warmup, of: now) { return Loading(need: r.request.need, gpu: r.onGPU) }
            let more = r.stillGrows(at: now)
            return more > 0 ? Loading(need: more, gpu: false) : nil
        }
    }

    /// What a job is known to come to: by its earlier runs, else by its agent's word. More than `mostNeed` is no number: a ledger nobody has read yet (`GateBook.took`), or a file that
    /// says nonsense, whose sum with another's would end Steinra.
    public static func expected(past: UInt64?, asked: UInt64?) -> UInt64? {
        past.flatMap { $0 > mostNeed ? nil : $0 } ?? asked.map { min($0, mostNeed) }
    }

    /// The reading and the loading jobs one look judges every waiting job with: a job granted under `warmup` ago is
    /// still loading, and the gate's own unpaused GPU job counts as a render (a local model is a command in the process
    /// list, not a render).
    static func judged(_ reading: GateReading, running: [Running], now: Date) -> (GateReading, [Loading]) {
        let loading = loading(running, now: now)
        var reading = reading
        // So does one asked without `--gpu` that was seen on the GPU (T95).
        if running.contains(where: { $0.onGPU && !$0.paused }) { reading.renderRunning = true }
        return (reading, loading)
    }

    /// The free memory a waiting job starts at now, as `reasons` judges it: what its row tells `steinra status` (T36),
    /// the same line its memory reason carries (T113: the row read the idle line while a granted job still loaded).
    public static func startsAt(_ r: GateRequest, reading: GateReading, running: [Running], now: Date, isFirst: Bool = false) -> UInt64 {
        startsAt(need: r.need, reading: reading, running: beside(r, running), now: now, reserve: reserve(for: r, isFirst: isFirst, now: now))
    }

    /// The same for a job that is a step of none. Not public: the Mac's keeper asked it of a step too, and logged a line its suite stood in the way of (T284).
    static func startsAt(need: UInt64, reading: GateReading, running: [Running], now: Date, reserve: UInt64 = margin) -> UInt64 {
        let (reading, loading) = judged(reading, running: running, now: now)
        return line(need: need, reading: reading, loading: loading, reserve: reserve)?.startsAt
            ?? wanted(need: need, totalRAM: reading.totalRAM, idle: idle(reading, loading: loading), reserve: reserve)
    }

    /// What a start is held against: the memory that is free, or what Windows can still promise where that falls short (T228, laptop 2026-12-23): a build started beside a render with 6 GB free, and
    /// 4 min later 2.4 GB were free and 0.3 GB left to promise, where its compiler could not go on. The page file, Windows' to grow, had not grown an hour later. Of the promise `promiseMargin`
    /// stays, for the first in line too. nil while the free memory is unread.
    static func line(need: UInt64, reading: GateReading, loading: [Loading], reserve: UInt64) -> (free: UInt64, startsAt: UInt64, isPromise: Bool)? {
        guard let physical = reading.availableRAM else { return nil }
        let held = loading.reduce(UInt64(0)) { $0 + $1.need }, isIdle = idle(reading, loading: loading)
        func of(_ amount: UInt64, leaving reserve: UInt64, isPromise: Bool) -> (free: UInt64, startsAt: UInt64, isPromise: Bool) {
            (amount > held ? amount - held : 0, wanted(need: need, totalRAM: reading.totalRAM, idle: isIdle, reserve: reserve), isPromise)
        }
        let memory = of(physical, leaving: reserve, isPromise: false)
        guard let commit = reading.commitFree else { return memory }
        let promise = of(commit, leaving: promiseMargin, isPromise: true)
        return commit < physical || promise.free < promise.startsAt && memory.free >= memory.startsAt ? promise : memory
    }

    /// What there is, as it is told beside what a job waits for: a tenth of a GB less where both would read the same. "6.0 GB free, short of its start" at 6.0 reads as a fault of
    /// Steinra's, and an agent asks a second time (T353).
    public static func toldFree(_ available: UInt64, under line: UInt64?) -> UInt64 {
        let tenth = Double(1 << 30) / 10
        func tenths(_ bytes: UInt64) -> Double { (Double(bytes) / tenth).rounded() }
        guard let line, available < line, tenths(available) >= tenths(line) else { return available }
        return UInt64(max(0, tenths(line) - 1) * tenth)
    }

    /// The free memory a job waits for: its need plus its reserve, `margin` or less (T336; only its need on an idle, cool machine, T105), but never
    /// more than `maxShareWaitedFor` of the Mac.
    public static func wanted(need: UInt64, totalRAM: UInt64?, idle: Bool = false, reserve: UInt64 = margin) -> UInt64 {
        let wanted = idle ? need : need + reserve
        guard let total = totalRAM else { return wanted }
        return min(wanted, UInt64(Double(total) * maxShareWaitedFor))
    }

    /// The jobs with a place in his run order in that order, then the first project's, then the others; within each as they were asked.
    static func ordered(_ waiting: [GateRequest], _ owners: First = First()) -> [GateRequest] {
        func rank(_ r: GateRequest) -> Int { owners.placed.firstIndex(of: r.id) ?? owners.placed.count + (owners.ids.contains(r.id) ? 0 : 1) }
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
    public static func room(need: UInt64, gpu: Bool, reading: GateReading, loading: [Loading], heatHolds: Bool = true, reserve: UInt64 = margin) -> GateWait? {
        if reading.gamerMode { return .gamerMode }
        // Said as yellow memory: an older `steinra` that reads the state knows no other word for it; `GateState.spilling` tells the newer one.
        if reading.isSpilling { return .pressure(max(reading.pressure, .warning)) }
        if reading.pressure != .normal { return reading.pressure == .unknown ? .unread : .pressure(reading.pressure) }
        if heatHolds, let c = reading.hottestSoC, Heat.isHot(c) { return .heat(celsius: c) }
        guard let line = line(need: need, reading: reading, loading: loading, reserve: reserve) else { return .unread }
        if line.free < line.startsAt { return .memory(need: need, available: line.free, startsAt: line.startsAt, promised: line.isPromise ? true : nil) }
        if gpu {
            if loading.contains(where: \.gpu) { return .gpuJobStarting }
            guard let busy = reading.gpuBusy else { return .unread }
            let limit = gpuLimit(reading)
            if busy >= limit { return .gpuBusy(percent: busy, limit: limit) }
        }
        return nil
    }

    /// Where each waiting request stands, for the owner and for the agent waiting on it.
    public static func places(waiting: [GateRequest], owners: First = First()) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: ordered(waiting, owners).enumerated().map { ($1.id, $0 + 1) })
    }
}

/// What Steinra publishes on every look (`gate/state.json`), for `steinra status` and for a waiting client. Its time is
/// also the sign that Steinra is running.
public struct GateState: Codable, Sendable, Equatable {
    public struct Waiting: Codable, Sendable, Equatable {
        public var id: String, name: String, place: Int
        /// Why it waits. A wait for the processor (T269), one for the job it stands behind in his order (T290) and one for the graphics card's memory (T357) stand in the file as a word an
        /// older `steinra` knows, with what tells them apart beside it: that one reads no state with a word it does not know, and would take Steinra for gone while its job waits.
        public var wait: GateWait? {
            get {
                if let card { return .card(need: card.total, free: card.free) }
                guard case .nearLine(let job, _)? = told else { return told }
                if isBehind == true { return .behind(job: job) }
                return cpuBusy.map { GateWait.cpuBusy(percent: $0, behind: job) } ?? told
            }
            set {
                (told, cpuBusy, isBehind, card) = (newValue, nil, nil, nil)
                if case .card(let need, let free)? = newValue { (told, card) = (.gpuBusy(percent: 100), CardMemory(total: need, free: free)) }
                if case .cpuBusy(let percent, let job)? = newValue { (told, cpuBusy) = (.nearLine(first: job, gap: 0), percent) }
                if case .behind(let job)? = newValue { (told, isBehind) = (.nearLine(first: job, gap: 0), true) }
            }
        }
        private var told: GateWait?
        private var cpuBusy: Double?
        private var isBehind: Bool?
        /// What it takes of the card's memory, as the total, and what is free of it.
        private var card: CardMemory?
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
        /// When it is likely to start, and after which job's end (`GateForecast`, T315); both nil while nobody can say, and in a state written before.
        public var expectedAt: Date?, expectedAfter: String?
        /// What its agent asked, where its earlier runs held more and `need` is that (T350); nil where the ask stands, and in a state written before.
        public var asked: UInt64?
        public init(id: String, name: String, place: Int, wait: GateWait?, need: UInt64? = nil, startsAt: UInt64? = nil,
                    folder: String? = nil, client: Int32? = nil, isStopped: Bool? = nil) {
            self.id = id; self.name = name; self.place = place; self.need = need; self.startsAt = startsAt
            self.folder = folder; self.client = client; self.isStopped = isStopped
            self.wait = wait
        }
        enum CodingKeys: String, CodingKey { case id, name, place, told = "wait", cpuBusy, isBehind, card, need, startsAt, folder, client, isStopped, expectedAt, expectedAfter, asked }  // not words: the file's own keys
    }
    public struct Job: Codable, Sendable, Equatable {
        public var id: String, name: String, pid: Int32?, gpu: Bool, needRAM: UInt64, grantedAt: Date, paused: Bool
        /// T95: asked without `--gpu` but seen using the GPU (`GPUUse`). Optional: a state written before reads as no.
        public var gpuSeen: Bool?
        /// As `Waiting.folder` and `Waiting.client`.
        public var folder: String?, client: Int32?
        /// The most memory its whole tree has held at one of Steinra's looks (`MostMemory`, T271; on Windows `WorkProbe.inMemory`, T318), for its client to say as it ends; Windows' client
        /// counts it itself. nil where nobody could count, and in a state written before.
        public var mostMemory: UInt64?
        /// What of the free memory is kept for it after its first minute (`Gate.Running.stillGrows`); nil when nothing is, and in a state written before.
        public var stillGrows: UInt64?
        /// T357: what it holds of the graphics card's own memory, now and at the most so far; nil where there is no such card, and in a state written before.
        public var card: UInt64?, mostCard: UInt64?
        /// Asked for the GPU, or seen on it.
        public var onGPU: Bool { gpu || gpuSeen == true }
        public init(id: String, name: String, pid: Int32?, gpu: Bool, needRAM: UInt64, grantedAt: Date, paused: Bool,
                    gpuSeen: Bool? = nil, folder: String? = nil, client: Int32? = nil, mostMemory: UInt64? = nil, stillGrows: UInt64? = nil) {
            self.id = id; self.name = name; self.pid = pid; self.gpu = gpu; self.needRAM = needRAM
            self.grantedAt = grantedAt; self.paused = paused; self.gpuSeen = gpuSeen; self.folder = folder; self.client = client; self.mostMemory = mostMemory
            self.stillGrows = stillGrows
        }
    }
    /// A job that holds memory and never asked at the gate (T334): two Android emulators held 4 GB beside a job that had waited twenty minutes for 5, and it was told that no job
    /// here gives it the room.
    public struct Outside: Codable, Sendable, Equatable {
        /// Less is not worth a word: no job waits for it alone.
        public static let least: UInt64 = 1 << 30
        public var name: String, bytes: UInt64
        /// Whose it is, as My jobs says it; nil when nobody can say.
        public var of: String?
        public init(name: String, bytes: UInt64, of: String? = nil) { self.name = name; self.bytes = bytes; self.of = of }

        /// The biggest first. A job of the gate's, whatever stands around it and what it started are the gate's own, and one of render-run's is told once, by its own name.
        /// - renders: render-run's jobs. - atGate: the processes of the gate's jobs that run. - below: each process and all those under it.
        public static func list(work: [WorkItem], renders: [(pid: Int32, name: String, of: String?, bytes: UInt64)], atGate: Set<Int32>, below: (Int32) -> Set<Int32>) -> [Outside] {
            let inGate = atGate.reduce(into: atGate) { $0.formUnion(below($1)) }, inRender = renders.reduce(into: Set<Int32>()) { $0.formUnion(below($1.pid)) }
            let jobs = work.filter { w in
                w.kind.joinsOrder && !w.viaGate && !inGate.contains(w.pid) && !inRender.contains(w.pid) && atGate.isDisjoint(with: below(w.pid)) && atGate.isDisjoint(with: w.treePIDs)
            }.map { Outside(name: $0.called, bytes: $0.bytes, of: $0.detail.isEmpty ? nil : $0.detail) }
            let scripts = renders.filter { !inGate.contains($0.pid) && atGate.isDisjoint(with: below($0.pid)) }.map { Outside(name: $0.name, bytes: $0.bytes, of: $0.of) }
            return (jobs + scripts).filter { $0.bytes >= least }.sorted { ($1.bytes, $0.name) < ($0.bytes, $1.name) }
        }

        /// Read for the state only while a job waits for memory.
        public static func wanted(_ why: [String: GateWait]) -> Bool { why.values.contains { if case .memory = $0 { true } else { false } } }
    }
    /// A job Steinra makes stand still or run slowed now (T314): an agent whose suite waits for one took it for hung, and could look nowhere.
    public struct Hold: Codable, Sendable, Equatable {
        /// owner: his Pause. behind: he put it behind another. order: his run order waits for room. memory, heat: the conductor's. first: another project goes first.
        public enum Why: String, Codable, Sendable { case owner, behind, order, memory, heat, first }
        public var name: String, pid: Int32, isPaused: Bool, why: Why
        /// Since when it stands still; nil for a slowed one.
        public var since: Date?
        /// The job it stands behind.
        public var behind: String?
        public init(name: String, pid: Int32, isPaused: Bool, why: Why, since: Date? = nil, behind: String? = nil) {
            self.name = name; self.pid = pid; self.isPaused = isPaused; self.why = why; self.since = since; self.behind = behind
        }
        /// Who holds it. The conductor's own comes before the order's: it wakes the job by itself. nil for one slowed for a reason nobody keeps.
        /// - level: what the conductor did to it. - behind: the job it waits for by his press.
        public static func why(isPaused: Bool, level: Conductor.Level?, forHeat: Bool, behind: String?, inOrder: Bool, yields: Bool) -> Why? {
            if level == .paused || !isPaused && level == .slowed { return forHeat ? .heat : .memory }
            guard isPaused else { return yields ? .first : nil }
            return behind != nil ? .behind : inOrder ? .order : .owner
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
    /// T269: as `GateReading.cpuBusy`, for `steinra status`; nil when unread, and in a state written before.
    public var cpuBusy: Double?
    /// T316: how much memory the system moved to the SSD in the last minute, while that is why nothing new starts; nil otherwise, and in a state written before.
    public var spilling: UInt64?
    /// T314: the jobs Steinra holds or slows, at the gate or not; nil when there are none, and in a state written before.
    public var holds: [Hold]?
    /// T334: what holds memory without having asked at the gate, read only while a job waits for memory; nil otherwise, where nothing does, and in a state written before.
    public var outside: [Outside]?
    /// T357: as `GateReading.card`, for `steinra status`; nil where there is no such card, while no job runs, and in a state written before.
    public var card: CardMemory?
    /// T343: the Steinra that wrote this, so that a client can tell one whose look takes long from one that is gone; nil in a state written before.
    public var app: JobKey?
    /// T361: a crash of the whole PC, for an hour after it was up again; nil otherwise, and in a state written before.
    public var crash: SystemCrash?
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
