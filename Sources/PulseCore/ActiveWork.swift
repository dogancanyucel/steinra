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
    /// A gate job's whole tree (its root first): heavy-run's Python may sit below a `zsh -lc` root, and the tiles count
    /// that reservation as this row. Empty for every other row.
    public var treePIDs: [Int32] = []
    /// A command listed because an app or an agent other than Claude Code or a terminal started it (Antigravity,
    /// Cursor, a CLI agent). Its Pause, Stop and order buttons work, but it joins an order and is eased off under red
    /// memory pressure only once the owner adds it: such an app also starts long-lived helpers (a language server)
    /// that must not take a render's place (Fable review, 2026-11-17).
    public var byAppOrAgent = false
    /// A gate row keeps its identity whatever its kind (`ActiveWork.keepGateRenders` keeps the kind itself from flipping).
    public var id: String { viaGate ? "gate-\(pid)" : "\(kind.rawValue)-\(pid)" }
    public var key: JobKey { JobKey(pid: pid, started: started) }
    /// Whether this row takes the run order's buttons and joins an order by itself.
    public var joinsOrder: Bool { kind.joinsOrder && !viaGate }
}

public enum ActiveWork {
    /// Below this a Blender or Unreal editor is only open, not rendering; a render keeps several cores busy.
    public static let busyPercent = 50.0

    /// Whether a render runs and is not paused — a render row (a gate job's or one nobody queued, like a session's
    /// `ue.sh … render`) or one of render-run's renders, which `find` leaves out of the rows. The gate holds a GPU job
    /// to its stricter limit beside one (T37, `Gate.gpuLimit`).
    /// - renderRunPIDs: render-run's live renders. - paused: whether a pid is held (Steinra's pause or anyone's SIGSTOP).
    /// - waiting: processes that only wait at the gate (`waitingAtGate`): a render among them renders nothing yet.
    public static func renderRunning(_ items: [WorkItem], renderRunPIDs: [Int32], waiting: Set<Int32> = [],
                                     paused: (Int32) -> Bool) -> Bool {
        items.contains { $0.kind == .render && !$0.isPaused && !paused($0.pid) && !waiting.contains($0.pid) }
            || renderRunPIDs.contains { !paused($0) && !waiting.contains($0) }
    }

    /// The ancestors of every gate client still waiting for its grant — a `steinra` process with no child but the
    /// `open` helper (once granted, the job it starts is its child). A render-run render wrapped around `ue.sh … render`,
    /// which calls `steinra run`, is marked running by render-run while its render waits: counted as "a render runs",
    /// it held its own job to the 50 % beside-a-render limit for 45 min while only Chrome and WindowServer used the GPU
    /// (Noodlewhy, 2026-11-28). Read from the process list, so it holds from the first read.
    public static func waitingAtGate(_ rows: [ProcessRow]) -> Set<Int32> {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let parents = Set(rows.filter { $0.path != openHelper }.map(\.ppid))
        var out = Set<Int32>()
        for client in rows where isRelay(client.path) && !parents.contains(client.pid) {
            var cur = byPID[client.ppid]
            for _ in 0..<12 {  // bounded, like every walk up the tree
                guard let c = cur, c.pid > 1 else { break }
                out.insert(c.pid)
                cur = byPID[c.ppid]
            }
        }
        return out
    }
    /// Two refreshes of My jobs (every 5 s): a command seen this long is running in the background, not a quick check.
    public static let minCommandAge: TimeInterval = 10
    static let terminalApps: Set<String> = ["Terminal", "iTerm", "iTerm2", "Ghostty", "WezTerm", "kitty", "Alacritty", "Warp"]
    static let shells: Set<String> = ["zsh", "bash", "sh", "dash", "fish", "login", "tmux", "screen", "env", "nohup", "caffeinate"]
    /// The gate's client (`steinra run`, `steinra mcp`). It is never a row: while it waits for a grant it runs nothing
    /// (the gate's waiting list shows the job). Once granted, the process it started is the job's one row, whatever
    /// that process is — the MCP server starts `/bin/zsh -lc <command>`, heavy-run's own Python runs the render under
    /// it — and nothing deeper in that tree gets a row of its own. Measured 2026-11-17: two waiting clients were listed
    /// as running commands with Pause and "Start an order"; a client paused there freezes when its grant comes, and the
    /// gate keeps its memory reserved for nothing.
    static let relays: Set<String> = ["steinra"]

    /// The rows the run order may take by itself and the conductor may ease off: those that take the order's buttons,
    /// except a command another app or agent started that the owner has not put in the order (`byAppOrAgent`).
    public static func autoManaged(_ work: [WorkItem], inOrder: (JobKey) -> Bool) -> [WorkItem] {
        work.filter { $0.joinsOrder && (!$0.byAppOrAgent || inOrder($0.key)) }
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

    /// A gate job that has shown a render stays a render while it lives: a pipeline that runs ffmpeg for a few seconds
    /// would otherwise move between the page's render and command sections each time, dropping an open Stop
    /// confirmation. - rendered: the gate jobs seen as renders before; returns the set to keep for the next read.
    public static func keepGateRenders(_ items: [WorkItem], rendered: Set<JobKey>) -> (items: [WorkItem], rendered: Set<JobKey>) {
        let gate = items.filter(\.viaGate)
        let now = rendered.intersection(gate.map(\.key)).union(gate.filter { $0.kind == .render }.map(\.key))
        return (items.map { w in
            guard w.viaGate, w.kind == .command, now.contains(w.key) else { return w }
            var r = w
            r.kind = .render
            return r
        }, now)
    }

    /// - rows: every process, the owner's and root's (a Terminal tab's shell hangs under a root `login`); only the
    ///   owner's are listed.
    /// - previous: each pid's `cpuNanos` at the last read, `interval` seconds ago (empty on the first read).
    /// - cwd: a process's working folder; asked only for Claude Code sessions, to name their project.
    /// - wrapped: pids render-run.sh already shows; a render that is one of them or runs under one is not listed twice.
    /// - gateNames: the gate's running jobs by their process's pid → the name the agent gave ("ue-py-Sinew"), so the
    ///   row says which job it is, not "UnrealEditor" or "zsh".
    /// A paused Blender or Unreal stays listed as a render: it uses no CPU while it waits, and it must keep its row so
    /// the owner can resume it.
    public static func find(_ rows: [ProcessRow], previous: [Int32: UInt64], interval: TimeInterval, myUID: UInt32,
                            wrapped: Set<Int32> = [], gateNames: [Int32: String] = [:], now: Date = Date(),
                            cwd: (Int32) -> String?, arguments: (Int32) -> [String]? = { _ in nil }) -> [WorkItem] {
        func cpu(_ r: ProcessRow) -> Double? {
            guard interval > 0, let before = previous[r.pid], r.cpuNanos >= before else { return nil }
            return Double(r.cpuNanos - before) / (interval * 1e9) * 100
        }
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
        func project(_ session: Int32) -> String { folder(session).map { ($0 as NSString).lastPathComponent } ?? "" }
        /// "Claude Code · noodlewhy" when a session started it, "Terminal" when a terminal tab did, otherwise the nearest
        /// program that started it ("Antigravity", "Cursor", a CLI agent's name), "" when nothing but launchd and
        /// macOS's own programs is above it; and the session's pid when a Claude Code session did.
        /// - byApp: the text names another app or agent (`WorkItem.byAppOrAgent`).
        func origin(_ r: ProcessRow) -> (text: String, session: Int32?, byApp: Bool) {
            var cur = byPID[r.ppid]
            // The nearest app wins over a bare program between it and the command (Cursor → zsh → npm → sh → vite
            // is Cursor's); a bare program names it only when no app is above.
            var app: String?, program: String?
            for _ in 0..<12 {  // bounded: a pid loop or a very deep tree never hangs the page
                guard let c = cur else { break }
                if isClaudeCode(c.path) {
                    // The session row is the outermost Claude Code process (one started inside a session is not a row).
                    let session = outermostClaude(from: c)
                    let p = project(session.pid)
                    return (p.isEmpty ? "Claude Code" : "Claude Code · " + p, session.pid, false)  // not words: a product's name
                }
                if let a = Grouper.outerApp(of: c.path), terminalApps.contains(Grouper.displayName(of: a)) { return ("Terminal", nil, false) }  // not words: an app's name
                if app == nil, let s = Self.starter(c, arguments: args) {
                    if s.inApp { app = s.name } else if program == nil { program = s.name }
                }
                cur = byPID[c.ppid]
            }
            let text = app ?? program
            return (text ?? "", nil, text != nil)
        }
        func isWrapped(_ r: ProcessRow) -> Bool {
            var cur: ProcessRow? = r
            for _ in 0..<12 {
                guard let c = cur else { return false }
                if wrapped.contains(c.pid) { return true }
                cur = byPID[c.ppid]
            }
            return false
        }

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
                if isClaudeCode(p.path) { found = p }
                cur = byPID[p.ppid]
            }
            return found
        }
        func hasClaudeAncestor(_ r: ProcessRow) -> Bool {
            var cur = byPID[r.ppid]
            for _ in 0..<12 {
                guard let c = cur else { return false }
                if isClaudeCode(c.path) { return true }
                cur = byPID[c.ppid]
            }
            return false
        }
        func isRender(_ r: ProcessRow) -> Bool {
            let low = Self.exe(r.path).lowercased()
            let appName = Grouper.outerApp(of: r.path).map { Grouper.displayName(of: $0) }
            return low == "ffmpeg" || ((appName == "Blender" || low.hasPrefix("unrealeditor")) && (r.isStopped || (cpu(r) ?? 0) >= busyPercent))
        }
        /// The root and everything under it that Pause and Stop reach on that row (bounded) — the same cut as
        /// `ProcessTree.members`: a client's subtree is another gate job, a render-run wrapper has its own row.
        func tree(_ root: ProcessRow) -> [ProcessRow] {
            var out = [root], queue = [root.pid], seen: Set<Int32> = [root.pid]
            while let pid = queue.popLast(), out.count < 500 {
                for c in children[pid] ?? [] where seen.insert(c.pid).inserted && c.uid == myUID && !isRelay(c)
                    && !wrapped.contains(c.pid) {
                    out.append(c)
                    queue.append(c.pid)
                }
            }
            return out
        }

        var items: [WorkItem] = []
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
                items.append(WorkItem(kind: members.contains(where: isRender) ? .render : .command,
                                      name: gateNames[r.pid] ?? appName ?? exe, detail: from.text,
                                      cpuPercent: readings.isEmpty ? nil : readings.reduce(0, +),
                                      bytes: members.reduce(0) { $0 + $1.footprint }, started: r.started, pid: r.pid,
                                      session: from.session, viaGate: true, treePIDs: members.map(\.pid)))
            } else if isUnderGate(r) {
                continue
            } else if isClaudeCode(r.path) {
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
            } else if isRender(r) {
                if isWrapped(r) { continue }
                let from = origin(r)
                items.append(WorkItem(kind: .render, name: appName ?? exe, detail: from.text, cpuPercent: cpu(r),
                                      bytes: r.footprint, started: r.started, pid: r.pid, session: from.session))
            } else if !shells.contains(exe), let parent = byPID[r.ppid], shells.contains(Self.exe(parent.path)) {
                // A command a shell started — only that one, not every process under it.
                // A command younger than `minCommandAge` is a session's quick `grep` or `sleep`, gone before the next
                // read; listing it would make the page flicker. Background work lasts longer.
                let from = origin(r)
                if !from.text.isEmpty, r.started.map({ now.timeIntervalSince($0) >= minCommandAge }) ?? true {
                    items.append(WorkItem(kind: .command, name: exe, detail: from.text, cpuPercent: cpu(r), bytes: r.footprint,
                                          started: r.started, pid: r.pid, session: from.session, byAppOrAgent: from.byApp))
                }
            }
        }
        if let claudeApp { items.append(claudeApp) }
        let stopped = Set(rows.filter(\.isStopped).map(\.pid))
        for i in items.indices where stopped.contains(items[i].pid) { items[i].isPaused = true }
        return items.sorted { a, b in
            if a.kind != b.kind { return a.kind < b.kind }
            let ca = a.cpuPercent ?? -1, cb = b.cpuPercent ?? -1
            return ca != cb ? ca > cb : a.pid < b.pid
        }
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

    /// The name a command's starter is shown by, when no Claude Code session or terminal is above it (owner,
    /// 2026-11-17: "every AI agent will reach this and be seen from here" — Antigravity, Cursor, VS Code,
    /// a CLI agent such as Hermes run by launchd): the outermost app's name, or the program's own name. nil for a
    /// shell, the gate's client (its job is the gate's row), launchd, macOS's own programs and Steinra itself (its
    /// helpers are not the owner's work).
    /// - inApp: the name is an app's (preferred over a bare program's).
    static func starter(_ p: ProcessRow, arguments: (Int32) -> [String]?) -> (name: String, inApp: Bool)? {
        let name = exe(p.path)
        // "pid 4711" is a path that could not be read: no name to show.
        guard p.pid > 1, p.path.hasPrefix("/"), !shells.contains(name), !relays.contains(name) else { return nil }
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
