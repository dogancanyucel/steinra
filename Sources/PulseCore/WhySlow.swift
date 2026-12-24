import Foundation

// T42 (owner's idea 2, "tumunu yapalim", 2026-11-20): "Why is my Mac slow?" in one sentence and one action, from the
// readings Steinra already has. Pure rules; PulseText writes the words, the app reads the input and shows the answer.

/// An app and its share of the whole processor over the last read interval (0–100, like the CPU card), all its
/// processes together — a browser's renderer helpers count under the browser.
public struct AppCPU: Sendable, Equatable {
    public var name: String
    public var group: AppGroup
    public var percent: Double
    /// The outer `.app` bundle, so the answer can offer to quit it; nil for a command-line program.
    public var appPath: String?
    /// It is somebody's work, or a Quit would end some: a tool an app carries (`CPUUse.isCarriedTool`), or an app with a command running in its
    /// terminal. My jobs has those.
    public var holdsWork: Bool
    public init(name: String, group: AppGroup, percent: Double, appPath: String? = nil, holdsWork: Bool = false) {
        self.name = name; self.group = group; self.percent = percent; self.appPath = appPath; self.holdsWork = holdsWork
    }
}

public enum CPUUse {
    /// The executables of Spotlight's indexing that the owner's account can read. `mds` and `mds_stores` run as root
    /// and their CPU cannot be read without root, so a busy index shows here only through its per-user workers
    /// (measured 2026-11-20: 11 `mdworker_shared` of the owner's, `mds` root's). Only macOS's own copies under /System:
    /// each iOS Simulator runtime carries its own Spotlight processes, and those index the simulator, not the Mac.
    public static let spotlight: Set<String> = ["mdworker", "mdworker_shared", "corespotlightd", "mdbulkimport"]

    static func isSpotlight(_ path: String) -> Bool {
        path.hasPrefix("/System/") && spotlight.contains(String(path.lastPathPart))
    }

    /// Shares of the whole processor (0–100).
    public struct Reading: Sendable, Equatable {
        /// The app using the most, of those that were seen.
        public var top: AppCPU?
        /// The readable Spotlight processes together.
        public var spotlight: Double
        /// Everything the list shows, together: what the processor did beyond it is root's, or ended between two reads.
        public var seen: Double
    }

    /// The app using the most processor, and the readable Spotlight processes' share, between two reads of the process
    /// list `interval` seconds apart. `cores`: the share is of the whole processor, so 800 % of one core on 10 cores is
    /// 80 %, the scale the CPU card speaks. nil on the first read (no `previous`) — never a 0 that reads as "idle".
    /// - now: when `rows` were read.
    /// - kind: each process's group and display name — the Sampler passes `GroupMemo.kind`, the same answer RAM per
    ///   app uses, so a name here is the name Overview's rows show.
    /// - simulators: `Simulators.names`. A simulator is his work whatever program of it is busy: an app of his under test there stood as the Mac's app of that name, with a Quit
    ///   that reached nothing (T272).
    public static func read(_ rows: [ProcessRow], previous: [Int32: UInt64], interval: TimeInterval, cores: Int, now: Date = Date(),
                            simulators: [Int32: String] = [:], kind: (ProcessRow) -> (AppGroup, String)) -> Reading? {
        guard interval > 0, cores > 0, !previous.isEmpty else { return nil }
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }), lastRead = now - interval
        var byApp: [String: (group: AppGroup, path: String?, nanos: UInt64, isTool: Bool)] = [:]
        var spotlightNanos: UInt64 = 0, all: UInt64 = 0
        for r in rows {
            // Born since the last read (a build's compilers live a second or two), its pid another's before it or not: all it used is of
            // this interval. Left out, a build that held the processor was nobody (T206). Its start unread, a count below the
            // last one is another process's: left out, not counted as negative.
            let isNew = r.started.map { $0 > lastRead } ?? false
            guard let before = isNew ? 0 : previous[r.pid], r.cpuNanos >= before else { continue }
            let used = r.cpuNanos - before
            guard used > 0 else { continue }
            all += used
            if isSpotlight(r.path) { spotlightNanos += used }
            if let name = simulators[r.pid] {
                byApp[name, default: (.xcode, nil, 0, true)].nanos += used
                continue
            }
            let (group, name) = kind(r), isTool = isCarriedTool(r, byPID)
            byApp[isTool ? String(r.path.lastPathPart) : name, default: (group, isTool ? nil : Grouper.outerApp(of: r.path), 0, isTool)].nanos += used
        }
        func share(_ nanos: UInt64) -> Double { Double(nanos) / (interval * 1e9 * Double(cores)) * 100 }
        let top = byApp.max { $0.value.nanos < $1.value.nanos }.map { name, app in
            let percent = share(app.nanos)
            // Asked only of one the answer may name: it walks the whole list.
            return AppCPU(name: name, group: app.group, percent: percent, appPath: app.path,
                          holdsWork: app.isTool || percent >= WhySlow.namedPercent && app.path.map { runsCommands(in: $0, rows, byPID) } ?? false)
        }
        return Reading(top: top, spotlight: share(spotlightNanos), seen: share(all))
    }

    /// A tool an app carries for others and that runs without it: Xcode's compilers under `xcodebuild` in Terminal, Gradle on Android
    /// Studio's Java. "Xcode uses 80 % of the processor" stood there with Quit Xcode, and Xcode was closed (T206). One the app started
    /// itself is the app's work.
    static func isCarriedTool(_ row: ProcessRow, _ byPID: [Int32: ProcessRow]) -> Bool {
        guard row.path.contains("/Contents/Developer/") || row.path.contains("/Contents/jbr/"), let app = Grouper.outerApp(of: row.path),
              row.path.hasPrefix(app + "/Contents/Developer/") || row.path.hasPrefix(app + "/Contents/jbr/") else { return false }
        return !above(row, byPID).contains { $0.path.hasPrefix(app + "/Contents/MacOS/") }
    }

    /// Whether a program not the app's own runs under a shell of the app's: typed into its terminal, or started there by an agent. Quitting
    /// the app ends it. (Terminals are known by name, `RunningList.mayHoldJobs`: root's `login` stands between them and their shells.)
    static func runsCommands(in app: String, _ rows: [ProcessRow], _ byPID: [Int32: ProcessRow]) -> Bool {
        rows.contains { r in
            guard !ActiveWork.keepsJobs(r.path), Grouper.outerApp(of: r.path) != app else { return false }
            // An agent an editor's extension started has no shell above it, and is his work no less (T206).
            var underShell = ActiveWork.isClaudeCode(r.path) || ActiveWork.agents.contains(ActiveWork.exe(r.path))
            for p in above(r, byPID) {
                if ActiveWork.keepsJobs(p.path) { underShell = true } else if Grouper.outerApp(of: p.path) == app { return underShell }
            }
            return false
        }
    }

    /// The processes a process stands under, its parent first; bounded, like every walk up the tree.
    private static func above(_ row: ProcessRow, _ byPID: [Int32: ProcessRow]) -> some Sequence<ProcessRow> {
        sequence(state: byPID[row.ppid]) { next -> ProcessRow? in
            guard let p = next, p.pid > 1 else { return nil }
            next = byPID[p.ppid]
            return p
        }.prefix(ActiveWork.depth)
    }
}

/// What Steinra can see when the owner asks why the Mac is slow. nil is "not read", never "fine".
public struct SlowInput: Sendable, Equatable {
    public var pressure: PressureLevel
    public var swapUsed: UInt64?
    /// macOS's thermal state is `.serious` or `.critical`: it is slowing the chip (`WarningReason.isHot`).
    public var hot: Bool
    public var cpu: Double?
    public var gpu: Double?
    public var diskFree: UInt64?
    public var diskTotal: UInt64?
    public var biggestGroup: GroupMemory?
    public var topCPU: AppCPU?
    /// All that the process list shows of the processor's use (`CPUUse.Reading.seen`); nil when it was not read twice yet.
    public var seenCPU: Double?
    /// Readable Spotlight processes' share of the whole processor; nil when the process list was not read twice yet.
    public var spotlightCPU: Double?
    /// The longest-stuck crash reporter (`StuckWatch`); nil when none is stuck or the processes were not read.
    public var stuck: StuckFinding?

    public init(pressure: PressureLevel, swapUsed: UInt64? = nil, hot: Bool = false, cpu: Double? = nil, gpu: Double? = nil,
                diskFree: UInt64? = nil, diskTotal: UInt64? = nil, biggestGroup: GroupMemory? = nil, topCPU: AppCPU? = nil,
                seenCPU: Double? = nil, spotlightCPU: Double? = nil, stuck: StuckFinding? = nil) {
        self.pressure = pressure; self.swapUsed = swapUsed; self.hot = hot; self.cpu = cpu; self.gpu = gpu
        self.diskFree = diskFree; self.diskTotal = diskTotal; self.biggestGroup = biggestGroup; self.topCPU = topCPU
        self.seenCPU = seenCPU; self.spotlightCPU = spotlightCPU; self.stuck = stuck
    }
}

/// The one cause the sentence names, with the facts it quotes.
public enum SlowCause: Sendable, Equatable {
    /// Memory pressure red: macOS is compressing and swapping hard.
    case memoryFull(biggest: GroupMemory?)
    /// A crash reporter left spinning by a program that ended (`StuckWatch`): a core lost for nothing until it is quit.
    case stuckReporter(StuckFinding)
    /// macOS is slowing the chip to cool it; `top` names what heats it when known (`WhySlow.named`).
    case hot(top: AppCPU?)
    /// The startup disk is under the low-disk alert's line.
    case diskFull(percentFree: Int)
    /// Pressure yellow with swap past Levels.swap's line.
    case memoryTight(swap: UInt64)
    /// Spotlight's indexing holds a real share of the processor; it ends by itself.
    case spotlight(percent: Double)
    /// The processor is past Levels.load's danger line; `top` when one app is behind it (`WhySlow.named`).
    case cpuBusy(total: Double, top: AppCPU?)
    case gpuBusy(percent: Double)
    /// Every reading the rules use was read and none is past its line.
    case nothingFound
    /// Memory, the processor, the graphics chip or the disk was not read: the rules cannot tell.
    case notKnown
}

/// Where the answer's one button goes; nil for a cause whose action is to wait, or that has none.
public enum SlowAction: Sendable, Equatable {
    case freeMemory, cleanDisk, myJobs
    /// Quit the named app the owner's way (it may ask to save; it is never forced) — the button is his click.
    case quit(name: String, appPath: String)
    /// Quit a stuck crash reporter: the card asks first, then SIGTERM reaches only this pid with this start time.
    case quitStuck(StuckFinding)
}

public enum WhySlow {
    /// Spotlight's readable share of the whole processor from which it is named: 20 % of the whole on this 10-core
    /// M5 is two cores busy indexing. Not measured during a real index (none ran while T42 was built) — a starting line.
    public static let spotlightPercent = 20.0
    /// The same share makes an app worth naming.
    static let namedPercent = 20.0

    /// The app behind it: one with a real share, and nothing unseen that could use more. Steinra does not see root's processes (`backupd`,
    /// `mds_stores`) nor what began and ended between two reads: with the processor 93 % busy the biggest it saw was "Google Chrome uses 3 %",
    /// with a Quit beside it (T206).
    static func named(_ i: SlowInput) -> AppCPU? {
        guard let top = i.topCPU, top.percent >= namedPercent else { return nil }
        return top.percent >= (i.cpu ?? 0) - (i.seenCPU ?? top.percent) ? top : nil
    }

    /// The first cause that holds, most severe first: red memory and heat slow everything at once; a nearly full disk
    /// leaves swap no room; yellow memory with swap and Spotlight are slow-everything causes with a known end; a busy
    /// processor or GPU is one app's work. One cause on purpose — the owner asked for one sentence and one action.
    public static func diagnose(_ i: SlowInput) -> SlowCause {
        if i.pressure == .critical { return .memoryFull(biggest: i.biggestGroup) }
        // Before heat and a busy processor: a stuck reporter is often what heats the chip, and quitting it is the cure.
        if let s = i.stuck { return .stuckReporter(s) }
        if i.hot { return .hot(top: named(i)) }
        if let free = i.diskFree, let total = i.diskTotal, Levels.disk(free: free, total: total) == .danger {
            return .diskFull(percentFree: Int((Double(free) / Double(total) * 100).rounded(.down)))
        }
        if i.pressure == .warning, let swap = i.swapUsed, Levels.swap(bytes: swap) == .attention {
            return .memoryTight(swap: swap)
        }
        if let s = i.spotlightCPU, s >= spotlightPercent { return .spotlight(percent: s) }
        if let cpu = i.cpu, Levels.load(cpu) == .danger { return .cpuBusy(total: cpu, top: named(i)) }
        if let gpu = i.gpu, Levels.load(gpu) == .danger { return .gpuBusy(percent: gpu) }
        // "Within their limits" needs every reading the causes above lean on; without one the rules cannot tell.
        let unread = i.pressure == .unknown || i.cpu == nil || i.gpu == nil || i.diskFree == nil || i.diskTotal == nil
            || i.pressure == .warning && i.swapUsed == nil
        return unread ? .notKnown : .nothingFound
    }

    /// Red or yellow memory → Free up memory; a full disk → Clean up disk; heat or a busy GPU → My jobs, where a render
    /// or an agent's command can be paused. A busy processor: a job's app, or one that holds a job → My jobs; an everyday app
    /// → Quit it, as Background items' Quit does (a polite quit the app may refuse; force quit stays behind its second confirmation).
    /// No button for Spotlight or another system process (Steinra never touches them; Spotlight ends by itself), for a
    /// command-line program (no app to ask), or when nothing was found.
    public static func action(for cause: SlowCause) -> SlowAction? {
        switch cause {
        case .memoryFull, .memoryTight: return .freeMemory
        case .stuckReporter(let s): return .quitStuck(s)
        case .diskFull: return .cleanDisk
        case .hot, .gpuBusy: return .myJobs
        case .cpuBusy(_, let top):
            guard let top else { return .myJobs }
            // A terminal's Quit ends what runs in it, and an editor's the agent in its terminal (T206).
            if isJob(top.group) || top.holdsWork || RunningList.mayHoldJobs(top.name) { return .myJobs }
            guard top.group != .system, let path = top.appPath else { return nil }
            return .quit(name: top.name, appPath: path)
        case .spotlight, .nothingFound, .notKnown: return nil
        }
    }

    /// The card's colour: red for what slows everything now (red memory, heat, a disk under the alert line), amber for
    /// the rest, fine when nothing was found, nil (dim) when the rules cannot tell.
    public static func level(of cause: SlowCause) -> Level? {
        switch cause {
        case .memoryFull, .hot, .diskFull: .danger
        case .memoryTight, .spotlight, .cpuBusy, .gpuBusy, .stuckReporter: .attention
        case .nothingFound: .normal
        case .notKnown: nil
        }
    }

    /// The groups My jobs lists work from: renders, Python and AI jobs, Claude sessions' commands.
    static func isJob(_ g: AppGroup) -> Bool { g == .blenderUnreal || g == .pythonAI || g == .claude }
}
