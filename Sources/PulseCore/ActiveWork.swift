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
    /// Where it runs: "steinra-agent" for a session, the name its owner gave the chat ("Macos Optimization", its folder, without one);
    /// "Claude Code · Noodlewhy" or "Terminal" for a command or render; for one nobody above it can name, the session that works in its
    /// folder, or its project (T210); "" when unknown.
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
    /// Whose card a command or render stands on (T226): its session's, or the one its folder tells once nobody stands above it. nil when a
    /// terminal or another app started it, or nobody can say.
    public var owner: JobOwner? = nil
    /// `owner` is told by who stands above it or by the job itself, not guessed by its folder. Asked on the Mac alone.
    public var isOwnerSure = false
    /// Started by the gate (`steinra run` or the MCP `run_job`, T27): the gate already queues it by GPU and memory, so
    /// it never joins the run order as well — two queues would pause each other's jobs.
    public var viaGate = false
    /// A job's whole tree (its root first, then a pipeline's other commands' trees): what its memory and CPU are summed
    /// over and what Pause and Stop reach. heavy-run's Python may sit below a `zsh -lc` root or inside a script, and the
    /// tiles count that reservation as this row. Empty for a session, the Claude app and Windows' rows.
    public var treePIDs: [Int32] = []
    /// The simulators its `xcodebuild` tests on, by name (T272). Their memory and CPU are in the row's: they stand under launchd, and the row of a test said 0.4 GB while it
    /// held four. Pause and Stop do not reach them.
    public var simulators: [String] = []
    /// What those use of `cpuPercent`.
    public var simulatorPercent = 0.0
    /// The processor use that slowing or pausing it takes away. A hot Mac's conductor eased off the test with its simulator's 300 %, to no effect, before the job beside it.
    public var reachablePercent: Double? { cpuPercent.map { max(0, $0 - simulatorPercent) } }
    /// The other commands of the same pipeline (`python x.py | tail -15`), folded into this row (T144): Pause and Stop
    /// reach them with it, and they are not jobs of their own. Empty for a command run alone and every other kind.
    public var pipeline: [Int32] = []
    /// heavy-run runs this job: its `--name`, and when the command under it began. It may have waited an hour for memory by then, which its
    /// ledger does not count (T148, T224).
    public var heavy: HeavyHold? = nil
    /// render-run's pid when this gate job runs inside one of its renders (`render-run.sh run -- steinra run -- …`): both
    /// rows stay, for their buttons, and the tiles count one render.
    public var wrapper: Int32? = nil
    /// A command listed because an app or an agent other than Claude Code or a terminal started it (Antigravity,
    /// Cursor, a CLI agent), or that runs in tmux or screen (T149), or another computer over ssh (T235). Its Pause, Stop and order buttons work, but it joins an
    /// order and is eased off under red memory pressure only once the owner adds it: such an app also starts long-lived helpers (a language server)
    /// that must not take a render's place (Fable review, 2026-11-17).
    public var byAppOrAgent = false
    /// He talks to it in a terminal: it is another maker's agent, itself or fetched by `npx`, or it takes the terminal's keys itself (an agent whose name Steinra
    /// does not know, `ollama run`, the editor `git commit` opened, T236). Managed only once he adds it; out of the run order again when it had joined by itself, and
    /// given back by the conductor (`RunOrder.letGo`, T235). Not a script of his that calls an agent and is done with it (T239).
    public var isTalk = false
    /// What its terminal has said of that so far.
    public var talk = Talk()
    /// ffmpeg, Blender or Unreal has run in it and no known agent beside them: ffmpeg takes the keys for its q alone, so such a row is not told by them.
    public var hasRendered = false
    /// A known agent runs in it now, itself or under a wrapper (`make chat`): a film he asks codex for does not end the talk (T240).
    public var runsAgent = false
    /// A Blender or Unreal window the owner opened from Dock or Finder: never in the run order nor the conductor's,
    /// however busy; only work a terminal or an agent started is managed (owner, 2026-12-19).
    public var isOwnersEditor = false
    /// A Blender or Unreal window a shell started (an agent drives it over MCP) that renders nothing now: a program
    /// standing open, so it joins an order and is eased off only once the owner adds it, like `byAppOrAgent`. On Windows any program with a
    /// window of its own that he typed in a terminal too: suspended under red memory, his unsaved text stood behind "not responding" (T205).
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
    /// Everything in it has given its exit code and hangs on the way out (`WinProcess.hasEnded`): the row stays for what it still takes and for its Stop, and is no work to anybody:
    /// not the gate's render, no place in the order, no chat's job at work (T341).
    public var hasEnded = false
    /// A row keeps its identity when its kind changes, so an open Stop confirmation stays.
    public var id: String { "\(pid)-\(started?.timeIntervalSince1970 ?? 0)" }
    public var key: JobKey { JobKey(pid: pid, started: started) }
    /// What a question or a sentence calls it: a chat by its own name too. Each was "Claude Code", and "Stop Claude Code?" stood over a page of
    /// eight of them (T224).
    public var called: String { kind == .claudeSession && !detail.isEmpty ? name + " · " + detail : name }
    /// Whether this row takes the run order's buttons and joins an order by itself.
    public var joinsOrder: Bool { kind.joinsOrder && !viaGate && !isOwnersEditor && wokenBy == nil && !hasEnded }
    /// Whether his press may give it a place in the order (T290): a job the gate let run too, which never joins by itself.
    public var canBePlaced: Bool { kind.joinsOrder && !isOwnersEditor && wokenBy == nil && !hasEnded }
}

/// heavy-run's hold on a job.
public struct HeavyHold: Sendable, Equatable {
    public var name: String
    /// nil while the command has not started, or its start is unread.
    public var began: Date?
    public init(name: String, began: Date?) { self.name = name; self.began = began }

    /// - names: heavy-run's processes with a reservation, and the name of each. Its command is the first it started; the others are its own quick looks
    ///   at the memory.
    static func of(_ members: [ProcessRow], names: [Int32: String], children: [Int32: [ProcessRow]]) -> HeavyHold? {
        members.lazy.compactMap { m in names[m.pid].map { HeavyHold(name: $0, began: (children[m.pid] ?? []).compactMap(\.started).min()) } }.first
    }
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
    /// - inGateJob: render-run renders whose step is a gate job: that job's own row says whether it renders. Paused there, the
    ///   script around it still counted, and held the next GPU job to the stricter limit for the whole pause (T206).
    /// - noRender: those that render nothing (`RenderRuns.noRender`, T337).
    public static func renderRunning(_ items: [WorkItem], renderRunPIDs: [Int32], waiting: Set<Int32> = [], inGateJob: Set<Int32> = [], noRender: Set<Int32> = [],
                                     paused: (Int32) -> Bool) -> Bool {
        // A row is a render only while one runs in it, whatever else in it waits at the gate.
        items.contains { $0.kind == .render && !$0.isBetweenRenders && !$0.isPaused && !paused($0.pid) }
            || renderRunPIDs.contains { !paused($0) && !waiting.contains($0) && !inGateJob.contains($0) && !noRender.contains($0) }
    }

    /// Blender or Unreal, whatever its app bundle is called ("Blender 4.5.app").
    static func isEditor(_ path: String) -> Bool {
        let low = exe(path).lowercased()
        return low == "blender" || low.hasPrefix("unrealeditor")
    }

    /// Started to work without a window (`blender -b`, an Unreal commandlet or `-game` render); unread arguments are
    /// a window: it is then left to the owner.
    static func isHeadless(_ path: String, _ arguments: [String]?) -> Bool {
        if exe(path).lowercased().hasSuffix("-cmd") { return true }
        return arguments?.dropFirst().contains { a in
            let low = a.lowercased()
            return low == "-b" || low == "--background" || low == "-game" || low == "-renderoffscreen" || low.hasPrefix("-run=")
        } ?? false
    }

    /// Whether a Blender or Unreal was started without a window since the read before: what it uses is known only at the next read, and called
    /// no render until then it let a GPU job in beside it (T207). For the gate alone: a row that came for one read made My jobs flicker.
    /// - previous: the processes of the read before (its `cpuNanos`).
    public static func renderBegan(_ rows: [ProcessRow], previous: [Int32: UInt64], myUID: UInt32, arguments: (Int32) -> [String]?) -> Bool {
        rows.contains { $0.uid == myUID && !$0.isStopped && isEditor($0.path) && previous[$0.pid] == nil && isHeadless($0.path, arguments($0.pid)) }
    }

    /// The ancestors of every gate client still waiting for its grant — a `steinra` process with no child but the
    /// `open` helper (once granted, the job it starts is its child). A render-run render wrapped around `ue.sh … render`,
    /// which calls `steinra run`, is marked running by render-run while its render waits: counted as "a render runs",
    /// it held its own job to the 50 % beside-a-render limit for 45 min while only Chrome and WindowServer used the GPU
    /// (Noodlewhy, 2026-11-28). Read from the process list, so it holds from the first read. An agent's `steinra mcp`
    /// server has no child either and waits for nothing.
    /// - renderRuns: render-run's live renders: a shell under one that runs `render-run.sh wait` waits for another render, like a
    ///   client, and so does heavy-run while nothing runs under it (it waits for memory or for its turn).
    /// - pausedToo: a stopped render counts as one too: what the job is, not whether it works now. Pausing one that renders beside
    ///   its own wait made it "waiting", with no Resume in gamer mode (T206).
    public static func waitingAtGate(_ rows: [ProcessRow], renderRuns: Set<Int32> = [], pausedToo: Bool = false,
                                     arguments: (Int32) -> [String]? = { _ in nil }) -> Set<Int32> {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let parents = Set(rows.filter { $0.path != openHelper }.map(\.ppid))
        var out = Set<Int32>()
        func isUnderRenderRun(_ r: ProcessRow) -> Bool {
            var cur = byPID[r.ppid]
            for _ in 0..<depth {
                guard let c = cur, c.pid > 1 else { return false }
                if renderRuns.contains(c.pid) { return true }
                cur = byPID[c.ppid]
            }
            return false
        }
        // The arguments are read last: of the shells under a render-run alone.
        let waiters = rows.filter { r in
            isRelay(r.path) ? !parents.contains(r.pid) && arguments(r.pid)?.dropFirst().first != "mcp"
                : !renderRuns.isEmpty && (shells.contains(exe(r.path)) && isUnderRenderRun(r) && isRenderWait(arguments(r.pid))
                    || !parents.contains(r.pid) && exe(r.path).lowercased().hasPrefix("python") && isUnderRenderRun(r) && isHeavyWait(arguments(r.pid)))
        }
        for client in waiters {
            var cur = byPID[client.ppid]
            for _ in 0..<depth {  // bounded, like every walk up the tree
                guard let c = cur, c.pid > 1 else { break }
                out.insert(c.pid)
                cur = byPID[c.ppid]
            }
        }
        // A wrapper whose script renders beside the step that waits does render: the gate read it as waiting and let a GPU
        // job in at the idle limit (2026-12-20).
        guard !out.isEmpty else { return out }  // nobody waits: the process list is not walked again on every look
        for render in rows where Self.isRenderProgram(exe(render.path)) && (pausedToo || !render.isStopped) {
            var cur = byPID[render.ppid]
            for _ in 0..<depth {
                guard let c = cur, c.pid > 1 else { break }
                out.remove(c.pid)
                cur = byPID[c.ppid]
            }
        }
        return out
    }

    /// `bash …/render-run.sh wait --name x`.
    static func isRenderWait(_ arguments: [String]?) -> Bool {
        guard let words = arguments?.dropFirst().drop(while: { $0.hasPrefix("-") }), let script = words.first,
              (script as NSString).lastPathComponent == "render-run.sh" else { return false }
        return words.dropFirst().first == "wait"
    }

    /// `python3 -I …/heavy_run.py run --name x -- …`.
    static func isHeavyWait(_ arguments: [String]?) -> Bool {
        guard let words = arguments?.dropFirst().drop(while: { $0.hasPrefix("-") }), let script = words.first else { return false }
        return (script as NSString).lastPathComponent == "heavy_run.py" && words.dropFirst().first == "run"
    }

    /// How many parents a walk up the tree asks at most: a bound against a broken list, not a limit on real trees. A job an agent
    /// started stood 10 levels under its session on 2026-12-22 (timeouts, shells, a hook), and at 12 it would have had no row.
    static let depth = 40

    /// Blender, Unreal or ffmpeg, by its executable's name.
    static func isRenderProgram(_ exe: String) -> Bool {
        let low = exe.lowercased()
        return low == "blender" || low == "ffmpeg" || low.hasPrefix("unrealeditor")
    }

    /// Other makers' agents typed into a Terminal tab: the owner talks to one there, as to a Claude Code session, so the run
    /// order and the conductor take it only when he adds it (DECISIONS 2026-11-17's rule for agents, which knew them only
    /// under an app or launchd: in a tab one counted as a batch job and was paused mid-talk, 2026-12-20). No list of names ends: any other is told by the keys it
    /// reads (`WorkItem.isTalk`).
    static let agents: Set<String> = ["codex", "gemini", "aider", "hermes", "opencode", "cursor-agent", "copilot", "amp", "goose", "qwen",  // not words: programs' names
                                      "crush", "droid", "kiro-cli", "openhands", "grok", "plandex", "interpreter",  // not words: programs' names
                                      "cline", "kilo", "kilocode", "auggie", "vibe", "kimi", "gptme"]  // not words: programs' names, as npm and PyPI had them on 2026-12-23
    /// By the command's name, or its npm package's: Windows' npm runs the package's own file (`…\@google\gemini-cli\dist\index.js`), the Mac a
    /// link named as the command (T205).
    static func isAgent(_ name: String) -> Bool {
        let low = name.lowercased()
        return agents.contains(low) || ["-cli", "-code"].contains { low.hasSuffix($0) && agents.contains(String(low.dropLast($0.count))) }
    }
    /// Programs that fetch another one and run it: `npx`, `uvx`, `bun x`.
    static let fetchers: Set<String> = ["node", "npm", "npx", "pnpm", "yarn", "bun", "bunx", "uv", "uvx"]
    /// Packages called otherwise than the agent they bring, as npm and PyPI had them on 2026-12-23; of `@factory/cli` the maker's name stands here.
    static let agentPackages: Set<String> = ["opencode-ai", "aider-chat", "open-interpreter", "openhands-ai", "hermes-agent", "factory", "ampcode",  // not words: programs' names
                                             "claude", "claude-code"]  // not words: programs' names
    /// Whether such a program was asked for an agent (`npm exec @openai/codex@latest`, `uvx --from aider-chat aider`), known before the agent is there: while npm
    /// still fetched it the row joined his run order by itself, and the talk that followed was paused (T233).
    static func fetchesAgent(_ arguments: [String]) -> Bool {
        fetched(by: arguments).contains { word in
            // Without its version or extras: `codex@latest`, `aider-chat[browser]==0.86`; `@factory/cli` goes by its maker's name.
            let parts = word.split(separator: "/").map { part in String(part.drop { $0 == "@" }.prefix { $0.isLetter || $0.isNumber || "-_.".contains($0) }) }
            let name = parts.last == "cli" ? parts[0] : parts.last ?? ""  // not words: a package's name
            return isAgent(name) || agentPackages.contains(name)
        }
    }
    /// What such a program was asked for: the program to run and the packages it comes from. The words behind that program are its own: `npx tsx bench.ts gemini`
    /// passed for an agent (T235). Empty when nothing is fetched: `npm run dev`, `node x.js`.
    static func fetched(by arguments: [String]) -> [String] {
        // "npx-cli.js" is npx, "yarn-4.5.0.cjs" yarn.
        func program(_ word: String) -> String {
            let stem = (exe(word) as NSString).deletingPathExtension, name = stem.hasSuffix("-cli") ? String(stem.dropLast(4)) : stem
            return name.hasPrefix("yarn-") ? "yarn" : name
        }
        let words = withoutTitle(arguments), uv = words.prefix(2).contains { ["uv", "uvx"].contains(program($0)) }
        let values = uv ? flags(for: "uv").value : ["-w", "--workspace", "--prefix", "--registry", "--cache", "--loglevel", "--userconfig", "--script-shell", "-C", "--dir", "--filter", "-F", "--reporter"], named = uv ? ["--from"] : ["-p", "--package"]
        var found: [String] = [], fetches = false, i = 0
        while i < words.count {
            let word = words[i]
            i += 1
            if word.hasPrefix("-") {
                let flag = word.split(separator: "=", maxSplits: 1).map(String.init), alone = flag.count < 2
                if named.contains(flag.first ?? "") { found += alone ? words[i...].prefix(1) : [flag[1]] }
                if alone, named.contains(word) || values.contains(word) { i += 1 }
            } else if fetches {
                return found + [word]
            } else if ["exec", "x", "dlx"].contains(word) || uv && word == "run" || ["npx", "bunx", "uvx"].contains(program(word)) {
                fetches = true
            } else if !(uv && word == "tool") && !["node", "npm", "pnpm", "yarn", "bun", "uv"].contains(program(word)) {
                return []
            }
        }
        return found
    }
    /// Two refreshes of My jobs (every 5 s): a command seen this long is running in the background, not a quick check.
    public static let minCommandAge: TimeInterval = 10
    /// Whether a process has lasted `minCommandAge`. An unread start, or one ahead of the clock (set back since), says
    /// nothing about its age: such a job keeps its row, or My jobs and the run order lost every job started before the
    /// clock changed until it was back where it had been (T196).
    static func isOldEnough(_ started: Date?, now: Date) -> Bool { started.map { !$0.isWithin(minCommandAge, of: now) } ?? true }
    static let terminalApps: Set<String> = ["Terminal", "iTerm", "iTerm2", "Ghostty", "WezTerm", "kitty", "Alacritty", "Warp"]
    /// What stands above a shell somebody logged into from another machine: macOS's own, so nothing named its jobs and they had no row (T232). It stands right
    /// above the job itself after `ssh mac 'cd x && python3 train.py'`: a shell becomes its last command (T233).
    static let remoteLogins: Set<String> = ["/usr/libexec/sshd-session", "/usr/sbin/sshd"]
    /// The halves of a copy or a fetch that the other computer starts over ssh.
    static let servers: Set<String> = ["sftp-server", "mosh-server", "git-upload-pack", "git-receive-pack", "git-upload-archive", "git-shell",  // not words: programs' names
                                       "git-lfs-transfer", "git-lfs-authenticate"]  // not words: programs' names
    /// Shells, and programs that only start the command after them (`env`, `nohup`, `timeout 580 python3 x.py`): never a
    /// row, and the command they start is listed as a shell's (T144: a `gtimeout` row stood for a Python that had none).
    static let shells: Set<String> = ["zsh", "bash", "sh", "dash", "fish", "login", "tmux", "screen", "env", "nohup", "caffeinate",
                                      "timeout", "gtimeout", "nice", "time", "stdbuf", "script"]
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
    /// freeze his editor or his ssh session. Seen when a Terminal tab's jobs were first really listed (T149). A database's
    /// or a language's console and a debugger too (T202, G7-3): their work is the server's or the program's, not theirs.
    static let interactive: Set<String> = ["vim", "nvim", "vi", "view", "nano", "pico", "emacs", "hx", "micro", "ssh", "mosh-client", "telnet", "less",
                                           "more", "most", "man", "top", "htop", "btop", "glances", "lazygit", "tig", "mc", "ranger", "yazi", "fzf",
                                           "psql", "mysql", "mariadb", "sqlite3", "redis-cli", "mongosh", "lldb", "gdb", "ipython", "ipython3",
                                           "ptpython", "bpython", "pdb", "ipdb", "pudb", "irb", "pry"]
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
            // Tidied as every shown job name is (T202, G7-6: a client's own argument, line breaks and all).
            if arguments[i] == "--name" { return JobName.tidy(arguments[i + 1]) }
            i += 1
        }
        return nil
    }

    /// The rows the run order may take by itself and the conductor may ease off: those that take the order's buttons,
    /// except, until the owner puts it in the order, a command another app or agent started (`byAppOrAgent`), a program he talks to (`isTalk`), a job left
    /// running in the background (`isLeftBehind`) and an editor that only stands open (`isOpenEditor`).
    public static func autoManaged(_ work: [WorkItem], inOrder: (JobKey) -> Bool) -> [WorkItem] {
        work.filter { $0.joinsOrder && ((!$0.byAppOrAgent && !$0.isTalk && !$0.isLeftBehind && !$0.isOpenEditor) || inOrder($0.key)) }
    }

    /// Whether a process is a shell that keeps a terminal's jobs: not `shells`, which holds tmux's server and `env` too.
    public static func keepsJobs(_ path: String) -> Bool { ["zsh", "bash", "sh", "dash", "fish", "ksh", "tcsh"].contains(exe(path)) }

    /// What a job without a row of its own uses.
    public struct Use: Sendable, Equatable {
        /// nil until it can be told.
        public var cpuPercent: Double?, bytes: UInt64
        public init(cpuPercent: Double?, bytes: UInt64) { self.cpuPercent = cpuPercent; self.bytes = bytes }
    }

    /// What the jobs under these pids use (render-run's wrappers, which `find` gives no row), by the same rules as a row's:
    /// under heat alone the conductor eases off the job using the most CPU, and a render with none known was never it.
    public static func use(under roots: Set<Int32>, rows: [ProcessRow], previous: [Int32: UInt64], interval: TimeInterval, now: Date, ended: [Int32: UInt64] = [:], helpers: [Int32: UInt64] = [:]) -> [Int32: Use] {
        guard !roots.isEmpty else { return [:] }
        var out: [Int32: Use] = [:]
        for root in roots {
            // One render-run inside another is the inner one's: counted in both, a Blender of 4 GB was 8 on the card (T224).
            let members = ProcessTree.members(of: root, rows: rows, myUID: rows.first { $0.pid == root }?.uid ?? 0, otherRoots: roots.subtracting([root]), never: [])
            guard !members.isEmpty else { continue }
            let readings = members.compactMap { percent($0, previous: previous, interval: interval, now: now) }
            out[root] = Use(cpuPercent: readings.isEmpty ? nil : readings.reduce(0, +) + percent(ended, of: members, interval: interval), bytes: JobHelpers.held(members, helpers))
        }
        return out
    }

    /// These processes' part of what `EndedUse` gives, as a percent of a core.
    static func percent(_ ended: [Int32: UInt64], of members: [ProcessRow], interval: TimeInterval) -> Double {
        guard interval > 0, interval <= maxInterval, !ended.isEmpty else { return 0 }
        return Double(members.reduce(UInt64(0)) { $0 + (ended[$1.pid] ?? 0) }) / (interval * 1e9) * 100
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
    /// - gateJobs: the gate's running jobs by its own state: one whose client was killed hangs under launchd (T207).
    public static func startedByGate(_ pid: Int32, rows: [ProcessRow], gateJobs: Set<Int32> = []) -> Bool {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        guard let row = byPID[pid], row.path != openHelper, !isRelay(row.path) else { return false }
        if gateJobs.contains(pid) { return true }
        var cur = byPID[row.ppid]
        for _ in 0..<depth {  // bounded, like every walk up the tree
            guard let c = cur else { return false }
            if isRelay(c.path) || gateJobs.contains(c.pid) { return true }
            cur = byPID[c.ppid]
        }
        return false
    }

    /// - rows: every process, the owner's and root's (a Terminal tab's shell hangs under a root `login`); only the
    ///   owner's are listed.
    /// - previous: each pid's `cpuNanos` at the last read, `interval` seconds ago (empty on the first read).
    /// - cwd: a process's working folder; asked for Claude Code sessions, to name their project, and for a job nobody above can name (T210).
    /// - projectsRoot: as `AgentNames` has it. - asked: processes with no row of their own whose owner is asked too; `owner` gets each one's.
    /// - chatName: the name the owner gave a Claude Code session's chat, by the session's pid; nil when there is none to read: its folder names it.
    /// - chatIDs: the ids of that chat. - startedBy: what a process says itself of who started it; asked for a job nobody stands above.
    /// - wrapped: pids render-run.sh already shows; a render that is one of them or runs under one is not listed twice.
    /// - gateNames: the gate's running jobs by their process's pid → the name the agent gave ("ue-py-Sinew"), so the
    ///   row says which job it is, not "UnrealEditor" or "zsh".
    /// - heavyNames: heavy-run's reservations by heavy-run's pid → its `--name`. The row holding that pid carries the
    ///   name, and My jobs draws no reservation row of its own for it (`unlisted`): T143 (2026-12-18) showed one
    ///   noodlewhy job twice, as "nw-a3_lumi-export" (2.7 GB) under heavy-run and as "heavy-run.sh" (5.3 GB) in renders.
    /// - home: the owner's home folder; Claude Code's hooks live in its `.claude/hooks`.
    /// - last: the rows of the read before. A row that was a render stays one (a pipeline's short ffmpeg steps moved it
    ///   between two sections each time), and a pipeline keeps the command that stood for it.
    /// - simulators: the ones that stand open (`Simulators.open`).
    /// - ended: what came and went since the read before used (`EndedUse.since`).
    /// - pipes: the pipes a command's input and output hold; nil when unreadable.
    /// - atTerminal: whether a process's input is a terminal; asked only for an interpreter with no arguments and for what came over ssh.
    /// - readsKeys: whether a process takes its terminal's keys itself, one by one; asked only for a job typed into a terminal.
    /// - underLaunchd: what a process whose parent is launchd is; nil when unknown: its jobs are then left out. Asked
    ///   only for a shell or a program that could be a job.
    /// A paused Blender or Unreal stays listed as a render: it uses no CPU while it waits, and it must keep its row so
    /// the owner can resume it.
    /// One job is one row: what a listed command or render starts is inside its row (T146, T148), up to the gate's
    /// client, render-run's wrapper and a Claude Code session, whose work has rows of its own.
    public static func find(_ rows: [ProcessRow], previous: [Int32: UInt64], interval: TimeInterval, myUID: UInt32,
                            wrapped: Set<Int32> = [], gateNames: [Int32: String] = [:], heavyNames: [Int32: String] = [:],
                            home: String = NSHomeDirectory(), now: Date = Date(), last: [WorkItem] = [], simulators: [OpenSimulator] = [], ended: [Int32: UInt64] = [:], helpers: [Int32: UInt64] = [:],
                            pipes: (Int32) -> PipeEnds? = { _ in nil }, underLaunchd: (JobKey) -> UnderLaunchd? = { _ in nil },
                            atTerminal: (Int32) -> Bool = { _ in false }, readsKeys: (Int32) -> Bool = { _ in false }, chatName: (Int32) -> String? = { _ in nil },
                            chatIDs: (Int32) -> Set<String> = { _ in [] }, startedBy: (JobKey) -> StartedBy? = { _ in nil },
                            projectsRoot: String? = nil, asked: Set<Int32> = [], owner: (JobOwners.Found) -> Void = { _ in },
                            cwd: (Int32) -> String?, arguments: (Int32) -> [String]? = { _ in nil }) -> [WorkItem] {
        func cpu(_ r: ProcessRow) -> Double? { percent(r, previous: previous, interval: interval, now: now) }
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        // Read once per process per read: five commands under one Node agent ask for its arguments five times.
        var argsRead: [Int32: [String]?] = [:]
        func args(_ pid: Int32) -> [String]? {
            if let a = argsRead[pid] { return a }
            let a = arguments(pid).map(Self.withoutTitle)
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
        func isClaude(_ r: ProcessRow) -> Bool { Self.isClaude(r, arguments: args) }
        var names: [Int32: String] = [:]
        /// A session as the owner knows it: its chat's name ("Gatherfall-games"), else its folder's.
        func project(_ session: Int32) -> String {
            if let known = names[session] { return known }
            let name = chatName(session) ?? folder(session).map { ($0 as NSString).lastPathComponent } ?? ""
            names[session] = name
            return name
        }
        /// "Claude Code · noodlewhy" when a session started it, "Terminal" when a terminal tab did, otherwise the nearest
        /// program that started it ("Antigravity", "Cursor", a CLI agent's name), "" when nothing but launchd and
        /// macOS's own programs is above it; and the session's pid when a Claude Code session did.
        /// - byApp: the text names another app or agent, or tmux or screen (`WorkItem.byAppOrAgent`).
        /// - leftBehind: only shells are above it, up to one launchd did not start (`WorkItem.isLeftBehind`).
        /// - top: the outermost process above it under launchd; itself when there is none.
        /// - isBare: the text is a script's or a program's name alone, no app's, tab's or multiplexer's.
        typealias Above = (text: String, session: Int32?, byApp: Bool, leftBehind: Bool, top: Int32, isBare: Bool)
        func origin(_ r: ProcessRow) -> Above {
            var cur = byPID[r.ppid]
            var top = r, onlyShells = true
            // The nearest app wins over a bare program between it and the command (Cursor → zsh → npm → sh → vite
            // is Cursor's); a bare program names it only when no app is above.
            var app: String?, program: String?
            for _ in 0..<depth {  // bounded: a pid loop or a very deep tree never hangs the page
                guard let c = cur else { break }
                if isClaude(c) {
                    // The session row is the outermost Claude Code process (one started inside a session is not a row).
                    let session = outermostClaude(from: c)
                    let p = project(session.pid)
                    return (p.isEmpty ? "Claude Code" : "Claude Code · " + p, session.pid, false, false, top.pid, false)  // not words: a product's name
                }
                if let a = Grouper.outerApp(of: c.path), terminalApps.contains(Grouper.displayName(of: a)) { return ("Terminal", nil, false, false, top.pid, false) }  // not words: an app's name
                if remoteLogins.contains(c.path) { return ("ssh", nil, false, false, top.pid, false) }  // not words: a program's name
                if let m = Self.multiplexer(Self.exe(c.path)) { return (m, nil, true, false, top.pid, false) }
                if c.pid > 1, !isShell(c) {
                    if app == nil, let s = Self.starter(c, arguments: args) {
                        if s.inApp { app = s.name } else if program == nil { program = s.name }
                    }
                    if !Self.isRelay(c.path) { onlyShells = false }
                }
                if c.pid > 1 { top = c }
                cur = byPID[c.ppid]
            }
            if let text = app ?? program { return (text, nil, true, false, top.pid, app == nil) }
            return ("", nil, false, onlyShells && (top.pid == r.pid ? isLeftAlone(r) : launchdSays(top).map { $0 != .launchdJob } ?? false), top.pid, false)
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
            for _ in 0..<depth {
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
        /// Jobs whose own `steinra run` was killed: launchd has them now, and the gate still counts them. Their row was their step of the
        /// moment, and its Stop ended that step while the script went on to the next (T207).
        let orphans = Set(rows.filter { $0.ppid == 1 && gateNames[$0.pid] != nil }.map(\.pid))
        /// The process a gate client started: the job's root, whether or not the gate's state has its pid yet.
        func isGateRoot(_ r: ProcessRow) -> Bool { orphans.contains(r.pid) || !isRelay(r) && relayPIDs.contains(r.ppid) && r.path != openHelper }
        /// Somewhere inside a gate job's tree, below its root (the nearest root: a gate job started inside another
        /// is a root itself, checked first).
        func isUnderGate(_ r: ProcessRow) -> Bool {
            // No client, no gate job: the walk is skipped for each of the Mac's thousand processes (T145).
            guard !relayPIDs.isEmpty || !orphans.isEmpty else { return false }
            var cur = byPID[r.ppid]
            for _ in 0..<depth {
                guard let c = cur else { return false }
                if isGateRoot(c) { return true }
                cur = byPID[c.ppid]
            }
            return false
        }
        func outermostClaude(from c: ProcessRow) -> ProcessRow {
            var found = c, cur = byPID[c.ppid]
            for _ in 0..<depth {
                guard let p = cur else { break }
                if isClaude(p) { found = p }
                cur = byPID[p.ppid]
            }
            return found
        }
        func hasClaudeAncestor(_ r: ProcessRow) -> Bool {
            var cur = byPID[r.ppid]
            for _ in 0..<depth {
                guard let c = cur else { return false }
                if isClaude(c) { return true }
                cur = byPID[c.ppid]
            }
            return false
        }
        /// A Claude Code process with a row of its own: one under another is that session's helper.
        func isSession(_ r: ProcessRow) -> Bool { isClaude(r) && !hasClaudeAncestor(r) }
        var agents: AgentNames?
        let named = Dictionary(last.map { ($0.key, (text: $0.detail, owner: $0.owner)) }, uniquingKeysWith: { a, _ in a })
        /// The sessions with a row of their own.
        var openChats: [ProcessRow]?
        func chats() -> [ProcessRow] {
            if let known = openChats { return known }
            let found = rows.filter { $0.uid == myUID && isSession($0) }
            openChats = found
            return found
        }
        func byChat(_ chat: Int32) -> JobOwner { JobOwner(name: project(chat).isEmpty ? "Claude Code" : project(chat), chat: chat) }  // not words: a product's name
        /// What a job says itself of who started it: its own process, then what it started, then what started it, the nearest first: macOS keeps /bin/bash's
        /// back, and a daemon far above carries the chat that once started it, not the one that gave it this job (T250).
        func says(_ r: ProcessRow, top: Int32) -> StartedBy? {
            var queue = [r], seen: Set<Int32> = [r.pid], i = 0
            while i < queue.count, i < 24 {
                let p = queue[i]
                i += 1
                if p.uid == myUID, let said = startedBy(JobKey(p)) { return said }
                for c in children[p.pid] ?? [] where seen.insert(c.pid).inserted { queue.append(c) }
            }
            var below = r
            for _ in 0..<depth {
                guard below.pid != top, let p = byPID[below.ppid], p.pid > 1 else { break }
                if p.uid == myUID, let said = startedBy(JobKey(p)) { return said }
                below = p
            }
            return nil
        }
        /// Whose a job is that nobody above it can tell: the chat it names itself (T224), else by the folder its outermost process was started in,
        /// else by its own (T210). One that had a name on the read before keeps it: its chat closed, and the one beside it in the folder took the
        /// render over (T221).
        /// - isSure: not told by a folder. - script: the bare program above it, whose name the row may have had before the job said whose it is.
        func whose(_ r: ProcessRow, top: Int32, under script: String = "") -> (text: String, owner: JobOwner?, isSure: Bool) {
            let before = named[JobKey(r)].flatMap { $0.text.isEmpty || $0.owner == nil && $0.text == script ? nil : $0 }
            // A terminal or an app had started it: no chat's, whoever works in its folder.
            if let before, before.owner == nil { return (before.text, nil, false) }
            let said = says(r, top: top)
            var open: Int32?
            if case .chat(let ids)? = said { open = chats().first { !chatIDs($0.pid).isDisjoint(with: ids) }?.pid }
            // Its chat runs: by the name it has now.
            if said == nil, let chat = before?.owner?.chat, byPID[chat].map(isClaude) == true { open = chat }
            if let open { return (byChat(open).name, byChat(open), said != nil) }
            let known = agents ?? AgentNames(sessions: chats().compactMap { s in folder(s.pid).map { AgentNames.Session(folder: $0, name: project(s.pid), pid: s.pid) } },
                                             root: projectsRoot, home: home)
            agents = known
            // Started by a chat that is closed, or by none: the folder tells its project, never another chat's name.
            let now = [cwd(top), cwd(r.pid)].lazy.compactMap { said == nil ? known.owner(of: $0) : known.project(of: $0) }.first
            guard let before, let was = before.owner else { return (now?.name ?? "", now, false) }
            return now?.isSame(as: was) == true ? (now?.name ?? "", now, false) : (before.text, was, false)
        }
        /// What a job's row and its card say of whose it is: who stands above it, else the job itself or its folder.
        /// A script above it may be a chat's own, whose shell has ended: then the job says so, and it stood on Other under the script's name (T249).
        func placed(_ r: ProcessRow, _ from: Above) -> (text: String, owner: JobOwner?, isSure: Bool) {
            if from.isBare, case .chat? = says(r, top: from.top) {
                let own = whose(r, top: from.top, under: from.text)
                // Its chat is closed and its folder nobody's: the script is all there is to name.
                if !own.text.isEmpty { return own }
            }
            return from.text.isEmpty ? whose(r, top: from.top) : (from.text, from.session.map(byChat), true)
        }
        let renderedLast = Set(last.filter { $0.kind == .render && !$0.isBetweenRenders }.map(\.key))
        let lastKinds = Dictionary(last.map { ($0.key, $0.kind) }, uniquingKeysWith: { a, _ in a })
        let talksLast = Dictionary(last.map { ($0.key, (talk: $0.talk, hasRendered: $0.hasRendered)) }, uniquingKeysWith: { a, _ in a })
        func isEditor(_ r: ProcessRow) -> Bool { Self.isEditor(r.path) }
        func isRender(_ r: ProcessRow) -> Bool {
            // ffmpeg is a render at any CPU, once it has lasted as long as a command must (T144: a script's short
            // ffmpeg calls, each 0 s old, were render rows and told the gate a render ran).
            if Self.exe(r.path).lowercased() == "ffmpeg" {
                return r.isStopped || isOldEnough(r.started, now: now)
            }
            guard isEditor(r) else { return false }
            if r.isStopped { return true }
            // CPU not known on this read: what it was on the one before.
            return cpu(r).map { $0 >= busyPercent } ?? renderedLast.contains(JobKey(r))
        }
        func isHeadless(_ r: ProcessRow) -> Bool { Self.isHeadless(r.path, args(r.pid)) }
        /// An interpreter's row is named by its script, as its starter is ("trigger_finger", not "Python").
        func scriptRun(by r: ProcessRow) -> String? {
            let exe = Self.exe(r.path)
            return isInterpreter(exe) ? scriptName(args(r.pid), runner: runners.contains(exe.lowercased())) : nil
        }
        /// Another maker's agent by its name, or what `npx` and `uvx` were asked for (T223 on Windows).
        func isKnownAgent(_ r: ProcessRow) -> Bool {
            let exe = Self.exe(r.path)
            return Self.isAgent(scriptRun(by: r) ?? exe) || Self.fetchers.contains(exe) && args(r.pid).map(Self.fetchesAgent) == true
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
            // An interpreter with no arguments is a prompt he types into, like vim, when its input is a terminal. From a file or
            // a pipe (`python3 <<EOF`, as agents write it) it is a program, and a long one had no row (2026-12-20).
            // With flags alone (`python3 -i`) it is one too, and so is a console written in the language itself (irb, ipython): red
            // memory froze it like a job (T205).
            let isPrompt = isInterpreter(exe) && atTerminal(r.pid) && Self.isConsole(args(r.pid), runner: Self.runners.contains(exe.lowercased()))
            let found = !isShell(r) && !waits.contains(exe) && !Self.isInteractive(exe) && !isPrompt && isOldEnough(r.started, now: now)
                && (byPID[r.ppid].map { isShell($0) || Self.remoteLogins.contains($0.path) } ?? false || isLeftAlone(r)) && !Self.remoteLogins.contains(r.path) && !isClaude(r)
                && !(Grouper.outerApp(of: r.path).map { $0.hasSuffix("/Claude.app") || Grouper.displayName(of: $0) == ThisApp.name } ?? false)
                && { let from = origin(r); return (!from.text.isEmpty || from.leftBehind) && !(from.text == "ssh" && isTransfer(r)) }()  // not words: a program's name
            commandRead[r.pid] = found
            return found
        }
        /// This Mac's end of a copy or a fetch made over ssh: the other computer's work, which a pause only breaks (T233). Only what that computer starts: the `git gc`
        /// and the `scp film.mov nas:` he types into such a login are jobs like any (T235).
        func isTransfer(_ r: ProcessRow) -> Bool {
            let exe = Self.exe(r.path), words = args(r.pid) ?? []
            if exe == "scp" { return words.contains("-t") || words.contains("-f") }
            if exe.contains("rsync") { return words.contains("--server") }
            // `git-upload-pack` is a link to git: only its own first word says so.
            let called = words.first.map(Self.exe) ?? exe
            return Self.servers.contains(called == "git" ? "git-" + (words.dropFirst().first ?? "") : called)
        }
        /// What another computer runs here over ssh without a terminal: `ssh mac 'borg serve …'`, a ProxyCommand's `nc`. It talks through that connection, and the
        /// backup or the login at the other end broke off when the order or the conductor held it (T235). No list of names ends, so each of them is his to add.
        func isAsked(_ from: Above) -> Bool { from.text == "ssh" && !atTerminal(from.top) }  // not words: a program's name
        /// The outermost listed job a render or command runs under: its row is the job. T146 (2026-12-18):
        /// youtube-history's `drift_preview` script and the ffmpeg it started were two jobs, and Pause on the script left
        /// ffmpeg running; T148: so were `npm` and the `vite` under it, and Unreal and the ffmpeg it started. The walk
        /// stops at a Claude Code session and at the gate's client, whose jobs have rows of their own. An editor is a
        /// render's host even while it is idle, or the render's row would end when the editor got busy.
        func host(of job: ProcessRow) -> ProcessRow? {
            let ofRender = isRender(job)
            var cur = byPID[job.ppid], found: ProcessRow?
            for _ in 0..<depth {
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

        /// What a job's own tree used that no process of it tells: nil stays nil, for a job nobody has read twice.
        func whole(_ readings: [Double], _ members: [ProcessRow]) -> Double? {
            readings.isEmpty ? nil : readings.reduce(0, +) + Self.percent(ended, of: members, interval: interval)
        }
        /// The simulators these processes test on, each counted once: on the first row that asks.
        var countedSimulators: Set<String> = []
        func tested(by members: [ProcessRow]) -> [OpenSimulator] {
            Simulators.tested(by: members, of: simulators, arguments: args).filter { countedSimulators.insert($0.id).inserted }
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
                let members = tree(r), tested = tested(by: members)
                let readings = members.compactMap(cpu) + tested.compactMap(\.cpuPercent)
                let from = origin(r), whose = placed(r, from)
                // heavy-run's own name first: a client older than T143 sent "heavy-run.sh" as the gate's name.
                let heavy = HeavyHold.of(members, names: heavyNames, children: children)
                items.append(WorkItem(kind: members.contains(where: isRender) ? .render : .command,
                                      name: heavy?.name ?? gateNames[r.pid] ?? Self.gateJobName(args(r.ppid)) ?? appName ?? exe,
                                      detail: whose.text,
                                      cpuPercent: whole(readings, members),
                                      bytes: JobHelpers.held(members, helpers) + tested.reduce(0) { $0 + $1.bytes }, started: r.started, pid: r.pid,
                                      session: from.session, owner: whose.owner, isOwnerSure: whose.isSure, viaGate: true, treePIDs: members.map(\.pid),
                                      simulators: tested.map(\.name), simulatorPercent: tested.reduce(0) { $0 + ($1.cpuPercent ?? 0) }, heavy: heavy,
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
                let members = tree(r), tested = tested(by: members), renders = members.contains(where: isRender)
                let readings = members.compactMap(cpu) + tested.compactMap(\.cpuPercent)
                let from = origin(r), whose = placed(r, from), window = isEditor(r) && !isHeadless(r)
                let script = scriptRun(by: r), heavy = HeavyHold.of(members, names: heavyNames, children: children)
                // The row's own program holds as long as it lives. An agent under it begins no talk: a script of his that calls `gemini -p` was thrown out of his
                // order (T239). Such a row, like any other program's, is told by the keys it takes (`Talk`); while the agent runs, no render and no time end it.
                let agent = from.session == nil && isKnownAgent(r), runsAgent = agent || from.session == nil && members.contains(where: isKnownAgent)
                let was = talksLast[JobKey(r)], hasRendered = was?.hasRendered == true || !runsAgent && members.contains { Self.isRenderProgram(Self.exe($0.path)) }
                let mayTalk = from.session == nil && (runsAgent || !hasRendered)
                var talk = was?.talk ?? Talk()
                // The terminal must be its own input too: the reader of a pipe and a script's `x &` only share it with the program that takes the keys.
                talk.look(readsKeys: mayTalk && atTerminal(r.pid) && readsKeys(r.pid), runsAgent: runsAgent, now: now)
                let item = WorkItem(kind: renders ? .render : .command,
                                    name: heavy?.name ?? script ?? (isEditor(r) ? appName : nil) ?? exe,
                                    detail: whose.text,
                                    cpuPercent: whole(readings, members),
                                    bytes: JobHelpers.held(members, helpers) + tested.reduce(0) { $0 + $1.bytes }, started: r.started, pid: r.pid,
                                    session: from.session, owner: whose.owner, isOwnerSure: whose.isSure, treePIDs: members.map(\.pid),
                                    simulators: tested.map(\.name), simulatorPercent: tested.reduce(0) { $0 + ($1.cpuPercent ?? 0) }, heavy: heavy,
                                    // A render nobody the page can name started (a LaunchAgent's camera recorder) is not the order's or the
                                    // conductor's to take by itself: they manage what a terminal or an agent started (T205).
                                    byAppOrAgent: from.byApp || isAsked(from) || (from.text.isEmpty && !from.leftBehind && !window),
                                    isTalk: agent || mayTalk && talk.isOn, talk: talk, hasRendered: hasRendered, runsAgent: runsAgent,
                                    isOwnersEditor: window && from.text.isEmpty && !from.leftBehind, isOpenEditor: window && !renders,
                                    isLeftBehind: from.leftBehind)
                // Only what a shell started can be one end of its pipeline; its shell may have ended since (`python x.py | tail &`): apart, a
                // pause of one froze the other, and the `tail` was a job of its own (T205).
                if byPID[r.ppid].map(isShell) ?? false || isLeftAlone(r) { byShell[PipelineKey(r), default: []].append((r, item)) } else { items.append(item) }
            }
        }
        for line in Self.joinedByPipe(byShell.values.map { $0 }, pipes: pipes) {
            // `bash run.sh | tail -1`: the script is a shell, never a row, and its tail is no job: paused by the order, it
            // would have stalled the script.
            // One that works (`bash gen.sh | sort`) is listed like any command.
            // A `tail` that reads no pipe waits for its file's next line as `sleep` waits for the clock, and never ends: a job behind it in the order had no end to wait for (T319).
            if !line.commands.allSatisfy({ Self.filters.contains(Self.exe($0.row.path)) && (Self.exe($0.row.path) == "tail" || line.ends[$0.row.pid]?.input != nil)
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
        for r in asked.compactMap({ byPID[$0] }) {
            let from = origin(r), whose = placed(r, from)
            if !whose.text.isEmpty { owner(JobOwners.Found(key: JobKey(r), name: whose.text, isAbove: whose.isSure, owner: whose.owner, script: from.isBare ? from.text : nil)) }
        }
        return items.sorted { a, b in
            if a.kind != b.kind { return a.kind < b.kind }
            let ca = a.cpuPercent ?? -1, cb = b.cpuPercent ?? -1
            return ca != cb ? ca > cb : a.pid < b.pid
        }
    }

    /// `find`'s answer for these processes alone, for a reader with a list of its own (the menu bar preview).
    public static func owners(of pids: Set<Int32>, in rows: [ProcessRow], myUID: UInt32, projectsRoot: String?, underLaunchd: (JobKey) -> UnderLaunchd?,
                              chatName: (Int32) -> String?, chatIDs: (Int32) -> Set<String>, startedBy: (JobKey) -> StartedBy?, cwd: (Int32) -> String?,
                              arguments: (Int32) -> [String]?) -> [JobOwners.Found] {
        var out: [JobOwners.Found] = []
        _ = find(rows, previous: [:], interval: 0, myUID: myUID, underLaunchd: underLaunchd, chatName: chatName, chatIDs: chatIDs, startedBy: startedBy,
                 projectsRoot: projectsRoot, asked: pids, owner: { out.append($0) }, cwd: cwd, arguments: arguments)
        return out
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
        // It ends a talk told by the keys alone: `codex | tee log` is one by its name (T240).
        if commands.contains(where: { $0.item.hasRendered }) {
            item.hasRendered = true
            if !item.runsAgent { (item.isTalk, item.talk) = (false, Talk()) }
        }
        let others = commands.filter { $0.row.pid != lead.row.pid }
        item.pipeline = others.map(\.row.pid).sorted()
        item.treePIDs += others.flatMap(\.item.treePIDs)
        item.simulators += others.flatMap(\.item.simulators)
        item.simulatorPercent += others.reduce(0) { $0 + $1.item.simulatorPercent }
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

    /// A Claude Code process: `isClaudeCode`, the CLI npm installs, which runs as `node …/@anthropic-ai/claude-code/cli.js`, and a session whose own
    /// version an update has removed: macOS then gives its file's name alone, "2.1.353", and as a command red memory could
    /// freeze it (T206).
    public static func isClaude(_ r: ProcessRow, arguments: (Int32) -> [String]?) -> Bool {
        if isClaudeCode(r.path) { return true }
        if r.path.split(separator: ".", omittingEmptySubsequences: false).count == 3, r.path.allSatisfy({ $0.isNumber || $0 == "." }) {
            return arguments(r.pid)?.first.map(exe) == "claude"
        }
        guard ["node", "bun"].contains(exe(r.path)), let script = arguments(r.pid)?.dropFirst().first(where: { !$0.hasPrefix("-") })
        else { return false }
        return script.contains("/@anthropic-ai/claude-code/") || script.hasSuffix("/bin/claude") || script == "claude"   // the last: its title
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
    /// "python3", "python3.12", "node", Windows' "pythonw" (no console) and "python.exe" — not "nodemon" or "pythonista".
    static func isInterpreter(_ name: String) -> Bool {
        var n = name.lowercased()
        if n.hasSuffix(".exe") { n.removeLast(4) }
        if n.hasPrefix("pythonw") { n.remove(at: n.index(n.startIndex, offsetBy: 6)) }
        return interpreters.contains { n.hasPrefix($0) && n.dropFirst($0.count).allSatisfy { $0.isNumber || $0 == "." } }
    }

    /// Interpreters whose first word is a subcommand (`uv run agent.py`, `bun run dev`, `deno run -A main.ts`).
    static let runners: Set<String> = ["uv", "bun", "deno"]
    static let runnerWords: Set<String> = ["run", "x", "tool", "task", "exec"]

    /// Which flags take the next word as their value, and which run code given inline, differ by interpreter: Python's
    /// `-I` is isolated mode, Ruby's takes a folder; `-p` is inline code for Node and Perl but a version for uv (Fable
    /// review, 2026-11-17: shared lists named `python3 -I agent.py` by its argument).
    /// `starts`: flags that run something by themselves; `joined`: the same with the code written right behind; `module`: `-m x` and `-mx` name one.
    /// - bundled: letters that may stand together before the one that takes code: `perl -lane '…'`. Not one with a value of its own: the e of `perl -pie` is the
    ///   ending a backup file gets, and what follows it a script; nor perl's C, which takes the rest of its word (`-CIOE`; perl refuses `-CSDne`, T235).
    struct Flags { var value: Set<String>; var inline: Set<String>; var starts: Set<String> = []; var joined: [String] = []; var module = false; var bundled = "", code = "" }
    static func flags(for interpreter: String) -> Flags {
        let n = interpreter.lowercased()
        if n.hasPrefix("python") { return Flags(value: ["-W", "-X", "--check-hash-based-pycs"], inline: ["-c", "-"], joined: ["-c"], module: true) }
        if n.hasPrefix("node") {
            return Flags(value: ["-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions"],
                         inline: ["-e", "-p", "--eval", "--print", "-"], starts: ["--test", "--run", "--eval", "--print", "--check"])
        }
        if n.hasPrefix("ruby") { return Flags(value: ["-I", "-r", "-C", "-E"], inline: ["-e", "-"], joined: ["-e"], bundled: "aclnpswvSU01234567", code: "e") }
        if n.hasPrefix("perl") { return Flags(value: [], inline: ["-e", "-E", "-"], joined: ["-e", "-E"], bundled: "acfglnpstuwvSTUWX01234567", code: "eE") }
        // `uv --help`, 0.12.18. Without them `uv run --extra dev train.py` was called "dev".
        if n.hasPrefix("uv") {
            return Flags(value: ["--with", "-w", "--with-editable", "--with-requirements", "--from", "--python", "-p", "--python-platform", "--project", "--directory", "--package", "--extra",
                                 "--no-extra", "--group", "--no-group", "--only-group", "--env-file", "--index", "--default-index", "--index-url", "-i", "--extra-index-url",
                                 "--find-links", "-f", "--index-strategy", "--keyring-provider", "--allow-insecure-host", "--constraints", "-c", "--build-constraints", "-b", "--overrides",
                                 "--upgrade-package", "-P", "--refresh-package", "--reinstall-package", "--resolution", "--prerelease", "--exclude-newer", "--fork-strategy",
                                 "--link-mode", "--config-setting", "-C", "--no-build-package", "--no-binary-package", "--torch-backend", "--cache-dir", "--config-file", "--color"],
                         inline: ["-"])
        }
        // bun, deno
        return Flags(value: ["--with", "--python", "-p", "--project", "--directory", "--from", "--with-requirements", "--cwd",
                             "--config", "-c"], inline: ["-e", "--eval"])
    }
    /// File and folder names that say nothing on their own: `…/gemini-cli/dist/index.js` is "gemini-cli".
    static let genericFiles: Set<String> = ["index", "main", "__main__", "cli", "run", "app", "server", "npm-loader"]
    static let genericFolders: Set<String> = ["dist", "build", "src", "lib", "bin", "out", "scripts", "node_modules"]

    /// A program that gives itself a title writes it over its arguments: `npm run dev` reads as ["npm run dev", "", "", ""], irb as
    /// ["irb", "", ""] (measured 2026-12-22). Such a title's words stand for the script and its arguments.
    static func withoutTitle(_ arguments: [String]) -> [String] {
        guard arguments.count > 1, arguments.dropFirst().allSatisfy(\.isEmpty) else { return arguments }
        let words = arguments[0].split(separator: " ").map(String.init)
        return words.isEmpty ? arguments : [words[0]] + words
    }

    /// The script or module an interpreter runs: `python3 -m hermes` → "hermes", `node /opt/homebrew/bin/gemini` →
    /// "gemini", `uv run agent.py` → "agent", `uv run python agent.py` → "agent"; nil when there is none (inline code,
    /// a REPL) or it is macOS's own.
    static func scriptName(_ args: [String]?, runner: Bool = false) -> String? {
        guard let args, case .script(let name, _) = runs(args, runner: runner) else { return nil }
        return name
    }

    /// A prompt somebody types into: the interpreter was given nothing to run (`python3 -i`, `python -X utf8`, `uv run python`), or a
    /// console written in the language itself (irb, `python -mIPython`, `uv run --with pandas ipython`). A flag that runs something by
    /// itself (`node --test`, `python -mhttp.server`) makes it a program: those had lost their row, and Pause and Stop with it (T206).
    /// So does a file with an extension: `python3 mc.py` had lost its row to Midnight Commander. A runner that starts no program at all
    /// (`uv run`) is none either. Unread arguments say nothing.
    static func isConsole(_ args: [String]?, runner: Bool) -> Bool {
        guard let args, !args.isEmpty else { return false }
        return switch runs(args, runner: runner) {
        case .nothing: !runner || args.count == 1 || args.dropFirst().contains { isInterpreter(exe($0)) }
        case .inline: false
        case .script(let name, let isFile): !isFile && (name.map { isInteractive($0.lowercased()) } ?? false)
        }
    }

    /// What an interpreter was given to run; a script's name is nil when it is macOS's own, and a file is one by its extension (a program's `.exe` is none).
    enum Runs: Equatable { case nothing, inline, script(String?, isFile: Bool) }
    static func runs(_ args: [String], runner: Bool) -> Runs {
        guard args.count > 1 else { return .nothing }
        func module(_ word: String?) -> Runs { .script(word?.split(separator: ".").first.map(String.init), isFile: false) }
        var flags = flags(for: exe(args[0]))
        var isRunner = runner
        var i = 1
        while i < args.count {
            let a = args[i]
            if flags.inline.contains(a) { return .inline }
            if a == "-m", !isRunner { return module(i + 1 < args.count ? args[i + 1] : nil) }
            if flags.module, !isRunner, a.hasPrefix("-m") { return module(String(a.dropFirst(2))) }
            if flags.value.contains(a) { i += 2; continue }
            if !isRunner, flags.starts.contains(where: { a == $0 || a.hasPrefix($0 + "=") }) || flags.joined.contains(where: a.hasPrefix) { return .inline }
            // A row on My jobs was called `BEGIN{$|=1;$t=time} printf …`, the code of a `perl -ne` (T228).
            if !flags.code.isEmpty, a.hasPrefix("-"), let e = a.dropFirst().first(where: { !flags.bundled.contains($0) }), flags.code.contains(e) { return .inline }
            if a.hasPrefix("-") { i += 1; continue }
            if isRunner, runnerWords.contains(a) { i += 1; continue }
            // A runner handing over to an interpreter: its flags from here on.
            if isRunner, isInterpreter(exe(a)) {
                flags = Self.flags(for: exe(a))
                isRunner = runners.contains(exe(a).lowercased())
                i += 1
                continue
            }
            return .script(isApples(a) ? nil : label(ofScript: a), isFile: !["", "exe"].contains((a as NSString).pathExtension.lowercased()))
        }
        return .nothing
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
