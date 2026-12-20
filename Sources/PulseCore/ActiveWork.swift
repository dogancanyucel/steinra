import Foundation

/// What the Mac is working on right now, found in the process list — not only what heavy-run.sh and render-run.sh
/// wrapped. Owner, 2026-11-14: *"why does it not show the terminal, the background renders, the Claude app"* — a Blender
/// render at 473 % CPU, started by a Claude Code session's background shell, ran while My jobs said "Nothing is
/// running", because only the wrappers' files were read.
public struct WorkItem: Sendable, Equatable, Identifiable {
    public enum Kind: Int, Sendable, Comparable, CaseIterable {
        case render, command, claudeSession, claudeApp
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        /// Whether the run order takes this kind (T28, owner, 2026-11-16: "Start an order" on a working or an idle
        /// agent "sacma"). A Claude Code session or the Claude app is where the owner gives work, not a job to queue:
        /// it gets no order button and never joins an order by itself; Pause and Stop stay.
        public var joinsOrder: Bool { self == .render || self == .command }
    }

    public var kind: Kind
    /// "Blender", "Claude Code", "Claude", "python3".
    public var name: String
    /// Where it runs: "Macos Optimization" for a session, "Claude Code · noodlewhy" or "Terminal" for a command or
    /// render; "" when unknown.
    public var detail: String
    /// nil until two reads exist (CPU % is CPU time over wall time between them).
    public var cpuPercent: Double?
    public var bytes: UInt64
    public var started: Date?
    public var pid: Int32
    /// Paused by a SIGSTOP (Pulse's or anyone's).
    public var isPaused = false
    /// A Claude Code session's working folder (its whole path); nil for other kinds or when unread.
    public var folder: String? = nil
    /// The Claude Code session a command or render runs under; nil when a Terminal tab or nobody started it.
    /// A session with such a command is working even while its transcript is quiet (a long build, a render).
    public var session: Int32? = nil
    /// Started by the gate (`steinra run` or the MCP `run_job`, T27): the gate already queues it by GPU and memory, so
    /// it never joins the run order as well — two queues would pause each other's jobs.
    public var viaGate = false
    /// A job's whole tree (its root first, then a pipeline's other commands' trees): what its memory and CPU are summed
    /// over and what Pause and Stop reach. heavy-run's Python may sit below a `zsh -lc` root or inside a script, and the
    /// tiles count that reservation as this row. Empty for a session, the Claude app and Windows' rows.
    public var treePIDs: [Int32] = []
    /// The other commands of the same pipeline (`python x.py | tail -15`), folded into this row (T144): Pause and Stop
    /// reach them with it, and they are not jobs of their own. Empty for a command run alone and every other kind.
    public var pipeline: [Int32] = []
    /// render-run's pid when this gate job runs inside one of its renders (`render-run.sh run -- steinra run -- …`): both
    /// rows stay, for their buttons, and the tiles count one render.
    public var wrapper: Int32? = nil
    /// A command listed because an app or an agent other than Claude Code or a terminal started it (Antigravity,
    /// Cursor, a CLI agent), or that runs in tmux or screen (T149). Its Pause, Stop and order buttons work, but it joins an order and is eased off under red
    /// memory pressure only once the owner adds it: such an app also starts long-lived helpers (a language server)
    /// that must not take a render's place (Fable review, 2026-11-17).
    public var byAppOrAgent = false
    /// A Blender or Unreal window the owner opened from Dock or Finder: never in the run order nor the conductor's,
    /// however busy; only work a terminal or an agent started is managed (owner, 2026-12-19).
    public var isOwnersEditor = false
    /// A Blender or Unreal window a shell started (an agent drives it over MCP) that renders nothing now: a program
    /// standing open, so it joins an order and is eased off only once the owner adds it, like `byAppOrAgent`.
    public var isOpenEditor = false
    /// Nothing that could have started it runs above it any more: its session or Terminal tab ended and it runs on, or an
    /// agent let it go with `&`. My jobs tags it "in the background"; the order and the conductor take it only once the
    /// owner adds it, a render too (owner, 2026-12-19, T149).
    public var isLeftBehind = false
    /// A render row with no render running in it now: a script between two ffmpeg calls, or one that trains after them.
    /// It keeps its section, but the gate's "a render runs" does not count it (T148).
    public var isBetweenRenders = false
    /// "tmux" or "screen" when that started the row's process itself (`tmux new -d 'python3 x.py'`): it wakes such a child
    /// the moment it stops (measured 2026-12-19), so Pause cannot hold it and the order and the conductor leave it alone. A job
    /// under a shell in the pane stays paused.
    public var wokenBy: String? = nil
    /// A row keeps its identity when its kind changes, so an open Stop confirmation stays.
    public var id: String { "\(pid)-\(started?.timeIntervalSince1970 ?? 0)" }
    public var key: JobKey { JobKey(pid: pid, started: started) }
    /// Whether this row takes the run order's buttons and joins an order by itself.
    public var joinsOrder: Bool { kind.joinsOrder && !viaGate && !isOwnersEditor && wokenBy == nil }
}

/// The pipes a process reads from and writes to, each named by its reading end: `a | b` when a's output is b's input.
/// Both nil for a process with none, or one that is gone.
public struct PipeEnds: Sendable, Equatable {
    public var input: UInt64?, output: UInt64?
    public init(input: UInt64?, output: UInt64?) { self.input = input; self.output = output }
}

/// What macOS's launchd, the parent of every process whose own parent ended, says of a child of its own.
public enum UnderLaunchd: Sendable, Equatable {
    /// launchd started it: an app, a login item, a background service.
    case launchdJob
    /// Its parent ended and it runs on, still in its parent's login session (`nohup x &`, a closed tab).
    case leftBehind
    /// Its parent ended and it leads a session of its own: a job started detached, or a program that made itself a
    /// service (a Gradle daemon, Unreal's trace server).
    case detached
}

public enum ActiveWork {
    /// Below this a Blender or Unreal editor is only open, not rendering; a render keeps several cores busy.
    public static let busyPercent = 50.0
    /// CPU % over a longer gap says nothing about now: after an hour with the page closed a render at 600 % read as 20 %
    /// and the gate took its lenient limit. Such a read counts as the first one. Three of My jobs' refreshes.
    public static let maxInterval: TimeInterval = 15

    /// Whether a render runs and is not paused — a render row (a gate job's or one nobody queued, like a session's
    /// `ue.sh … render`) or one of render-run's renders, which `find` leaves out of the rows. The gate holds a GPU job
    /// to its stricter limit beside one (T37, `Gate.gpuLimit`).
    /// - renderRunPIDs: render-run's live renders. - paused: whether a pid is held (Steinra's pause or anyone's SIGSTOP).
    /// - waiting: processes that only wait at the gate (`waitingAtGate`): a render-run render among them renders nothing yet.
    public static func renderRunning(_ items: [WorkItem], renderRunPIDs: [Int32], waiting: Set<Int32> = [],
                                     paused: (Int32) -> Bool) -> Bool {
        // A row is a render only while one runs in it, whatever else in it waits at the gate.
        items.contains { $0.kind == .render && !$0.isBetweenRenders && !$0.isPaused && !paused($0.pid) }
            || renderRunPIDs.contains { !paused($0) && !waiting.contains($0) }
    }

    /// The ancestors of every gate client still waiting for its grant — a `steinra` process with no child but the
    /// `open` helper (once granted, the job it starts is its child). A render-run render wrapped around `ue.sh … render`,
    /// which calls `steinra run`, is marked running by render-run while its render waits: counted as "a render runs",
    /// it held its own job to the 50 % beside-a-render limit for 45 min while only Chrome and WindowServer used the GPU
    /// (Noodlewhy, 2026-11-28). Read from the process list, so it holds from the first read. An agent's `steinra mcp`
    /// server has no child either and waits for nothing.
    public static func waitingAtGate(_ rows: [ProcessRow], arguments: (Int32) -> [String]? = { _ in nil }) -> Set<Int32> {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let parents = Set(rows.filter { $0.path != openHelper }.map(\.ppid))
        var out = Set<Int32>()
        for client in rows where isRelay(client.path) && !parents.contains(client.pid) && arguments(client.pid)?.dropFirst().first != "mcp" {
            var cur = byPID[client.ppid]
            for _ in 0..<12 {  // bounded, like every walk up the tree
                guard let c = cur, c.pid > 1 else { break }
                out.insert(c.pid)
                cur = byPID[c.ppid]
            }
        }
        // A wrapper whose script renders beside the step that waits does render: the gate read it as waiting and let a GPU
        // job in at the idle limit (2026-12-20).
        guard !out.isEmpty else { return out }  // nobody waits: the process list is not walked again on every look
        for render in rows where Self.isRenderProgram(exe(render.path)) && !render.isStopped {
            var cur = byPID[render.ppid]
            for _ in 0..<12 {
                guard let c = cur, c.pid > 1 else { break }
                out.remove(c.pid)
                cur = byPID[c.ppid]
            }
        }
        return out
    }

    /// Blender, Unreal or ffmpeg, by its executable's name.
    static func isRenderProgram(_ exe: String) -> Bool {
        let low = exe.lowercased()
        return low == "blender" || low == "ffmpeg" || low.hasPrefix("unrealeditor")
    }

    /// Other makers' agents typed into a Terminal tab: the owner talks to one there, as to a Claude Code session, so the run
    /// order and the conductor take it only when he adds it (DECISIONS 2026-11-17's rule for agents, which knew them only
    /// under an app or launchd: in a tab one counted as a batch job and was paused mid-talk, 2026-12-20).
    static let agents: Set<String> = ["codex", "gemini", "aider", "hermes", "opencode", "cursor-agent", "copilot", "amp", "goose", "qwen",  // not words: programs' names
                                      "crush", "droid", "kiro-cli", "openhands", "grok", "plandex", "interpreter"]  // not words: programs' names
    /// Two refreshes of My jobs (every 5 s): a command seen this long is running in the background, not a quick check.
    public static let minCommandAge: TimeInterval = 10
    static let terminalApps: Set<String> = ["Terminal", "iTerm", "iTerm2", "Ghostty", "WezTerm", "kitty", "Alacritty", "Warp"]
    /// Shells, and programs that only start the command after them (`env`, `nohup`, `timeout 580 python3 x.py`): never a
    /// row, and the command they start is listed as a shell's (T144: a `gtimeout` row stood for a Python that had none).
    static let shells: Set<String> = ["zsh", "bash", "sh", "dash", "fish", "login", "tmux", "screen", "env", "nohup", "caffeinate",
                                      "timeout", "gtimeout", "nice", "time", "stdbuf"]
    /// "tmux" or "screen" for the server whose panes hold jobs, nil for anything else. Homebrew's screen runs as `screen-5.0.1`.
    static func multiplexer(_ exe: String) -> String? {
        exe == "tmux" ? "tmux" : exe == "screen" || exe.hasPrefix("screen-") ? "screen" : nil  // not words: programs' names
    }
    /// The terminal multiplexer that started this process itself and wakes it whenever it stops (`WorkItem.wokenBy`).
    public static func wokenBy(_ pid: Int32, in rows: [Int32: ProcessRow]) -> String? {
        rows[pid].flatMap { rows[$0.ppid] }.flatMap { multiplexer(exe($0.path)) }
    }
    static func isShell(_ exe: String) -> Bool { shells.contains(exe) || multiplexer(exe) != nil }

    /// Programs that pass their input on, cut or copied.
    static let filters: Set<String> = ["tail", "head", "tee", "cat", "grep", "egrep", "rg", "sed", "awk", "cut", "tr", "sort", "uniq",
                                       "wc", "less", "ts"]
    /// A script's pause between two looks is no job: listed, it was the newest one, so red memory eased off a `sleep` before
    /// the job that took the memory, and an order that paused it left its script standing (T150, seen live 2026-12-19).
    static let waits: Set<String> = ["sleep", "gsleep"]
    /// What the owner sits in front of in a tab, and the shell prompt's own helper: never a job, or red memory would
    /// freeze his editor or his ssh session. Seen when a Terminal tab's jobs were first really listed (T149).
    static let interactive: Set<String> = ["vim", "nvim", "vi", "view", "nano", "pico", "emacs", "hx", "micro", "ssh", "mosh-client", "telnet", "less",
                                           "more", "most", "man", "top", "htop", "btop", "glances", "lazygit", "tig", "mc", "ranger", "yazi", "fzf"]
    static func isInteractive(_ exe: String) -> Bool {
        interactive.contains(exe) || exe.hasPrefix("emacs-") || exe.hasPrefix("gitstatusd")
    }
    /// The gate's client (`steinra run`, `steinra mcp`). It is never a row: while it waits for a grant it runs nothing
    /// (the gate's waiting list shows the job). Once granted, the process it started is the job's one row, whatever
    /// that process is — the MCP server starts `/bin/zsh -lc <command>`, heavy-run's own Python runs the render under
    /// it — and nothing deeper in that tree gets a row of its own. Measured 2026-11-17: two waiting clients were listed
    /// as running commands with Pause and "Start an order"; a client paused there freezes when its grant comes, and the
    /// gate keeps its memory reserved for nothing.
    static let relays: Set<String> = ["steinra"]
    /// The name an agent gave a gate job, read from its client's arguments (`steinra run --name x -- ./gradlew.bat`):
    /// the job's row name until the gate's state names its pid (T189). nil without a `run --name` before `--`.
    static func gateJobName(_ arguments: [String]?) -> String? {
        guard let arguments, arguments.count > 1, arguments[1] == "run" else { return nil }
        var i = 2
        while i + 1 < arguments.count, arguments[i] != "--" {
            if arguments[i] == "--name" { return arguments[i + 1].isEmpty ? nil : arguments[i + 1] }
            i += 1
        }
        return nil
    }

    /// The rows the run order may take by itself and the conductor may ease off: those that take the order's buttons,
    /// except, until the owner puts it in the order, a command another app or agent started (`byAppOrAgent`), a job left
    /// running in the background (`isLeftBehind`) and an editor that only stands open (`isOpenEditor`).
    public static func autoManaged(_ work: [WorkItem], inOrder: (JobKey) -> Bool) -> [WorkItem] {
        work.filter { $0.joinsOrder && ((!$0.byAppOrAgent && !$0.isLeftBehind && !$0.isOpenEditor) || inOrder($0.key)) }
    }

    /// Whether a process is a shell that keeps a terminal's jobs: not `shells`, which holds tmux's server and `env` too.
    public static func keepsJobs(_ path: String) -> Bool { ["zsh", "bash", "sh", "dash", "fish", "ksh", "tcsh"].contains(exe(path)) }

    /// CPU % of the jobs under these pids (render-run's wrappers, which `find` gives no row), by the same rules as a row's:
    /// under heat alone the conductor eases off the job using the most CPU, and a render with none known was never it.
    public static func cpuPercent(under roots: Set<Int32>, rows: [ProcessRow], previous: [Int32: UInt64], interval: TimeInterval,
                                  now: Date) -> [Int32: Double] {
        guard !roots.isEmpty else { return [:] }
        var out: [Int32: Double] = [:]
        for root in roots {
            let members = ProcessTree.members(of: root, rows: rows, myUID: rows.first { $0.pid == root }?.uid ?? 0, otherRoots: [], never: [])
            let readings = members.compactMap { percent($0, previous: previous, interval: interval, now: now) }
            if !readings.isEmpty { out[root] = readings.reduce(0, +) }
        }
        return out
    }

    /// One process's CPU % since the read before; nil when it cannot be told.
    static func percent(_ r: ProcessRow, previous: [Int32: UInt64], interval: TimeInterval, now: Date) -> Double? {
        // 0 is a reading that failed (`ProcessProbe`), not a process that used nothing.
        guard interval > 0, interval <= maxInterval, let before = previous[r.pid], before > 0, r.cpuNanos >= before else { return nil }
        // Started since the read before: that number was another process's with the same pid.
        if let s = r.started, s > now.addingTimeInterval(-interval) { return nil }
        return Double(r.cpuNanos - before) / (interval * 1e9) * 100
    }

    /// Whether a process is the gate's client. Its subtree belongs to the gate's job, never to the Claude Code session
    /// or shell above it: pausing a session must not freeze a client waiting for its grant (`ProcessTree.members`).
    public static func isRelay(_ path: String) -> Bool { relays.contains(exe(path)) }

    /// `steinra run` starts `open -g -b …` as its child to launch Steinra when it is not running: a helper for under a
    /// second, not the agent's job.
    static let openHelper = "/usr/bin/open"

    /// Whether this process runs inside a gate job (a client is among its ancestors): render-run's bash under
    /// `steinra run`, or under a script the gate started, is then queued by the gate, never by the run order too. Read
    /// from the process list, so it holds from the first read — the gate's own state learns the job's pid up to a look
    /// (5 s) later.
    public static func startedByGate(_ pid: Int32, rows: [ProcessRow]) -> Bool {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        guard let row = byPID[pid], row.path != openHelper, !isRelay(row.path) else { return false }
        var cur = byPID[row.ppid]
        for _ in 0..<12 {  // bounded, like every walk up the tree
            guard let c = cur else { return false }
            if isRelay(c.path) { return true }
            cur = byPID[c.ppid]
        }
        return false
    }

    /// - rows: every process, the owner's and root's (a Terminal tab's shell hangs under a root `login`); only the
    ///   owner's are listed.
    /// - previous: each pid's `cpuNanos` at the last read, `interval` seconds ago (empty on the first read).
    /// - cwd: a process's working folder; asked only for Claude Code sessions, to name their project.
    /// - wrapped: pids render-run.sh already shows; a render that is one of them or runs under one is not listed twice.
    /// - gateNames: the gate's running jobs by their process's pid → the name the agent gave ("ue-py-Sinew"), so the
    ///   row says which job it is, not "UnrealEditor" or "zsh".
    /// - heavyNames: heavy-run's reservations by heavy-run's pid → its `--name`. The row holding that pid carries the
    ///   name, and My jobs draws no reservation row of its own for it (`unlisted`): T143 (2026-12-18) showed one
    ///   noodlewhy job twice, as "nw-a3_lumi-export" (2.7 GB) under heavy-run and as "heavy-run.sh" (5.3 GB) in renders.
    /// - home: the owner's home folder; Claude Code's hooks live in its `.claude/hooks`.
    /// - last: the rows of the read before. A row that was a render stays one (a pipeline's short ffmpeg steps moved it
    ///   between two sections each time), and a pipeline keeps the command that stood for it.
    /// - pipes: the pipes a command's input and output hold; nil when unreadable.
    /// - underLaunchd: what a process whose parent is launchd is; nil when unknown: its jobs are then left out. Asked
    ///   only for a shell or a program that could be a job.
    /// A paused Blender or Unreal stays listed as a render: it uses no CPU while it waits, and it must keep its row so
    /// the owner can resume it.
    /// One job is one row: what a listed command or render starts is inside its row (T146, T148), up to the gate's
    /// client, render-run's wrapper and a Claude Code session, whose work has rows of its own.
    public static func find(_ rows: [ProcessRow], previous: [Int32: UInt64], interval: TimeInterval, myUID: UInt32,
                            wrapped: Set<Int32> = [], gateNames: [Int32: String] = [:], heavyNames: [Int32: String] = [:],
                            home: String = NSHomeDirectory(), now: Date = Date(), last: [WorkItem] = [],
                            pipes: (Int32) -> PipeEnds? = { _ in nil }, underLaunchd: (JobKey) -> UnderLaunchd? = { _ in nil },
                            cwd: (Int32) -> String?, arguments: (Int32) -> [String]? = { _ in nil }) -> [WorkItem] {
        func cpu(_ r: ProcessRow) -> Double? { percent(r, previous: previous, interval: interval, now: now) }
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        // Read once per process per read: five commands under one Node agent ask for its arguments five times.
        var argsRead: [Int32: [String]?] = [:]
        func args(_ pid: Int32) -> [String]? {
            if let a = argsRead[pid] { return a }
            let a = arguments(pid)
            argsRead[pid] = a
            return a
        }
        var folders: [Int32: String?] = [:]
        func folder(_ session: Int32) -> String? {
            if let f = folders[session] { return f }
            let f = cwd(session)
            folders[session] = f
            return f
        }
        /// `isClaudeCode`, and the CLI npm installs, which runs as `node …/@anthropic-ai/claude-code/cli.js`.
        func isClaude(_ r: ProcessRow) -> Bool {
            if isClaudeCode(r.path) { return true }
            guard ["node", "bun"].contains(Self.exe(r.path)), let script = args(r.pid)?.dropFirst().first(where: { !$0.hasPrefix("-") })
            else { return false }
            return script.contains("/@anthropic-ai/claude-code/") || script.hasSuffix("/bin/claude")
        }
        func project(_ session: Int32) -> String { folder(session).map { ($0 as NSString).lastPathComponent } ?? "" }
        /// "Claude Code · noodlewhy" when a session started it, "Terminal" when a terminal tab did, otherwise the nearest
        /// program that started it ("Antigravity", "Cursor", a CLI agent's name), "" when nothing but launchd and
        /// macOS's own programs is above it; and the session's pid when a Claude Code session did.
        /// - byApp: the text names another app or agent, or tmux or screen (`WorkItem.byAppOrAgent`).
        /// - leftBehind: only shells are above it, up to one launchd did not start (`WorkItem.isLeftBehind`).
        func origin(_ r: ProcessRow) -> (text: String, session: Int32?, byApp: Bool, leftBehind: Bool) {
            var cur = byPID[r.ppid]
            var top = r, onlyShells = true
            // The nearest app wins over a bare program between it and the command (Cursor → zsh → npm → sh → vite
            // is Cursor's); a bare program names it only when no app is above.
            var app: String?, program: String?
            for _ in 0..<12 {  // bounded: a pid loop or a very deep tree never hangs the page
                guard let c = cur else { break }
                if isClaude(c) {
                    // The session row is the outermost Claude Code process (one started inside a session is not a row).
                    let session = outermostClaude(from: c)
                    let p = project(session.pid)
                    return (p.isEmpty ? "Claude Code" : "Claude Code · " + p, session.pid, false, false)  // not words: a product's name
                }
                if let a = Grouper.outerApp(of: c.path), terminalApps.contains(Grouper.displayName(of: a)) { return ("Terminal", nil, false, false) }  // not words: an app's name
                if let m = Self.multiplexer(Self.exe(c.path)) { return (m, nil, true, false) }
                if c.pid > 1, !isShell(c) {
                    if app == nil, let s = Self.starter(c, arguments: args) {
                        if s.inApp { app = s.name } else if program == nil { program = s.name }
                    }
                    if !Self.isRelay(c.path) { onlyShells = false }
                }
                if c.pid > 1 { top = c }
                cur = byPID[c.ppid]
            }
            if let text = app ?? program { return (text, nil, true, false) }
            return ("", nil, false, onlyShells && (top.pid == r.pid ? isLeftAlone(r) : launchdSays(top).map { $0 != .launchdJob } ?? false))
        }
        /// A shell, or one of Claude Code's hooks acting as one.
        func isShell(_ r: ProcessRow) -> Bool { Self.isShell(Self.exe(r.path)) || isHookWrapper(r) }
        func launchdSays(_ r: ProcessRow) -> UnderLaunchd? {
            // Root's `login` outlives the screen or tab that ran it; launchd starts none itself, and its start is unread.
            if r.ppid == 1, r.path == "/usr/bin/login" { return .leftBehind }
            return r.ppid == 1 && r.uid == myUID ? underLaunchd(JobKey(r)) : nil
        }
        /// A job whose shell ended, so launchd is its parent now. Programs that live there by themselves are none: what
        /// launchd started, an app's helpers, and a compiled program that made itself a service (`UnderLaunchd.detached`;
        /// an interpreter or a render that leads its own session was started detached by an agent).
        func isLeftAlone(_ r: ProcessRow) -> Bool {
            guard r.ppid == 1, r.uid == myUID, r.path.hasPrefix("/"), !isShell(r) else { return false }
            let exe = Self.exe(r.path), render = isEditor(r) || exe.lowercased() == "ffmpeg"
            let app = Grouper.outerApp(of: r.path).map(Grouper.displayName(of:))
            let toolOrOwn = app == nil || app == "Python" || r.path.contains(".app/Contents/Developer/")  // not words: an app's name
            guard render || (toolOrOwn && !Self.systemPrefixes.contains { r.path.hasPrefix($0) }) else { return false }
            switch launchdSays(r) {
            case .leftBehind: return true
            case .detached: return render || isInterpreter(exe)
            case .launchdJob, nil: return false
            }
        }
        func wrapper(of r: ProcessRow) -> Int32? {
            guard !wrapped.isEmpty else { return nil }
            var cur: ProcessRow? = r
            for _ in 0..<12 {
                guard let c = cur else { return nil }
                if wrapped.contains(c.pid) { return c.pid }
                cur = byPID[c.ppid]
            }
            return nil
        }
        func isWrapped(_ r: ProcessRow) -> Bool { wrapper(of: r) != nil }

        var children: [Int32: [ProcessRow]] = [:]
        for r in rows where r.pid != r.ppid { children[r.ppid, default: []].append(r) }
        // Read once: the walks below ask about every ancestor of every process.
        let relayPIDs = Set(rows.filter { relays.contains(Self.exe($0.path)) }.map(\.pid))
        func isRelay(_ r: ProcessRow) -> Bool { relayPIDs.contains(r.pid) }
        /// The process a gate client started: the job's root, whether or not the gate's state has its pid yet.
        func isGateRoot(_ r: ProcessRow) -> Bool { !isRelay(r) && relayPIDs.contains(r.ppid) && r.path != openHelper }
        /// Somewhere inside a gate job's tree, below its root (the nearest root: a gate job started inside another
        /// is a root itself, checked first).
        func isUnderGate(_ r: ProcessRow) -> Bool {
            // No client, no gate job: the walk is skipped for each of the Mac's thousand processes (T145).
            guard !relayPIDs.isEmpty else { return false }
            var cur = byPID[r.ppid]
            for _ in 0..<12 {
                guard let c = cur else { return false }
                if isGateRoot(c) { return true }
                cur = byPID[c.ppid]
            }
            return false
        }
        func outermostClaude(from c: ProcessRow) -> ProcessRow {
            var found = c, cur = byPID[c.ppid]
            for _ in 0..<12 {
                guard let p = cur else { break }
                if isClaude(p) { found = p }
                cur = byPID[p.ppid]
            }
            return found
        }
        func hasClaudeAncestor(_ r: ProcessRow) -> Bool {
            var cur = byPID[r.ppid]
            for _ in 0..<12 {
                guard let c = cur else { return false }
                if isClaude(c) { return true }
                cur = byPID[c.ppid]
            }
            return false
        }
        /// A Claude Code process with a row of its own: one under another is that session's helper.
        func isSession(_ r: ProcessRow) -> Bool { isClaude(r) && !hasClaudeAncestor(r) }
        let renderedLast = Set(last.filter { $0.kind == .render && !$0.isBetweenRenders }.map(\.key))
        let lastKinds = Dictionary(last.map { ($0.key, $0.kind) }, uniquingKeysWith: { a, _ in a })
        /// Blender or Unreal, whatever its app bundle is called ("Blender 4.5.app").
        func isEditor(_ r: ProcessRow) -> Bool {
            let low = Self.exe(r.path).lowercased()
            return low == "blender" || low.hasPrefix("unrealeditor")
        }
        func isRender(_ r: ProcessRow) -> Bool {
            // ffmpeg is a render at any CPU, once it has lasted as long as a command must (T144: a script's short
            // ffmpeg calls, each 0 s old, were render rows and told the gate a render ran).
            if Self.exe(r.path).lowercased() == "ffmpeg" {
                return r.isStopped || (r.started.map { now.timeIntervalSince($0) >= minCommandAge } ?? true)
            }
            guard isEditor(r) else { return false }
            if r.isStopped { return true }
            // CPU not known on this read: what it was on the one before.
            return cpu(r).map { $0 >= busyPercent } ?? renderedLast.contains(JobKey(r))
        }
        /// Started to work without a window (`blender -b`, an Unreal commandlet or `-game` render); unread arguments are
        /// a window: it is then left to the owner.
        func isHeadless(_ r: ProcessRow) -> Bool {
            if Self.exe(r.path).lowercased().hasSuffix("-cmd") { return true }
            return args(r.pid)?.dropFirst().contains { a in
                let low = a.lowercased()
                return low == "-b" || low == "--background" || low == "-game" || low == "-renderoffscreen" || low.hasPrefix("-run=")
            } ?? false
        }
        /// The root and everything under it that Pause and Stop reach on that row (bounded) — the same cut as
        /// `ProcessTree.members`: a client's subtree is another gate job, a render-run wrapper, a Claude Code session and
        /// any other listed job have rows of their own. A session inside a gate job has none: it is the job's.
        func tree(_ root: ProcessRow) -> [ProcessRow] {
            var out = [root], queue = [root.pid], seen: Set<Int32> = [root.pid]
            while let pid = queue.popLast(), out.count < 500 {
                for c in children[pid] ?? [] where seen.insert(c.pid).inserted && c.uid == myUID && !isRelay(c)
                    && !wrapped.contains(c.pid) && !jobs.contains(c.pid)
                    && !(isSession(c) && !isUnderGate(c)) {
                    out.append(c)
                    queue.append(c.pid)
                }
            }
            return out
        }
        /// Claude Code's hooks that wrap a session's command (`bg_guard.py` gives it a deadline): machinery, not a job,
        /// so never a row, and the command under one is listed as a shell's (T143: listed as "Python" with Pause and
        /// Start an order; T144: one whose bash had exec'd `python -m http.server` stood for that server as "bg_guard").
        /// heavy-run's Python, once it holds a reservation, is its job's row and named by it. Only the home
        /// `.claude/hooks`: a project's `.claude/worktrees` holds real jobs' scripts.
        func isHookWrapper(_ r: ProcessRow) -> Bool {
            heavyNames[r.pid] == nil && isInterpreter(Self.exe(r.path))
                && args(r.pid)?.contains(where: { $0.hasPrefix(home + "/.claude/hooks/") }) == true
        }

        /// A command: started by a shell (or a hook acting as one), or left alone when its shell ended, lasting
        /// `minCommandAge`, started by someone the page can name or left behind by them; not Claude Code nor the Claude app, which have rows of their own kind, nor Steinra itself.
        var commandRead: [Int32: Bool] = [:]
        func isCommand(_ r: ProcessRow) -> Bool {
            if let known = commandRead[r.pid] { return known }
            let exe = Self.exe(r.path)
            // An interpreter with nothing to run is a prompt he types into, like vim.
            let isPrompt = isInterpreter(exe) && args(r.pid)?.count == 1
            let found = !isShell(r) && !waits.contains(exe) && !Self.isInteractive(exe) && !isPrompt && (r.started.map { now.timeIntervalSince($0) >= minCommandAge } ?? true)
                && (byPID[r.ppid].map(isShell) ?? false || isLeftAlone(r)) && !isClaude(r)
                && !(Grouper.outerApp(of: r.path).map { $0.hasSuffix("/Claude.app") || Grouper.displayName(of: $0) == ThisApp.name } ?? false)
                && { let from = origin(r); return !from.text.isEmpty || from.leftBehind }()
            commandRead[r.pid] = found
            return found
        }
        /// The outermost listed job a render or command runs under: its row is the job. T146 (2026-12-18):
        /// youtube-history's `drift_preview` script and the ffmpeg it started were two jobs, and Pause on the script left
        /// ffmpeg running; T148: so were `npm` and the `vite` under it, and Unreal and the ffmpeg it started. The walk
        /// stops at a Claude Code session and at the gate's client, whose jobs have rows of their own. An editor is a
        /// render's host even while it is idle, or the render's row would end when the editor got busy.
        func host(of job: ProcessRow) -> ProcessRow? {
            let ofRender = isRender(job)
            var cur = byPID[job.ppid], found: ProcessRow?
            for _ in 0..<12 {
                guard let c = cur, c.pid > 1, c.uid == myUID, !isRelay(c), !isSession(c) else { break }
                if isCommand(c) || (ofRender && isEditor(c)) { found = c }
                cur = byPID[c.ppid]
            }
            return found
        }
        var jobs: Set<Int32> = []
        for r in rows where r.uid == myUID && !isRelay(r) && (isRender(r) || isCommand(r))
            && !isGateRoot(r) && !isUnderGate(r) && !isWrapped(r) {
            jobs.insert(host(of: r)?.pid ?? r.pid)
        }

        var items: [WorkItem] = []
        // Commands by the shell that started them and their process group: a pipeline's commands share both (T144).
        // An unread group folds nothing.
        var byShell: [PipelineKey: [(row: ProcessRow, item: WorkItem)]] = [:]
        var claudeApp: WorkItem?
        for r in rows where r.uid == myUID {
            let exe = Self.exe(r.path)
            let app = Grouper.outerApp(of: r.path)
            let appName = app.map { Grouper.displayName(of: $0) }
            if isRelay(r) {
                continue
            } else if isGateRoot(r) {
                // One row per gate job, for the process the gate started; its tree's CPU and memory, and "render" when
                // a render runs anywhere in it (heavy-run's Python → Blender). When the gate started render-run itself,
                // render-run's row is the job's; a gate job merely under a render-run keeps its own row, since
                // render-run's Pause stops at the client.
                if wrapped.contains(r.pid) { continue }
                let members = tree(r)
                let readings = members.compactMap(cpu)
                let from = origin(r)
                // heavy-run's own name first: a client older than T143 sent "heavy-run.sh" as the gate's name.
                let heavy = members.lazy.compactMap { heavyNames[$0.pid] }.first
                items.append(WorkItem(kind: members.contains(where: isRender) ? .render : .command,
                                      name: heavy ?? gateNames[r.pid] ?? Self.gateJobName(args(r.ppid)) ?? appName ?? exe, detail: from.text,
                                      cpuPercent: readings.isEmpty ? nil : readings.reduce(0, +),
                                      bytes: members.reduce(0) { $0 + $1.footprint }, started: r.started, pid: r.pid,
                                      session: from.session, viaGate: true, treePIDs: members.map(\.pid),
                                      wrapper: wrapper(of: r), isLeftBehind: from.leftBehind))
            } else if isUnderGate(r) {
                continue
            } else if isClaude(r) {
                // A Claude Code process under another one is that session's helper, not a session of its own.
                if hasClaudeAncestor(r) { continue }
                items.append(WorkItem(kind: .claudeSession, name: "Claude Code", detail: project(r.pid), cpuPercent: cpu(r),  // not words: a product's name
                                      bytes: r.footprint, started: r.started, pid: r.pid, folder: folder(r.pid)))
            } else if let app, app.hasSuffix("/Claude.app") {
                // One row for the desktop app and its helpers; the main process gives the pid and the start time.
                var row = claudeApp ?? WorkItem(kind: .claudeApp, name: "Claude", detail: "", cpuPercent: nil,
                                                bytes: 0, started: nil, pid: r.pid)
                row.bytes += r.footprint
                if let c = cpu(r) { row.cpuPercent = (row.cpuPercent ?? 0) + c }
                if r.path.hasSuffix("/Claude.app/Contents/MacOS/Claude") { row.pid = r.pid; row.started = r.started }
                claudeApp = row
            } else if jobs.contains(r.pid) {
                // One row for what a shell started, or for a render — with everything it started in turn. A command
                // younger than `minCommandAge` is a session's quick `grep` or `sleep`, gone before the next read; listing
                // it would make the page flicker.
                let members = tree(r), readings = members.compactMap(cpu), renders = members.contains(where: isRender)
                let from = origin(r), window = isEditor(r) && !isHeadless(r)
                // An interpreter's row is named by its script, as its starter is ("trigger_finger", not "Python").
                let script = isInterpreter(exe) ? scriptName(args(r.pid), runner: runners.contains(exe.lowercased())) : nil
                let item = WorkItem(kind: renders ? .render : .command,
                                    name: members.lazy.compactMap { heavyNames[$0.pid] }.first ?? script ?? (isEditor(r) ? appName : nil) ?? exe, detail: from.text,
                                    cpuPercent: readings.isEmpty ? nil : readings.reduce(0, +),
                                    bytes: members.reduce(0) { $0 + $1.footprint }, started: r.started, pid: r.pid,
                                    session: from.session, treePIDs: members.map(\.pid),
                                    byAppOrAgent: from.byApp || (from.session == nil && Self.agents.contains(script ?? exe)),
                                    isOwnersEditor: window && from.text.isEmpty && !from.leftBehind, isOpenEditor: window && !renders,
                                    isLeftBehind: from.leftBehind)
                // Only what a shell started can be one end of its pipeline.
                if byPID[r.ppid].map(isShell) ?? false { byShell[PipelineKey(r), default: []].append((r, item)) } else { items.append(item) }
            }
        }
        for line in Self.joinedByPipe(byShell.values.map { $0 }, pipes: pipes) {
            // `bash run.sh | tail -1`: the script is a shell, never a row, and its tail is no job: paused by the order, it
            // would have stalled the script.
            // One that works (`bash gen.sh | sort`) is listed like any command.
            if !line.commands.allSatisfy({ Self.filters.contains(Self.exe($0.row.path)) && line.ends[$0.row.pid]?.input != nil
                && ($0.item.cpuPercent ?? 0) < 10 && $0.item.bytes < 100 << 20 }) {
                items.append(Self.onePipelineRow(line.commands, heavy: heavyNames, last: lastKinds))
            }
        }
        if let claudeApp { items.append(claudeApp) }
        let stopped = Set(rows.filter(\.isStopped).map(\.pid))
        for i in items.indices where stopped.contains(items[i].pid) { items[i].isPaused = true }
        for i in items.indices { items[i].wokenBy = Self.wokenBy(items[i].pid, in: byPID) }
        for i in items.indices where items[i].kind == .command && lastKinds[items[i].key] == .render {
            items[i].kind = .render
            items[i].isBetweenRenders = true
        }
        return items.sorted { a, b in
            if a.kind != b.kind { return a.kind < b.kind }
            let ca = a.cpuPercent ?? -1, cb = b.cpuPercent ?? -1
            return ca != cb ? ca > cb : a.pid < b.pid
        }
    }

    struct PipelineKey: Hashable {
        var shell: Int32, group: Int32
        init(_ r: ProcessRow) { shell = r.ppid; group = r.pgid == 0 ? -r.pid : r.pgid }
    }

    /// The commands of one shell and process group, parted into pipelines: `a | b` is one job, `a & b` in a script two
    /// (T148); both look the same by shell and group. Two whose pipes could not be read stay together.
    static func pipelines(_ commands: [(row: ProcessRow, item: WorkItem)],
                          ends: [Int32: PipeEnds]) -> [[(row: ProcessRow, item: WorkItem)]] {
        func joined(_ a: Int32, _ b: Int32) -> Bool {
            guard let a = ends[a], let b = ends[b] else { return true }
            return (a.output != nil && a.output == b.input) || (b.output != nil && b.output == a.input)
        }
        var parts: [[(row: ProcessRow, item: WorkItem)]] = []
        for c in commands {
            let joins = parts.indices.filter { i in parts[i].contains { joined($0.row.pid, c.row.pid) } }
            let one = joins.flatMap { parts[$0] } + [c]
            for i in joins.reversed() { parts.remove(at: i) }
            parts.append(one)
        }
        return parts
    }

    /// The pipelines of every shell, two of them one when a pipe runs between them: `timeout 600 python3 gen.py | ffmpeg …` has
    /// its ends under two parents and was two jobs, and the order could hold the reader while its #1 waited on the full pipe
    /// for ever (2026-12-20).
    static func joinedByPipe(_ shells: [[(row: ProcessRow, item: WorkItem)]], pipes: (Int32) -> PipeEnds?)
        -> [(commands: [(row: ProcessRow, item: WorkItem)], ends: [Int32: PipeEnds])] {
        var out: [(commands: [(row: ProcessRow, item: WorkItem)], ends: [Int32: PipeEnds])] = []
        for group in shells {
            let ends = Dictionary(group.compactMap { c in pipes(c.row.pid).map { (c.row.pid, $0) } }, uniquingKeysWith: { a, _ in a })
            for line in pipelines(group, ends: ends) {
                var commands = line, known = ends
                // Only pipes that were read join two shells' commands; unread ones say nothing.
                func meet(_ a: [Int32: PipeEnds], _ b: [Int32: PipeEnds]) -> Bool {
                    let written = Set(a.values.compactMap(\.output)), read = Set(a.values.compactMap(\.input))
                    return b.values.contains { ($0.input.map(written.contains) ?? false) || ($0.output.map(read.contains) ?? false) }
                }
                known = known.filter { e in commands.contains { $0.row.pid == e.key } }
                for i in out.indices.reversed() where meet(out[i].ends, known) {
                    commands = out[i].commands + commands
                    known.merge(out[i].ends) { a, _ in a }
                    out.remove(at: i)
                }
                out.append((commands, known))
            }
        }
        return out
    }

    /// One row for a pipeline: the command that stood for it on the read before (its pid is the job's identity: the
    /// order, a pause and a confirmation hold on to it), else heavy-run's own process, else the one that has used the
    /// most CPU time (`x.py` in `python x.py | tail -15`; the earliest on a tie). It carries the pipeline's memory and
    /// CPU and its other pids. T144: `| tail`, `| cut`, `| grep` were jobs of their own with Pause and Start an order ("Jobs running 3" over 2).
    static func onePipelineRow(_ commands: [(row: ProcessRow, item: WorkItem)], heavy: [Int32: String] = [:],
                               last: [JobKey: WorkItem.Kind] = [:]) -> WorkItem {
        let lead = commands.first { last[$0.item.key] != nil } ?? commands.first { heavy[$0.row.pid] != nil } ?? commands.max { a, b in
            a.row.cpuNanos != b.row.cpuNanos ? a.row.cpuNanos < b.row.cpuNanos : a.row.pid > b.row.pid
        }!
        var item = lead.item
        guard commands.count > 1 else { return item }
        // A pipeline holding a render is a render job.
        if commands.contains(where: { $0.item.kind == .render }) { item.kind = .render; item.isOpenEditor = false }
        let others = commands.filter { $0.row.pid != lead.row.pid }
        item.pipeline = others.map(\.row.pid).sorted()
        item.treePIDs += others.flatMap(\.item.treePIDs)
        item.bytes = commands.reduce(0) { $0 + $1.item.bytes }
        let readings = commands.compactMap(\.item.cpuPercent)
        item.cpuPercent = readings.isEmpty ? nil : readings.reduce(0, +)
        return item
    }

    /// The heavy-run reservations no row of the process list holds (by its pid or inside a gate job's tree): only these
    /// get My jobs' "Running under heavy-run" row; the others are shown once, on the row that carries their name
    /// (`find`'s heavyNames), with its Pause and Stop and the memory the page uses everywhere else.
    public static func unlisted(_ reservations: [Reservation], work: [WorkItem]) -> [Reservation] {
        let held = Set(work.flatMap { [$0.pid] + $0.treePIDs + $0.pipeline })
        return reservations.filter { !held.contains($0.pid) }
    }

    /// The Claude Code CLI: ".../claude-code/<version>/<hash>/claude.app/Contents/MacOS/claude" inside the desktop app's
    /// support folder (measured 2026-11-14), or a plain `claude` binary from the installer. Not the desktop app's own
    /// processes, which live in ".../Claude.app".
    static func isClaudeCode(_ path: String) -> Bool {
        guard !(Grouper.outerApp(of: path)?.hasSuffix("/Claude.app") ?? false) else { return false }
        // The installer's CLI runs as `~/.local/share/claude/versions/2.1.325` (`~/.local/bin/claude` links to it,
        // measured 2026-11-17): a session started from a terminal was not recognised by its name.
        return exe(path) == "claude" || path.contains("/.local/share/claude/versions/")
    }

    static func exe(_ path: String) -> String { String(path.lastPathPart) }

    /// Where macOS keeps its own programs: a shell one of them starts is the system's housekeeping, not a job.
    static let applePrefixes = ["/System/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/bin/", "/sbin/", "/Library/Apple/"]

    /// Programs of macOS that are never a job left alone; `/usr/bin` and `/bin` hold tools an agent runs (rsync, make).
    static let systemPrefixes = ["/System/", "/usr/sbin/", "/usr/libexec/", "/sbin/", "/Library/Apple/", "/Library/Developer/PrivateFrameworks/"]

    /// The name a command's starter is shown by, when no Claude Code session or terminal is above it (owner,
    /// 2026-11-17: "every AI agent will reach this and be seen from here" — Antigravity, Cursor, VS Code,
    /// a CLI agent such as Hermes run by launchd): the outermost app's name, or the program's own name. nil for a
    /// shell, the gate's client (its job is the gate's row), launchd, macOS's own programs and Steinra itself (its
    /// helpers are not the owner's work).
    /// - inApp: the name is an app's (preferred over a bare program's).
    static func starter(_ p: ProcessRow, arguments: (Int32) -> [String]?) -> (name: String, inApp: Bool)? {
        let name = exe(p.path)
        // "pid 4711" is a path that could not be read: no name to show.
        guard p.pid > 1, p.path.hasPrefix("/"), !isShell(name), !relays.contains(name) else { return nil }
        let app = Grouper.outerApp(of: p.path)
        // The Claude desktop app's own helpers (a bundled node included) stay in its row; Steinra's are not the
        // owner's work.
        if let app, app.hasSuffix("/Claude.app") || Grouper.displayName(of: app) == ThisApp.name { return nil }
        // An agent written in Python or Node is named by its script ("hermes", not "Python") — also on Apple's own
        // interpreter, as long as the script is not macOS's. An interpreter is never "the app" (Homebrew's Python
        // lives in a Python.app): with no script it is a bare program, so the app above it wins.
        if isInterpreter(name) {
            if let script = scriptName(arguments(p.pid), runner: runners.contains(name.lowercased())) { return (script, false) }
            return isApples(p.path) ? nil : (name, false)
        }
        guard !isApples(p.path) else { return nil }
        guard let app else { return (name, false) }
        return (Grouper.displayName(of: app), true)
    }

    /// macOS's programs, and Xcode's and the Command Line Tools' (`/usr/bin/git` runs from inside Xcode.app).
    static func isApples(_ path: String) -> Bool {
        applePrefixes.contains(where: { path.hasPrefix($0) }) || path.contains(".app/Contents/Developer/")
            || path.hasPrefix("/Library/Developer/CommandLineTools/")
    }

    static let interpreters = ["python", "node", "ruby", "perl", "bun", "deno", "uv"]
    /// "python3", "python3.12", "node" — not "nodemon" or "pythonista".
    static func isInterpreter(_ name: String) -> Bool {
        let n = name.lowercased()
        return interpreters.contains { n.hasPrefix($0) && n.dropFirst($0.count).allSatisfy { $0.isNumber || $0 == "." } }
    }

    /// Interpreters whose first word is a subcommand (`uv run agent.py`, `bun run dev`, `deno run -A main.ts`).
    static let runners: Set<String> = ["uv", "bun", "deno"]
    static let runnerWords: Set<String> = ["run", "x", "tool", "task", "exec"]

    /// Which flags take the next word as their value, and which run code given inline, differ by interpreter: Python's
    /// `-I` is isolated mode, Ruby's takes a folder; `-p` is inline code for Node and Perl but a version for uv (Fable
    /// review, 2026-11-17: shared lists named `python3 -I agent.py` by its argument).
    struct Flags { var value: Set<String>; var inline: Set<String> }
    static func flags(for interpreter: String) -> Flags {
        let n = interpreter.lowercased()
        if n.hasPrefix("python") { return Flags(value: ["-W", "-X", "--check-hash-based-pycs"], inline: ["-c", "-"]) }
        if n.hasPrefix("node") {
            return Flags(value: ["-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions"],
                         inline: ["-e", "-p", "--eval", "--print", "-"])
        }
        if n.hasPrefix("ruby") { return Flags(value: ["-I", "-r", "-C", "-E"], inline: ["-e", "-"]) }
        if n.hasPrefix("perl") { return Flags(value: [], inline: ["-e", "-E", "-"]) }
        // uv, bun, deno
        return Flags(value: ["--with", "--python", "-p", "--project", "--directory", "--from", "--with-requirements", "--cwd",
                             "--config", "-c"], inline: ["-e", "--eval"])
    }
    /// File and folder names that say nothing on their own: `…/gemini-cli/dist/index.js` is "gemini-cli".
    static let genericFiles: Set<String> = ["index", "main", "__main__", "cli", "run", "app", "server"]
    static let genericFolders: Set<String> = ["dist", "build", "src", "lib", "bin", "out", "scripts", "node_modules"]

    /// The script or module an interpreter runs: `python3 -m hermes` → "hermes", `node /opt/homebrew/bin/gemini` →
    /// "gemini", `uv run agent.py` → "agent", `uv run python agent.py` → "agent"; nil when there is none (inline code,
    /// a REPL) or it is macOS's own.
    static func scriptName(_ args: [String]?, runner: Bool = false) -> String? {
        guard let args, args.count > 1 else { return nil }
        var flags = flags(for: exe(args[0]))
        var isRunner = runner
        var i = 1
        while i < args.count {
            let a = args[i]
            if flags.inline.contains(a) { return nil }
            if a == "-m", !isRunner { return i + 1 < args.count ? args[i + 1].split(separator: ".").first.map(String.init) : nil }
            if flags.value.contains(a) { i += 2; continue }
            if a.hasPrefix("-") { i += 1; continue }
            if isRunner, runnerWords.contains(a) { i += 1; continue }
            // A runner handing over to an interpreter: its flags from here on.
            if isRunner, isInterpreter(exe(a)) {
                flags = Self.flags(for: exe(a))
                isRunner = runners.contains(exe(a).lowercased())
                i += 1
                continue
            }
            guard !isApples(a) else { return nil }
            return label(ofScript: a)
        }
        return nil
    }

    /// A script's name without its extension; for a generic file name, the nearest folder that says something.
    static func label(ofScript path: String) -> String? {
        var parts = path.split(separator: "/").map(String.init)
        guard let file = parts.popLast() else { return nil }
        // npm runs as `node …/npm/bin/npm-cli.js`: "npm", not "npm-cli".
        var stem = (file as NSString).deletingPathExtension
        if stem.hasSuffix("-cli"), stem.count > 4 { stem = String(stem.dropLast(4)) }
        guard genericFiles.contains(stem) else { return stem.isEmpty ? nil : stem }
        while let folder = parts.popLast() {
            if !genericFolders.contains(folder), folder != ".", folder != ".." { return folder }
        }
        return stem
    }
}
