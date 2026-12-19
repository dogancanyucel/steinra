import Foundation

/// One process of this user as Windows' walk reads it, for My jobs on Windows (T51).
public struct WinProcess: Sendable, Equatable {
    public var pid: Int32
    /// 0 when unread. Windows does not re-parent orphans, so a parent pid may be dead or reused: `WinWork` trusts a
    /// parent only when it started no later than the child.
    public var ppid: Int32
    /// The full executable path; empty when Windows gave none.
    public var path: String
    /// Kernel + user time since the process started, in nanoseconds.
    public var cpuNanos: UInt64
    /// Private bytes (the commit the process holds), as Task Manager's "Commit size".
    public var bytes: UInt64
    public var started: Date?
    /// Every thread suspended (wait reason Suspended): paused by Steinra or by anyone (Resource Monitor, a debugger).
    public var isSuspended: Bool
    /// Still under a suspension, though a thread that was blocked when it came keeps its old wait reason
    /// (`WinThreads.judge`'s `held`, T124): what tells Steinra its own pause still holds.
    public var isHeld: Bool

    public init(pid: Int32, ppid: Int32, path: String, cpuNanos: UInt64 = 0, bytes: UInt64 = 0, started: Date? = nil,
                isSuspended: Bool = false, isHeld: Bool? = nil) {
        self.pid = pid; self.ppid = ppid; self.path = path; self.cpuNanos = cpuNanos; self.bytes = bytes
        self.started = started; self.isSuspended = isSuspended; self.isHeld = isHeld ?? isSuspended
    }
}

/// My jobs on Windows: the Mac's `ActiveWork.find` rules (owner 2026-11-14, 11-16, 11-17) with Windows' programs -
/// renders (Blender or Unreal busy or paused, ffmpeg), commands a shell started, tagged by what started them, Claude
/// Code sessions by their project, and the Claude app as one row. Names measured on the laptop (PLAN.md "T51 My jobs on
/// Windows"). The Mac's rows, kinds and order are kept, so the page and the run order read them the same way.
public enum WinWork {
    /// Shells whose child is a command (Git Bash's bash, cmd, Windows PowerShell, PowerShell 7), and Git Bash's programs
    /// that only start the command after them (`timeout 580 ./r2-dogrula.sh`): never a row, and the command they start
    /// is listed as a shell's (T155: Git Bash's timeout starts itself again, then the command, which had no row at all).
    static let shells: Set<String> = ["bash.exe", "sh.exe", "zsh.exe", "cmd.exe", "powershell.exe", "pwsh.exe",
                                      "timeout.exe", "env.exe", "nohup.exe", "nice.exe", "time.exe", "stdbuf.exe"]
    /// Console plumbing a shell starts beside its command: never a job.
    static let plumbing: Set<String> = ["conhost.exe", "openconsole.exe"]
    /// A shell directly under one of these was opened by the owner: its commands are "Terminal"'s.
    static let terminals: Set<String> = ["windowsterminal.exe", "explorer.exe"]
    /// The gate's client (`steinra.exe run`, `steinra.exe mcp`; T51 part 4), the Mac's `ActiveWork.relays`: never a
    /// row - while it waits it runs nothing, and the gate's waiting list shows the job. The process it started is the
    /// job's one row (`viaGate`, named as the agent named it), whatever runs deeper in that tree.
    static let relays: Set<String> = ["steinra.exe"]
    /// Programs that pass their input on (the Mac's `ActiveWork.filters`), as Git Bash and cmd name them: fed by a pipe
    /// they are no job (T183).
    static let filters: Set<String> = Set(ActiveWork.filters.map { $0 + ".exe" }).union(["gawk.exe", "findstr.exe", "more.com"])
    /// A script's pause between two looks (the Mac's `ActiveWork.waits`): no job, whatever started it. Git Bash's `sleep`
    /// first reached `command` with T189; before, its dead parent kept it out.
    static let waits: Set<String> = Set(ActiveWork.waits.map { $0 + ".exe" })

    public static func isRelay(_ path: String) -> Bool { relays.contains(exe(path)) }

    /// - gateNames: the gate's running jobs by their process's pid -> the name the agent gave ("ue-render-shot-12").
    /// - gateMembers: the gate's running jobs by their process's pid -> the pids in that job's job object
    ///   (`GateJobObject`), which hold a process whose parent chain broke on the way (T123).
    /// - readsPipe: whether a process's input is a pipe; asked only of a `filters` program a shell started.
    /// - isCygwin: whether a program (by path) runs on a Cygwin runtime - Git Bash's and MSYS2's `usr\bin`, Cygwin's
    ///   `bin` - and so was started by fork and exec; asked only of a process whose parent is gone.
    public static func find(_ processes: [WinProcess], previous: [Int32: UInt64], interval: TimeInterval, now: Date = Date(),
                            ownPID: Int32 = -1, cwd: (Int32) -> String?, arguments: (Int32) -> [String]? = { _ in nil },
                            readsPipe: (Int32) -> Bool = { _ in false }, isCygwin: (String) -> Bool = { _ in false },
                            gateNames: [Int32: String] = [:], gateMembers: [Int32: Set<Int32>] = [:],
                            home: String = ProcessInfo.processInfo.environment["USERPROFILE"] ?? "")
        -> [WorkItem]
    {
        let inGateJob = GateJobObject.roots(gateMembers)
        let index = TreeIndex(processes), byPID = index.byPID
        // A gap past `maxInterval` (the laptop asleep, the page closed) is no reading: a render read as idle (the Mac's
        // 9044c24d). A reused pid needs no check here: `CPUBaseline` keys each time by pid and start. Windows' walk
        // gives every process its times, so 0 is a real reading, not the Mac's failed one.
        func cpu(_ p: WinProcess) -> Double? {
            guard interval > 0, interval <= ActiveWork.maxInterval, let before = previous[p.pid], p.cpuNanos >= before else { return nil }
            return Double(p.cpuNanos - before) / (interval * 1e9) * 100
        }
        // Read once per process per read: several commands under one Node agent asked for its arguments each time.
        var argsRead: [Int32: [String]?] = [:]
        func args(_ pid: Int32) -> [String]? {
            if let a = argsRead[pid] { return a }
            let a = arguments(pid)
            argsRead[pid] = a
            return a
        }
        // These two are asked of each process many times a read (every walk up meets the same ancestors): read once.
        var claudeRead: [Int32: Bool] = [:]
        /// `isClaudeCode`, and the CLI npm installs: `node.exe ...\node_modules\@anthropic-ai\claude-code\cli.js`.
        func isClaude(_ p: WinProcess) -> Bool {
            if let known = claudeRead[p.pid] { return known }
            var found = isClaudeCode(p.path)
            if !found, ["node.exe", "bun.exe"].contains(exe(p.path)),
               let script = args(p.pid)?.dropFirst().first(where: { !$0.hasPrefix("-") }) {
                found = script.replacingOccurrences(of: "\\", with: "/").lowercased().contains("/@anthropic-ai/claude-code/")
            }
            claudeRead[p.pid] = found
            return found
        }
        func parent(_ p: WinProcess) -> WinProcess? { WinWork.parent(of: p, in: byPID) }
        var ancestorsRead: [Int32: [WinProcess]] = [:]
        func ancestors(_ p: WinProcess) -> [WinProcess] {
            if let known = ancestorsRead[p.pid] { return known }
            var out: [WinProcess] = [], cur = parent(p)
            while let c = cur, out.count < 12 {  // bounded: a pid loop never hangs the page
                out.append(c)
                cur = parent(c)
            }
            ancestorsRead[p.pid] = out
            return out
        }
        var folders: [Int32: String?] = [:]
        func folder(_ pid: Int32) -> String? {
            if let f = folders[pid] { return f }
            let f = cwd(pid)
            folders[pid] = f
            return f
        }
        func isSession(_ p: WinProcess) -> Bool { isClaude(p) && !ancestors(p).contains(where: isClaude) }
        let sessions = processes.filter(isSession)
        func tag(_ session: WinProcess) -> String {
            let project = folder(session.pid).map(lastPart) ?? ""
            return project.isEmpty ? "Claude Code" : "Claude Code · " + project  // not words: a product's name
        }
        /// "Claude Code · project", "Terminal", or the nearest program that started it; with the session's pid.
        func origin(_ p: WinProcess) -> (text: String, session: Int32?, byApp: Bool) {
            var starter: String?
            var below = p
            for c in ancestors(p) {
                if isClaude(c) {
                    let outer = ([c] + ancestors(c)).last(where: isClaude) ?? c
                    return (tag(outer), outer.pid, false)
                }
                if terminals.contains(exe(c.path)), shells.contains(exe(below.path)) { return ("Terminal", nil, false) }  // not words: what Windows calls it
                if starter == nil { starter = starterName(c, arguments: args, home: home) }
                below = c
            }
            if let starter { return (starter, nil, true) }
            // The chain broke (Windows keeps a dead parent's pid): a job working inside a session's folder is that
            // session's - measured, a Blender started through a detached wrapper (PLAN.md "T51 My jobs on Windows").
            // Sessions in nested folders: the nearest (longest) folder, never the first one Windows lists.
            if let here = folder(p.pid).map(normalisedFolder),
               let s = sessions.compactMap({ s -> (WinProcess, Int)? in
                   guard let mine = folder(s.pid).map(normalisedFolder), here.hasPrefix(mine) else { return nil }
                   return (s, mine.count)
               }).max(by: { $0.1 < $1.1 })?.0 {
                return (tag(s), s.pid, false)
            }
            return ("", nil, false)
        }
        func isOldEnough(_ p: WinProcess) -> Bool { p.started.map { now.timeIntervalSince($0) >= ActiveWork.minCommandAge } ?? true }
        func isRender(_ p: WinProcess) -> Bool {
            let name = exe(p.path)
            // ffmpeg at any CPU, once it has lasted as long as a command must (T158: a script's 0.5 s calls were renders,
            // counted in Renders and telling the gate a render ran).
            // Paused = held, not every thread reading Suspended: a thread blocked when the pause came keeps its old wait
            // reason, and a held Blender at 0 % stopped being a render, its row gone and the conductor's let-go waking
            // it (T168).
            if name == "ffmpeg.exe" { return p.isHeld || isOldEnough(p) }
            return isEditor(p) && (p.isHeld || (cpu(p) ?? 0) >= ActiveWork.busyPercent)
        }
        func isEditor(_ p: WinProcess) -> Bool { let name = exe(p.path); return name == "blender.exe" || name.hasPrefix("unrealeditor") }
        /// Started to work without a window (`blender -b`, `UnrealEditor-Cmd`, a `-game` render or a `-run=` commandlet);
        /// unread arguments are a window, left to the owner.
        func isHeadless(_ p: WinProcess) -> Bool {
            if displayName(p.path).lowercased().hasSuffix("-cmd") { return true }
            return args(p.pid)?.dropFirst().contains { a in
                let low = a.lowercased()
                return low == "-b" || low == "--background" || low == "-game" || low == "-renderoffscreen" || low.hasPrefix("-run=")
            } ?? false
        }
        /// A command row's process and where it came from: a shell started it, it lasted `minCommandAge` (younger is a
        /// session's quick `grep`, gone before the next read), it is neither the session's machinery (bg-guard) nor an
        /// app's helper (an MCP server, a browser's native host), and the page can name who started it. The command
        /// branch and `host` share it, so a hosted render never loses its row. Read once per process: every job's walk up
        /// asks it of each ancestor.
        var commandRead: [Int32: (text: String, session: Int32?, byApp: Bool)?] = [:]
        func command(_ p: WinProcess) -> (text: String, session: Int32?, byApp: Bool)? {
            if let known = commandRead[p.pid] { return known }
            let name = exe(p.path)
            var found: (text: String, session: Int32?, byApp: Bool)?
            // Git Bash starts its own programs by fork and exec, and the forked bash exits at once: `tail -f log &`, a
            // pipeline's half, `timeout 60 tail`, msys `make` all have a dead parent (measured 2026-12-19, 11 of 11
            // shapes; a Windows program keeps its bash). Such a program is a shell's; `origin` finds its session by
            // its folder, and one outside every session's folder (the owner's own Git Bash window) stays unlisted (T189).
            let byShell = parent(p).map { shells.contains(exe($0.path)) } ?? isCygwin(p.path)
            if !shells.contains(name), !plumbing.contains(name), !waits.contains(name), byShell,
               !isClaude(p), !isClaudeApp(p.path), isOldEnough(p),
               !isSessionMachinery(p, arguments: args, home: home), !isAppHelper(ancestors(p), isClaude: isClaude),
               // `bash run.sh | tail -1`: the script is a shell, never a row, and its tail is no job - paused by the order,
               // it would have stalled the script (the Mac's cc0839e7). A `tail -f log` reads no pipe: a command.
               !(filters.contains(name) && readsPipe(p.pid)) {
                let from = origin(p)
                found = from.text.isEmpty ? nil : from
            }
            commandRead[p.pid] = .some(found)
            return found
        }
        /// The outermost listed job a render or command runs under: its row is the job (T157, T182; the Mac's T146 and
        /// 9044c24d). A script and the ffmpeg it feeds, `python run.py` and the worker it starts through `bash -c`, Unreal
        /// and its ffmpeg were two rows each, and Pause on the outer one left the inner one running. The walk stops at a
        /// Claude Code session and at the gate's client, whose jobs have rows of their own. An editor is a render's host
        /// even while idle, or the render's row would end when the editor got busy.
        func host(of job: WinProcess) -> WinProcess? {
            let ofRender = isRender(job)
            var found: WinProcess?
            for c in ancestors(job) {
                if isClaude(c) || isRelay(c.path) { break }
                if command(c) != nil || (ofRender && isEditor(c)) { found = c }
            }
            return found
        }
        let sessionPIDs = Set(sessions.map(\.pid))
        let relayPIDs = Set(processes.filter { isRelay($0.path) }.map(\.pid))
        var jobs: Set<Int32> = []
        for p in processes where p.pid != ownPID && !isRelay(p.path) && inGateJob[p.pid] == nil && !isClaude(p) && !isClaudeApp(p.path)
            && (isRender(p) || command(p) != nil) {
            let up = ancestors(p)
            guard !up.contains(where: { $0.pid == ownPID || isRelay($0.path) }) else { continue }
            jobs.insert(host(of: p)?.pid ?? p.pid)
        }
        let rowRoots = jobs.union(sessionPIDs).union(relayPIDs)

        var items: [WorkItem] = []
        var app: WorkItem?
        var appTops: [WinProcess] = []
        for p in processes where p.pid != ownPID && !ancestors(p).contains(where: { $0.pid == ownPID }) {
            let name = exe(p.path)
            let up = ancestors(p)
            if isRelay(p.path) { continue }
            // A client's console host (`steinra mcp` started from a session gets one) is its plumbing, not the job it
            // started: read as a gate job, the conductor suspended another session's MCP console under red (2026-12-12).
            if plumbing.contains(name), up.first.map({ isRelay($0.path) }) == true { continue }
            if let client = up.first, isRelay(client.path) {
                // A gate job: its kind is a render when a render runs anywhere in its tree (heavy-run's Python or a
                // `bash -lc` root with Blender below), and it never joins the run order (the gate queues it).
                let tree = Set(tree(of: p.pid, in: index)).union(gateMembers[p.pid] ?? [])
                let renders = processes.contains { tree.contains($0.pid) && isRender($0) }
                let from = origin(client)
                // The client's own `--name` until the gate's state names the pid (read every 2 s): between the two a
                // cairn `gradlew.bat` job, which Windows starts as cmd.exe, stood as "cmd" (T189).
                let name = gateNames[p.pid] ?? ActiveWork.gateJobName(args(client.pid)) ?? displayName(p.path)
                items.append(WorkItem(kind: renders ? .render : .command, name: name,
                                      detail: from.text, cpuPercent: cpu(p), bytes: p.bytes, started: p.started, pid: p.pid,
                                      session: from.session, viaGate: true))
                continue
            }
            // Deeper in a gate job: its row is the job's - by the chain, or by the job object when the chain broke.
            if up.contains(where: { isRelay($0.path) }) || inGateJob[p.pid] != nil { continue }
            if isClaude(p) {
                guard isSession(p) else { continue }
                items.append(WorkItem(kind: .claudeSession, name: "Claude Code", detail: folder(p.pid).map(lastPart) ?? "",  // not words: a product's name
                                      cpuPercent: cpu(p), bytes: p.bytes, started: p.started, pid: p.pid, folder: folder(p.pid)))
            } else if isClaudeApp(p.path) {
                // One row for the app and its helpers; the outermost process gives the pid and the start time (`appTop`).
                var row = app ?? WorkItem(kind: .claudeApp, name: "Claude", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: p.pid)  // not words: a product's name
                row.bytes += p.bytes
                if let c = cpu(p) { row.cpuPercent = (row.cpuPercent ?? 0) + c }
                if !(parent(p).map { isClaudeApp($0.path) } ?? false) { appTops.append(p) }
                app = row
            } else if jobs.contains(p.pid) {
                // One row for a render or a command and everything it started, up to another row's subtree: the cut
                // `WinJobs.members` makes for Pause and Stop, so the row's memory and CPU are what its buttons reach.
                let members = tree(of: p.pid, in: index, otherRoots: rowRoots.subtracting([p.pid]), never: [ownPID]).compactMap { byPID[$0] }
                let renders = members.contains(where: isRender), readings = members.compactMap(cpu)
                let from = origin(p), window = isEditor(p) && !isHeadless(p)
                // An interpreter's row is named by its script, as its starter is (T156: "napper", not "python").
                let stem = displayName(p.path)
                let script = ActiveWork.isInterpreter(stem)
                    ? ActiveWork.scriptName(args(p.pid)?.map { $0.replacingOccurrences(of: "\\", with: "/") },
                                            runner: ActiveWork.runners.contains(stem.lowercased()))
                    : nil
                // An editor no session, terminal or app started is the owner's own window (owner, 2026-12-19: never
                // managed); one an agent opened that renders nothing now joins only once the owner adds it.
                items.append(WorkItem(kind: renders ? .render : .command, name: script ?? stem, detail: from.text,
                                      cpuPercent: readings.isEmpty ? nil : readings.reduce(0, +),
                                      bytes: members.reduce(0) { $0 + $1.bytes }, started: p.started, pid: p.pid,
                                      session: from.session, byAppOrAgent: from.byApp,
                                      isOwnersEditor: window && from.text.isEmpty, isOpenEditor: window && !renders))
            }
        }
        if var app {
            if let top = appTop(appTops, in: processes) { app.pid = top.pid; app.started = top.started }
            items.append(app)
        }
        let suspended = Set(processes.filter(\.isHeld).map(\.pid))
        for i in items.indices where suspended.contains(items[i].pid) { items[i].isPaused = true }
        return items.sorted { a, b in
            if a.kind != b.kind { return a.kind < b.kind }
            let ca = a.cpuPercent ?? -1, cb = b.cpuPercent ?? -1
            return ca != cb ? ca > cb : a.pid < b.pid
        }
    }

    /// The parent, unless its pid was reused by a process younger than the child (Windows does not re-parent orphans).
    public static func parent(of p: WinProcess, in byPID: [Int32: WinProcess]) -> WinProcess? {
        guard p.ppid != p.pid, let up = byPID[p.ppid] else { return nil }
        if let a = up.started, let b = p.started, a > b { return nil }
        return up
    }

    /// A pid's parent by `parent(of:in:)`, nil for a pid not listed (T117: a GPU user traced up to the gate job it
    /// runs under, `GPUUse.seen`'s `parent`).
    public static func parentPID(in processes: [WinProcess]) -> (Int32) -> Int32? {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return { pid in byPID[pid].flatMap { parent(of: $0, in: byPID) }?.pid }
    }

    /// The row's process and everything under it that Pause and Stop reach (bounded, children of this user only),
    /// except a subtree another row owns and except `never` (Steinra itself), as the Mac's `ProcessTree.members`:
    /// pausing a Claude Code session must not pause the render it started, which has its own row and its own place in
    /// the run order.
    public static func tree(of root: Int32, in processes: [WinProcess], otherRoots: Set<Int32> = [],
                            never: Set<Int32> = []) -> [Int32] {
        tree(of: root, in: TreeIndex(processes), otherRoots: otherRoots, never: never)
    }

    /// One read's processes by pid and by parent, built once when several trees are walked (`find`: one per row).
    struct TreeIndex {
        let byPID: [Int32: WinProcess]
        let children: [Int32: [WinProcess]]
        init(_ processes: [WinProcess]) {
            byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            var children: [Int32: [WinProcess]] = [:]
            for p in processes where p.pid != p.ppid { children[p.ppid, default: []].append(p) }
            self.children = children
        }
    }

    static func tree(of root: Int32, in index: TreeIndex, otherRoots: Set<Int32> = [], never: Set<Int32> = []) -> [Int32] {
        guard !never.contains(root) else { return [] }
        let children = index.children, byPID = index.byPID
        var out = [root], queue = [root], seen: Set<Int32> = [root]
        while let pid = queue.popLast(), out.count < 500 {
            for c in children[pid] ?? [] where seen.insert(c.pid).inserted {
                if otherRoots.contains(c.pid) || never.contains(c.pid) { continue }
                // A reused pid's "children" started before it are not its own.
                if let a = byPID[pid]?.started, let b = c.started, a > b { continue }
                out.append(c.pid)
                queue.append(c.pid)
            }
        }
        return out
    }

    /// The Claude Code CLI: the desktop app's `...\claude-code\<ver>\<hash>\claude.exe` (measured) or the installer's
    /// `~\.local\bin\claude.exe`; never the Claude app's own `Claude.exe`.
    static func isClaudeCode(_ path: String) -> Bool {
        let low = path.lowercased()
        guard exe(low) == "claude.exe", !isClaudeApp(path) else { return false }
        return low.contains("\\claude-code\\") || low.contains("\\.local\\bin\\")
    }

    /// The Claude desktop app: the Store package (`\WindowsApps\Claude_...\app\Claude.exe`, measured) or the installer's
    /// `\AnthropicClaude\app-<ver>\claude.exe` (not measured).
    /// Of the Claude processes without a Claude parent, the app itself: the one with the most Claude children (its
    /// helpers), then the earliest. A helper left by a Claude that quit or crashed is outermost too, and before T173 the
    /// last one the walk met gave the row its pid, so Pause or Stop on "Claude" could reach that helper, not the app.
    static func appTop(_ tops: [WinProcess], in processes: [WinProcess]) -> WinProcess? {
        let ids = Set(tops.map(\.pid))
        var children: [Int32: Int] = [:]
        for p in processes where ids.contains(p.ppid) && isClaudeApp(p.path) { children[p.ppid, default: 0] += 1 }
        return tops.min { a, b in
            let (x, y) = (children[a.pid] ?? 0, children[b.pid] ?? 0)
            if x != y { return x > y }
            let (s, t) = (a.started ?? .distantFuture, b.started ?? .distantFuture)
            return s != t ? s < t : a.pid < b.pid
        }
    }

    static func isClaudeApp(_ path: String) -> Bool {
        let low = path.lowercased()
        return exe(low) == "claude.exe" && (low.contains("\\windowsapps\\claude_") || low.contains("\\anthropicclaude\\"))
    }

    /// What started a command when no session or terminal did: an interpreter's script (`python agent.py` -> "agent"),
    /// else the program's name. nil for a shell, plumbing, Windows' own programs, the Claude app (its helpers are its
    /// row) and an unread path.
    static func starterName(_ p: WinProcess, arguments: (Int32) -> [String]?, home: String) -> String? {
        let name = exe(p.path)
        guard !p.path.isEmpty, !shells.contains(name), !plumbing.contains(name), !isClaudeApp(p.path),
              !isWindows(p.path), !terminals.contains(name), !relays.contains(name) else { return nil }
        guard !isSessionMachinery(p, arguments: arguments, home: home) else { return nil }
        let stem = displayName(p.path)
        if ActiveWork.isInterpreter(stem) {
            let args = arguments(p.pid)?.map { $0.replacingOccurrences(of: "\\", with: "/") }
            return ActiveWork.scriptName(args, runner: ActiveWork.runners.contains(stem.lowercased())) ?? stem
        }
        return stem
    }

    /// A helper an app starts to serve itself (T153), measured on the laptop 2026-12-18: a Claude Code session's or the
    /// Claude app's stdio MCP server (claude -> cmd -> node npx -> cmd -> node) and a browser's native messaging host
    /// (chrome -> cmd -> chrome-native-host, chrome -> cmd -> node for an extension). Only `cmd.exe` and interpreters
    /// stand between such a helper and its app. A session's tools run a job through a real shell - the Bash tool's
    /// bash, the PowerShell tool's powershell (itself under a `cmd /c chcp`) - so a job's chain holds one of those and
    /// stays a row. `up` is the command's ancestors, nearest first.
    /// - isClaude: a Claude Code process, the npm-installed CLI included (`find`'s reader, which knows its arguments).
    static func isAppHelper(_ up: [WinProcess], isClaude: (WinProcess) -> Bool) -> Bool {
        for c in up {
            if isClaude(c) || isClaudeApp(c.path) || WinGroups.browsers.contains(displayName(c.path).lowercased()) {
                return true
            }
            guard exe(c.path) == "cmd.exe" || ActiveWork.isInterpreter(displayName(c.path)) else { return false }
        }
        return false
    }

    /// Claude Code's own hooks (bg-guard, quiet-run, the Rust hooks in `hooks\bin`) run from the home `.claude\hooks`
    /// and start a session's background jobs, then detach: they are the session's machinery - neither a job's starter
    /// (measured: every background job on the laptop read "bg_guard" until 2026-11-28) nor a job of their own (the
    /// wrapper was listed as "python3", with Pause and Start an order, until the same day's part 3 check). Only the home
    /// folder's: a project's `.claude\worktrees` holds real jobs (T154: a worktree's program had no row).
    static func isSessionMachinery(_ p: WinProcess, arguments: (Int32) -> [String]?, home: String) -> Bool {
        guard !home.isEmpty else { return false }
        func slashed(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "/").lowercased() }
        var root = slashed(home)
        while root.hasSuffix("/") { root.removeLast() }
        let hooks = root + "/.claude/hooks/"
        if slashed(p.path).hasPrefix(hooks) { return true }
        guard ActiveWork.isInterpreter(displayName(p.path)) else { return false }
        return arguments(p.pid)?.contains { slashed($0).hasPrefix(hooks) } == true
    }

    static func isWindows(_ path: String) -> Bool {
        let low = path.lowercased()
        return low.hasPrefix("c:\\windows\\") || low.contains("\\windows\\system32\\")
    }

    /// "blender.exe" from a full path, lower-cased: Windows file names are case-insensitive.
    static func exe(_ path: String) -> String {
        String(path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "").lowercased()
    }

    /// The name a row shows: the file name without ".exe", as Windows spells it ("blender", "UnrealEditor").
    static func displayName(_ path: String) -> String {
        let file = String(path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "")
        return file.lowercased().hasSuffix(".exe") ? String(file.dropLast(4)) : file
    }

    static func lastPart(_ folder: String) -> String {
        String(folder.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "")
    }

    /// Lower case with one trailing backslash, so `C:\A\` is the start of `c:\a\b\` but not of `C:\AB\`.
    static func normalisedFolder(_ folder: String) -> String {
        let low = folder.lowercased().replacingOccurrences(of: "/", with: "\\")
        return low.hasSuffix("\\") ? low : low + "\\"
    }
}
