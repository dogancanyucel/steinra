import Foundation

/// One line of "Everything running": an app with all its helpers, or one program, with what may be done to it.
public struct RunningEntry: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable { case app, backgroundApp, service, macOS, tool, simulator }
    /// What the line is called, as facts (PulseText writes the words).
    public enum Name: Sendable, Equatable {
        case plain(String), claudeCode(sessions: Int), service(exe: String), kernelAndRoot
    }
    /// Why Quit is missing or what to know before it.
    public enum Note: Sendable, Equatable {
        case endsClaudeSessions, keptRunning, partOfMacOS, mayRunAJob, claudeSessions, macOSRestartsIt, toolOrJob, rootOnly
        /// A build tool's daemon kept between builds (`BuildHelpers`); the next build starts it again.
        case buildHelper
        /// An iPhone's, a Watch's … that stands open (`OpenSimulator`), and what goes on in it.
        case simulator(OpenSimulator.Use)
    }
    public var name: Name
    public var bytes: UInt64
    public var processCount: Int
    public var kind: Kind
    /// What Quit does; nil when Pulse offers no Quit, and `note` says why.
    public var quit: Candidate?
    public var note: Note?
    public var id: String
    /// How much of `bytes` is compressed or in swap (T293).
    public var squeezed: UInt64 = 0
}

/// Everything running, biggest first (owner, 2026-11-14: *"when I say optimize, why are not all the apps
/// running in the background listed, macOS's included"* — "all of them listed, a Quit picker"). The suggestions stay
/// `FreeUpPlanner`'s; this list shows the rest and offers Quit only where it is safe.
public enum RunningList {
    /// Quit is never offered for these: Pulse itself, the Claude app (quitting it ends every Claude Code session) and
    /// the Finder (macOS keeps it running).
    static let neverQuit: Set<String> = [ThisApp.bundleID, "com.anthropic.claudefordesktop", "com.apple.finder"]
    /// The memory no readable process holds, as one line in the groups too; PulseText writes its name.
    public static let remainderName = "Kernel & root services"  // not words: a key; PulseText words it
    /// The apps `FreeUpPlanner` never suggests because they may hold a render or a job.
    static let jobApps = ["blender", "unreal", "terminal", "iterm"]
    /// By name: those, and every terminal My jobs knows (`ActiveWork.terminalApps`): Ghostty, Warp and kitty were suggested for
    /// quitting with a Claude session in them (T196).
    static func mayHoldJobs(_ name: String) -> Bool {
        let low = name.lowercased()
        return jobApps.contains { low.contains($0) } || ActiveWork.terminalApps.contains { $0.lowercased() == low }
    }

    /// The apps a job or a Claude Code session of My jobs runs in or under, by bundle path: quitting one ends it - an Unreal an
    /// agent started, an editor whose terminal holds an agent. Never suggested, and not in gamer mode's lists (T196).
    /// - renderRuns: render-run's live renders, which are no work rows: the app one renders in is ended by a Quit too (T205).
    public static func hosts(_ work: [WorkItem], rows: [ProcessRow], renderRuns: [Int32] = []) -> Set<String> {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var out: Set<String> = []
        /// The apps a process stands under: an editor whose terminal it was typed into.
        func climb(from pid: Int32) {
            var cur = byPID[pid].flatMap { byPID[$0.ppid] }
            for _ in 0..<ActiveWork.depth {  // bounded, like every walk up the tree
                guard let c = cur, c.pid > 1 else { break }
                if let app = Grouper.outerApp(of: c.path) { out.insert(app) }
                cur = byPID[c.ppid]
            }
        }
        for w in work where w.kind != .claudeApp {
            for pid in [w.pid] + w.treePIDs + w.pipeline { if let app = byPID[pid].flatMap({ Grouper.outerApp(of: $0.path) }) { out.insert(app) } }
            climb(from: w.pid)
        }
        for render in renderRuns {
            for r in ProcessTree.everything(under: render, rows: rows, myUID: byPID[render]?.uid ?? 0) { if let app = Grouper.outerApp(of: r.path) { out.insert(app) } }
            climb(from: render)
        }
        return out
    }

    /// - rows: the process list; rows of other users count only when their memory was readable (root rows added for
    ///   parent links carry 0).
    /// - unreadable: memory in use that no readable process holds — the kernel and root's services — shown as one line.
    /// - helpers: build tools' daemons by pid → the tool's name (`BuildHelpers.tool`); each is a line of its own.
    /// - idle: pids measured using (almost) no CPU since the last read; a helper gets Quit only while idle, so a build
    ///   in progress is never cut. Unknown is not idle.
    /// - simulators: the ones that stand open: each is one line, for all the programs of its system.
    /// - squeezed: by pid, the memory that is compressed or in swap; empty where nobody read it.
    public static func build(_ rows: [ProcessRow], apps: [RunningApp], myUID: UInt32, unreadable: UInt64,
                             helpers: [Int32: String] = [:], idle: Set<Int32> = [], hosts: Set<String> = [], simulators: [OpenSimulator] = [],
                             squeezed: [Int32: UInt64] = [:]) -> [RunningEntry] {
        let appsByPath = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var groups: [String: (bytes: UInt64, count: Int, sample: ProcessRow, squeezed: UInt64)] = [:]
        var out = simulators.map { s in
            RunningEntry(name: .plain(s.name), bytes: s.bytes, processCount: s.pids.count, kind: .simulator, quit: s.mayClose ? s.candidate : nil,
                         note: .simulator(s.use), id: s.id, squeezed: s.pids.reduce(0) { $0 + (squeezed[$1] ?? 0) })
        }
        let inside = Set(simulators.flatMap(\.pids))
        for r in rows where (r.uid == myUID || r.footprint > 0) && !inside.contains(r.pid) {
            if let tool = helpers[r.pid], r.uid == myUID {
                // T40 (owner, 2026-11-18: "add the Quit button"): a Gradle daemon left by yesterday's build held 4.5 GB
                // on Android Studio's bundled Java, read as "Android Studio" with no button while Android Studio was
                // closed. It ends by pid like a restart-by-itself service; its build tool starts a new one when needed.
                out.append(RunningEntry(name: .plain(tool), bytes: r.footprint, processCount: 1, kind: .tool,
                                        quit: idle.contains(r.pid) ? Candidate(name: tool, appPath: r.path, bundleID: "",
                                                                               bytes: r.footprint, isFrontmost: false,
                                                                               servicePID: r.pid) : nil,
                                        note: .buildHelper, id: "helper-\(r.pid)", squeezed: squeezed[r.pid] ?? 0))
                continue
            }
            // macOS's own only: a simulator's web pages are the simulator's, and one row says one thing of all it holds.
            let key = Grouper.outerApp(of: r.path) ?? (Grouper.isWebContent(r.path) && Grouper.isSystemPath(r.path) ? Grouper.webContent : r.path)
            let g = groups[key]
            groups[key] = ((g?.bytes ?? 0) + r.footprint, (g?.count ?? 0) + 1, g?.sample ?? r, (g?.squeezed ?? 0) + (squeezed[r.pid] ?? 0))
        }
        out += groups.map { key, g in
            var e = entry(key: key, bytes: g.bytes, count: g.count, sample: g.sample, app: appsByPath[key], hostsJob: hosts.contains(key))
            e.squeezed = g.squeezed
            return e
        }
        if unreadable > 0 {
            out.append(RunningEntry(name: .kernelAndRoot, bytes: unreadable, processCount: 0, kind: .macOS, quit: nil,
                                    note: .rootOnly, id: "remainder"))
        }
        return out.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
    }

    /// Whose memory lies compressed or in swap, the most first (T293; owner, 2026-12-24: he had closed most of his agents, and the swap had not come back: an idle Gradle daemon that no
    /// chat stood behind held 4.6 GB of it). macOS brings none of it back by itself; the end of its program does.
    public static func swapped(_ entries: [RunningEntry]) -> [RunningEntry] {
        Array(entries.filter { $0.squeezed >= swapFloor }.sorted { $0.squeezed != $1.squeezed ? $0.squeezed > $1.squeezed : $0.id < $1.id }.prefix(swapRows))
    }
    /// Less than this is every program's: a hundred of macOS's own hold some.
    static let swapFloor: UInt64 = 100 << 20
    static let swapRows = 5

    static func entry(key: String, bytes: UInt64, count: Int, sample: ProcessRow, app: RunningApp?, hostsJob: Bool = false) -> RunningEntry {
        if let app {
            // By its path too: macOS's own agents may name no bundle id (universalaccessd, GamePolicyAgent; T39).
            let isApple = app.bundleID.lowercased().hasPrefix("com.apple.") || Grouper.isSystemPath(app.path)
            let kind: RunningEntry.Kind = app.policy == .regular ? .app : .backgroundApp
            var quit: Candidate? = Candidate(name: app.name, appPath: app.path, bundleID: app.bundleID, bytes: bytes,
                                             isFrontmost: app.isFrontmost)
            var note: RunningEntry.Note?
            if neverQuit.contains(app.bundleID.lowercased()) {
                quit = nil
                note = app.bundleID.lowercased().contains("anthropic") ? .endsClaudeSessions : .keptRunning
            } else if kind == .backgroundApp && isApple {
                // Control Center, Notification Center, the Dock's helpers: part of the desktop itself.
                quit = nil
                note = .partOfMacOS
            } else if hostsJob || mayHoldJobs(app.name) {
                // Quit stays (a normal quit asks to save), but these are left out of the suggestions for a reason.
                note = .mayRunAJob
            }
            return RunningEntry(name: .plain(app.name), bytes: bytes, processCount: count, kind: kind, quit: quit, note: note, id: key)
        }
        let exe = String(sample.path.lastPathPart)
        let name = Grouper.displayName(of: key)
        if ActiveWork.isClaudeCode(sample.path) {
            return RunningEntry(name: .claudeCode(sessions: count), bytes: bytes, processCount: count, kind: .tool, quit: nil,
                                note: .claudeSessions, id: key)
        }
        if SafeServices.isOne(sample.path), count == 1 {
            return RunningEntry(name: .service(exe: exe), bytes: bytes, processCount: count, kind: .service,
                                quit: Candidate(name: exe, appPath: sample.path, bundleID: "",
                                                bytes: bytes, isFrontmost: false, servicePID: sample.pid),
                                note: nil, id: key)
        }
        if Grouper.isSystemPath(sample.path) || sample.path.hasPrefix("/System/") {
            return RunningEntry(name: .plain(name), bytes: bytes, processCount: count, kind: .macOS, quit: nil,
                                note: .macOSRestartsIt, id: key)
        }
        return RunningEntry(name: .plain(name), bytes: bytes, processCount: count, kind: .tool, quit: nil,
                            note: .toolOrJob, id: key)
    }
}

/// Build tools' daemons: a build starts one and leaves it running, idle, for the next build — Gradle's held 4.5 GB for
/// eleven hours here (2026-11-18). Told apart by the Java main class they run, never by the path (Android Studio's
/// bundled Java also runs the IDE itself).
public enum BuildHelpers {
    static let mainClasses = ["org.gradle.launcher.daemon.bootstrap.GradleDaemon": "Gradle",  // not words: a product's name
                              "org.jetbrains.kotlin.daemon.KotlinCompileDaemon": "Kotlin"]  // not words: a product's name

    /// Only a `java` process can be one: the arguments of the rest are never read.
    public static func mayBe(_ row: ProcessRow) -> Bool { row.path.lastPathPart == "java" }

    /// The tool's name when the arguments run its daemon's main class; nil otherwise.
    public static func tool(arguments: [String]) -> String? {
        arguments.lazy.compactMap { mainClasses[$0] }.first
    }

    /// Below this CPU since the last read a helper is idle (no build is using it).
    public static let idlePercent = 2.0
}
