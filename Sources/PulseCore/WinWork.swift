import Foundation

/// One process of this user as Windows' walk reads it, for My jobs on Windows (T51).
public struct WinProcess: Sendable, Equatable {
    public var pid: Int32
    /// 0 when unread. Windows does not re-parent orphans, so a parent pid may be dead or reused: `WinWork` trusts a
    /// parent only when it started no later than the child (`isYounger`).
    public var ppid: Int32
    /// The full executable path; empty when Windows gave none.
    public var path: String
    /// Kernel + user time since the process started, in nanoseconds.
    public var cpuNanos: UInt64
    /// What of it lies in memory and is its own, as Task Manager's "Memory" and Free up memory have it. The private bytes are what Windows has promised it, used or not: an Unreal run
    /// of 7.9 GB here took 3 (T276).
    public var bytes: UInt64
    public var started: Date?
    /// Every thread suspended (wait reason Suspended): paused by Steinra or by anyone (Resource Monitor, a debugger).
    public var isSuspended: Bool
    /// Still under a suspension, though a thread that was blocked when it came keeps its old wait reason
    /// (`WinThreads.judge`'s `held`, T124): what tells Steinra its own pause still holds.
    public var isHeld: Bool
    /// Windows' number of the start, growing with each process since the PC came up, whatever the clock was set to; nil where Windows
    /// did not give it.
    public var order: UInt64?
    /// A build tool's daemon, and one that builds for a client now: its `ppid` is that client's then, younger than itself (`BuildDaemons.lend`, T303).
    public var isBuildDaemon = false, isLent = false
    /// It has given its exit code and is on the list still: the last of its threads runs on in the program's own exit, for a moment or for good. What it was started for is over,
    /// however much of the processor it takes: an Unreal span there for four hours on a whole core and stood for a render at the gate (T341). false too where Windows does not say.
    public var hasEnded = false
    /// What it has written and read since it started, to files and through pipes alike (`WinDiskWriters`); 0 when unread.
    public var written: UInt64 = 0, read: UInt64 = 0

    public init(pid: Int32, ppid: Int32, path: String, cpuNanos: UInt64 = 0, bytes: UInt64 = 0, started: Date? = nil,
                isSuspended: Bool = false, isHeld: Bool? = nil, order: UInt64? = nil) {
        self.pid = pid; self.ppid = ppid; self.path = path; self.cpuNanos = cpuNanos; self.bytes = bytes
        self.started = started; self.isSuspended = isSuspended; self.isHeld = isHeld ?? isSuspended
        self.order = order
    }

    /// Started after `child`, so it only took the pid of the child's real parent. By Windows' numbers, by the clock only where one is missing:
    /// set back, it cut a job off from the shell that had started it (T205) and made a stranger the parent of an orphan (T223).
    func isYounger(than child: WinProcess) -> Bool {
        if child.isLent { return false }
        if let a = order, let b = child.order { return a > b }
        guard let a = started, let b = child.started else { return false }
        return a > b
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
    /// Windows' Python launcher (`py.exe`, `pyw.exe`) is one too: it starts the python.exe it picks and waits, so `py
    /// train.py` stood as a row called "py" (seen live 2026-12-20, T188), not as the script.
    static let shells: Set<String> = ["bash.exe", "sh.exe", "zsh.exe", "cmd.exe", "powershell.exe", "pwsh.exe",
                                      "timeout.exe", "env.exe", "nohup.exe", "nice.exe", "time.exe", "stdbuf.exe",
                                      "py.exe", "pyw.exe"]
    /// Console plumbing a shell starts beside its command: never a job.
    static let plumbing: Set<String> = ["conhost.exe", "openconsole.exe"]
    /// A shell directly under one of these was opened by the owner: its commands are "Terminal"'s.
    static let terminals: Set<String> = ["windowsterminal.exe", "explorer.exe", "alacritty.exe", "wezterm-gui.exe", "mintty.exe", "conemu64.exe",
                                         "conemuc64.exe", "tabby.exe", "hyper.exe", "rio.exe", "warp.exe"]
    /// Windows' own programs somebody sits in front of, beside `ActiveWork.interactive`: its console editor and cmd's pager.
    static let interactive: Set<String> = ["edit.exe", "more.com"]
    /// The gate's client (`steinra.exe run`, `steinra.exe mcp`; T51 part 4), the Mac's `ActiveWork.relays`: never a
    /// row - while it waits it runs nothing, and the gate's waiting list shows the job. The process it started is the
    /// job's one row (`viaGate`, named as the agent named it), whatever runs deeper in that tree.
    static let relays: Set<String> = ["steinra.exe"]
    /// Programs that pass their input on (the Mac's `ActiveWork.filters`), as Git Bash and cmd name them: fed by a pipe
    /// they are no job (T183).
    static let filters: Set<String> = Set(ActiveWork.filters.map { $0 + ".exe" }).union(["gawk.exe", "findstr.exe", "more.com"])
    /// What only waits is no job, whatever started it: a script's pause between two looks (the Mac's `ActiveWork.waits`), and `tail`, which waits for a file's next
    /// line and never ends. One whose chat had closed stood on My jobs for hours at 0 % and 0 MB, "end not known yet", and a job put behind it in the order had no end to
    /// wait for (T306). Git Bash's `sleep` first reached `command` with T189; before, its dead parent kept it out.
    static let waits: Set<String> = Set(ActiveWork.waits.map { $0 + ".exe" }).union(["tail.exe"])

    public static func isRelay(_ path: String) -> Bool { relays.contains(exe(path)) }

    /// Who a row's process came from (`find`'s `origin`): the tag, the Claude Code session's pid, whether the tag names
    /// another app or agent (`WorkItem.byAppOrAgent`), and whether nobody is left (`WorkItem.isLeftBehind`).
    struct Origin {
        var text: String
        var session: Int32?
        var byApp: Bool
        var leftBehind = false
        /// The chat's name without the tag, as a waiting row shows it; nil when no session is told.
        var chat: String?
        /// Nobody above it said so, only the folder it works in.
        var byFolder = false
        /// The chat whose card it stands on (T229); nil for what a terminal or an app started.
        var owner: JobOwner?
    }

    /// - gateNames: the gate's running jobs by their process's pid -> the name the agent gave ("ue-render-shot-12").
    /// - gateMembers: the gate's running jobs by their process's pid -> the pids in that job's job object
    ///   (`GateJobObject`), which hold a process whose parent chain broke on the way (T123). - gateUse: what each used of the processor by its own account (`GateJobObject.use`).
    /// - readsPipe: whether a process's input is a pipe; asked only of a `filters` program a shell started.
    /// - hasWindow: whether a process has a window of its own, not its console's; asked only of commands no session started, and of what stands above a job that names a chat.
    /// - isCygwin: whether a program (by path) runs on a Cygwin runtime - Git Bash's and MSYS2's `usr\bin`, Cygwin's
    ///   `bin` - and so was started by fork and exec; asked only of a process whose parent is gone.
    /// - last: the rows of the read before. - nameless: processes with no row of their own (the `steinra run` of a gate job) whose owner is asked
    ///   too, by the rows' own rule; `owner` gets each one's (the Mac's T221), and what its row would say.
    /// - askers: those words at the read before, by the client: the job's row, once it runs, says what its waiting row said (T223, G3-6). - askerOwners: whose card.
    /// - chatIDs: the ids of a chat. - startedBy: what a process says itself of who started it; asked for a job nobody stands above (the Mac's T224).
    public static func find(_ processes: [WinProcess], previous: [Int32: UInt64], interval: TimeInterval, now: Date = Date(),
                            ownPID: Int32 = -1, cwd: (Int32) -> String?, arguments: (Int32) -> [String]? = { _ in nil },
                            readsPipe: (Int32) -> Bool = { _ in false }, isCygwin: (String) -> Bool = { _ in false },
                            hasWindow: (Int32) -> Bool = { _ in false },
                            gateNames: [Int32: String] = [:], gateMembers: [Int32: Set<Int32>] = [:], gateUse: [Int32: Double] = [:],
                            chatName: (Int32) -> String? = { _ in nil }, chatIDs: (Int32) -> Set<String> = { _ in [] },
                            startedBy: (JobKey) -> StartedBy? = { _ in nil }, personal: [String] = [], asked: [String] = [],
                            last: [WorkItem] = [], askers: [JobKey: String] = [:], askerOwners: [JobKey: JobOwner] = [:], nameless: Set<Int32> = [], owner: (JobOwners.Found, String) -> Void = { _, _ in },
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
        /// As `cpu`, and of a process begun since the read before all it has used: a compiler that lives for four seconds is at no two reads, and its build read as idle. Not asked of what
        /// tells a render from an open editor, which is busy for a moment as it opens.
        func used(_ p: WinProcess) -> Double? {
            if let known = cpu(p) { return known }
            guard interval > 0, interval <= ActiveWork.maxInterval, previous[p.pid] == nil, let began = p.started, began <= now, began > now.addingTimeInterval(-interval) else { return nil }
            return Double(p.cpuNanos) / (interval * 1e9) * 100
        }
        // Read once per process per read: several commands under one Node agent asked for its arguments each time.
        var argsRead: [Int32: [String]?] = [:]
        func args(_ pid: Int32) -> [String]? {
            if let a = argsRead[pid] { return a }
            let a = arguments(pid)
            argsRead[pid] = a
            return a
        }
        /// A program's name as its row says it: an interpreter's by its script, as its starter is (T156: "napper", not "python").
        func called(_ p: WinProcess) -> String {
            let stem = displayName(p.path)
            guard ActiveWork.isInterpreter(stem) else { return stem }
            return ActiveWork.scriptName(slashed(args(p.pid)), runner: ActiveWork.runners.contains(stem.lowercased())) ?? stem
        }
        /// Another maker's agent by its name, or what `npx` and `uvx` were asked for: known while npm still fetches it, when the row joined his run order by itself
        /// and the talk that followed was paused (the Mac's T233).
        func isKnownAgent(_ p: WinProcess) -> Bool {
            ActiveWork.isAgent(called(p))
                || ActiveWork.fetchers.contains(displayName(p.path).lowercased()) && slashed(args(p.pid)).map(ActiveWork.fetchesAgent) == true
        }
        // These two are asked of each process many times a read (every walk up meets the same ancestors): read once.
        var claudeRead: [Int32: Bool] = [:]
        func isClaude(_ p: WinProcess) -> Bool {
            if let known = claudeRead[p.pid] { return known }
            let found = WinWork.isClaude(p, arguments: args)
            claudeRead[p.pid] = found
            return found
        }
        func parent(_ p: WinProcess) -> WinProcess? { WinWork.parent(of: p, in: byPID) }
        var ancestorsRead: [Int32: [WinProcess]] = [:]
        func ancestors(_ p: WinProcess) -> [WinProcess] {
            if let known = ancestorsRead[p.pid] { return known }
            var out: [WinProcess] = [], cur = parent(p)
            while let c = cur, out.count < ActiveWork.depth {  // bounded: a pid loop never hangs the page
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
        var names: [Int32: String] = [:]
        /// A session as the owner knows it: its chat's name ("Gnomado"), else its folder's (T222, the Mac's T210).
        func project(_ session: Int32) -> String {
            if let known = names[session] { return known }
            let name = chatName(session) ?? folder(session).map(lastPart) ?? ""
            names[session] = name
            return name
        }
        func tag(_ project: String) -> String { project.isEmpty ? "Claude Code" : "Claude Code · " + project }  // not words: a product's name
        var agentsRead: AgentNames?
        func agents() -> AgentNames {
            if let agentsRead { return agentsRead }
            let made = AgentNames(sessions: sessions.compactMap { s in folder(s.pid).map { AgentNames.Session(folder: $0, name: project(s.pid), pid: s.pid) } },
                                  folders: asked, home: home, personal: personal)
            agentsRead = made
            return made
        }
        func byChat(_ chat: Int32) -> JobOwner { JobOwner(name: project(chat).isEmpty ? "Claude Code" : project(chat), chat: chat) }  // not words: a product's name
        var saidRead: [Int32: StartedBy?] = [:]
        /// What a job says itself of who started it: its own process, some of what it started, then what stands above it, the nearest first: a daemon far above carries the
        /// chat that once started it, not the one that gave it this job (T251, the Mac's T250).
        func says(_ p: WinProcess) -> StartedBy? {
            if let known = saidRead[p.pid] { return known }
            var found: StartedBy?
            for q in [p] + tree(of: p.pid, in: index).dropFirst().prefix(23).compactMap({ byPID[$0] }) + ancestors(p) where found == nil {
                found = startedBy(JobKey(pid: q.pid, started: q.started))
            }
            saidRead[p.pid] = .some(found)
            return found
        }
        /// Whose folder a process works in, unless it is where its program lies: an editor opened from its shortcut starts there, and
        /// his own render stood as "Win64"'s.
        /// - job: the one asked about: one that says who started it is its project's there, never a chat's at work in it.
        func place(_ p: WinProcess, of job: WinProcess) -> JobOwner? {
            guard let here = folder(p.pid) else { return nil }
            let parts = FolderParts.of(here)
            if parts.count > 1, parts[1].hasPrefix("program files") || isEditor(p) && FolderParts.of(p.path).starts(with: parts) { return nil }  // not words: a folder's name
            return says(job) == nil ? agents().owner(of: here) : agents().project(of: here)
        }
        let named = Dictionary(last.map { ($0.key, (text: $0.detail, owner: $0.owner)) } + askers.map { ($0.key, (text: $0.value, owner: askerOwners[$0.key])) },
                               uniquingKeysWith: { a, _ in a })
        /// The name a row had at the read before, or a gate job's while it waited: what only a folder tells stays as it was first told. Its chat
        /// closed, and the one beside it in the folder took the render over (the Mac's T221), a job that waited as it started (T223, G3-6).
        func toldBefore(_ p: WinProcess, client: WinProcess? = nil) -> (text: String, owner: JobOwner?)? {
            [p, client].compactMap { $0.flatMap { named[JobKey(pid: $0.pid, started: $0.started)] } }.first { !$0.text.isEmpty }
        }
        /// Whose a job is that nobody above it can tell: by the folder its outermost living process works in, else by its own.
        func whose(_ p: WinProcess, client: WinProcess? = nil) -> (text: String, owner: JobOwner?) {
            if let before = toldBefore(p, client: client) { return before }
            let found = byItsFolder(p, of: client ?? p)
            return (found?.name ?? "", found)
        }
        func byItsFolder(_ p: WinProcess, of job: WinProcess) -> JobOwner? { ancestors(p).last { !isRelay($0.path) }.flatMap { place($0, of: job) } ?? place(p, of: job) }
        /// What a job's row and its card say of whose it is: who stands above it or what it says itself, else its folder.
        func placed(_ p: WinProcess, _ from: Origin, client: WinProcess? = nil) -> (text: String, owner: JobOwner?) {
            from.text.isEmpty ? whose(p, client: client) : (from.text, from.owner)
        }
        /// "Claude Code · project", "Terminal", or the nearest program that started it; with the session's pid.
        /// - leftBehind: nobody is left to name - only shells (or the session's hooks) stand above it up to a parent that
        ///   is gone, or its own parent is gone and it is `isLoose` - and no session works in its folder (T188).
        /// - row: the job whose row it is, when `p` is the gate's client above it.
        func origin(_ p: WinProcess, row: WinProcess? = nil) -> Origin {
            var starter: String?
            var below = p, onlyShells = true
            let up = ancestors(p)
            for c in up {
                if isClaude(c) {
                    let outer = ([c] + ancestors(c)).last(where: isClaude) ?? c
                    return Origin(text: tag(project(outer.pid)), session: outer.pid, byApp: false, chat: project(outer.pid), owner: byChat(outer.pid))
                }
                if terminals.contains(exe(c.path)), shells.contains(exe(below.path)) { return Origin(text: "Terminal", session: nil, byApp: false) }  // not words: what Windows calls it
                if starter == nil { starter = starterName(c, arguments: args, home: home) }
                if !shells.contains(exe(c.path)) && !isSessionMachinery(c, arguments: args, home: home) { onlyShells = false }
                below = c
            }
            // The chain broke (Windows keeps a dead parent's pid), and the job itself knows better than its folder: a chat opened there later was named for another's
            // render, and his own from a terminal for the chat at work beside it (T229, the Mac's T224).
            let said = says(p), before = toldBefore(row ?? p, client: p)
            // A terminal or an app had started it: no chat's for good. While what started it lives it is asked again: the first read may come before
            // Windows shows what the job says.
            let isHis = before.map { $0.owner == nil && $0.text != starter } ?? false
            var byAChat = false, open: Int32?
            if case .chat(let ids)? = said {
                // What had started it has closed since: it keeps that name. Named by the script that is left, it was the chat's at the next read (T251, the Mac's T250).
                if isHis, starter != nil, let before { return Origin(text: before.text, session: nil, byApp: true) }
                if !isHis {
                    byAChat = true
                    open = sessions.first { !chatIDs($0.pid).isDisjoint(with: ids) }?.pid
                }
            }
            if let starter {
                // An editor a chat opened hands the chat's ids on too, but has a window: what runs in it is his. A script without one is the chat's own, and so is what
                // it starts: a job that `python red-check.py` asked for stood on "Other" under the script's name.
                guard byAChat else { return Origin(text: starter, session: nil, byApp: true) }
                // So does tmux, whose panes he types in.
                if let his = up.first(where: { hasWindow($0.pid) || ActiveWork.multiplexer(displayName($0.path).lowercased()) != nil }) {
                    let isTerminal = terminals.contains(exe(his.path))
                    return Origin(text: isTerminal ? "Terminal" : starterName(his, arguments: args, home: home) ?? starter, session: nil, byApp: true)  // not words: what Windows calls it
                }
                if open == nil {
                    // Its chat has closed since: the name stays, as with nobody above it. Closed before it was first seen: its project (the Mac's T249).
                    if let before, before.owner != nil { return Origin(text: before.text, session: nil, byApp: false, owner: before.owner) }
                    guard let project = byItsFolder(p, of: p) else { return Origin(text: starter, session: nil, byApp: true) }
                    return Origin(text: project.name, session: nil, byApp: false, owner: project)
                }
            }
            if let open { return Origin(text: tag(project(open)), session: open, byApp: false, chat: project(open), owner: byChat(open)) }
            // Where Windows does not show it: a job working inside a session's folder is that
            // session's - measured, a Blender started through a detached wrapper (PLAN.md "T51 My jobs on Windows").
            // Sessions in nested folders: the nearest (longest) folder, never the first one Windows lists.
            if said == nil, let here = folder(p.pid).map(normalisedFolder) {
                let around = sessions.compactMap { s -> (session: WinProcess, depth: Int)? in
                    guard let mine = folder(s.pid).map(normalisedFolder), here.hasPrefix(mine) else { return nil }
                    return (s, mine.count)
                }
                if let nearest = around.max(by: { $0.depth < $1.depth }) {
                    // Two chats at work in one folder: nobody can say which one's it is, so the folder is named. A chat in the home folder, or
                    // where he keeps all his projects, would give its name to every job under it: the job's own project is named (`AgentNames`).
                    let same = Set(around.filter { $0.depth == nearest.depth }.map { project($0.session.pid) })
                    let isAlone = around.filter { $0.depth == nearest.depth }.count == 1
                    let found = place(p, of: p) ?? JobOwner(name: same.count == 1 ? project(nearest.session.pid) : folder(nearest.session.pid).map(lastPart) ?? "",
                                                            chat: isAlone ? nearest.session.pid : nil)
                    return Origin(text: before?.text ?? tag(found.name), session: nearest.session.pid, byApp: false, chat: found.name, byFolder: true,
                                  owner: before.map(\.owner) ?? found)
                }
            }
            // Windows never re-parents an orphan, so a chain ends where a parent is gone - or, past the bound, unread.
            let top = up.last ?? p
            let broke = up.count < ActiveWork.depth && parent(top) == nil
            // A Git Bash program always has a gone parent; one that names a chat is left behind by it all the same, or it had no row any more.
            let left = broke && (up.isEmpty ? isLoose(p) || byAChat && isCygwin(p.path) : onlyShells)
            return Origin(text: "", session: nil, byApp: false, leftBehind: left)
        }
        /// A job that runs on alone once its starter is gone: an interpreter, ffmpeg, or Blender / Unreal started without a
        /// window (the Mac's `.detached` rule, T149). A compiled program whose parent is gone is an app's or a service
        /// (Gradle's daemon: java under a client that exited, measured 2026-12-20), an editor with a window is the
        /// owner's own, and a Git Bash program always has a gone parent (T189), so none of them is left behind.
        func isLoose(_ p: WinProcess) -> Bool {
            guard !isWindows(p.path), !isCygwin(p.path) else { return false }
            let name = exe(p.path)
            return ActiveWork.isInterpreter(displayName(p.path)) || name == "ffmpeg.exe" || (isEditor(p) && isHeadless(p))
        }
        func isOldEnough(_ p: WinProcess) -> Bool { ActiveWork.isOldEnough(p.started, now: now) }
        func isRender(_ p: WinProcess) -> Bool {
            if p.hasEnded { return false }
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
        var commandRead: [Int32: Origin?] = [:]
        func command(_ p: WinProcess) -> Origin? {
            if let known = commandRead[p.pid] { return known }
            let name = exe(p.path)
            var found: Origin?
            // Git Bash starts its own programs by fork and exec, and the forked bash exits at once: `rsync a b &`, a
            // pipeline's half, `timeout 60 rsync`, msys `make` all have a dead parent (measured 2026-12-19, 11 of 11
            // shapes; a Windows program keeps its bash). Such a program is a shell's; `origin` finds its session by
            // its folder, and one outside every session's folder (the owner's own Git Bash window) stays unlisted (T189).
            // A loose job whose own starter is gone (`cmd /c start /b python x.py`, PowerShell's `Start-Process`) is
            // a shell's too: its session's by folder, else left behind (T188).
            let byShell = parent(p).map { shells.contains(exe($0.path)) } ?? (isCygwin(p.path) || isLoose(p))
            if !shells.contains(name), !plumbing.contains(name), !waits.contains(name), byShell,
               // What the owner sits in front of (`vim`, `ssh`, `less`, `top`) waits on him, not on the machine: red memory
               // would freeze it (the Mac's T149). Git Bash's own became listable in a session's folder with T189.
               !ActiveWork.isInteractive(displayName(p.path).lowercased()), !interactive.contains(name),
               !isClaude(p), !isClaudeApp(p.path), isOldEnough(p),
               !isSessionMachinery(p, arguments: args, home: home), !isAppHelper(ancestors(p), isClaude: isClaude),
               // `bash run.sh | grep x`: the script is a shell, never a row, and its grep is no job - paused by the order,
               // it would have stalled the script (the Mac's cc0839e7). A `rg x` over a folder reads no pipe: a command.
               !(filters.contains(name) && readsPipe(p.pid)) {
                let from = origin(p)
                // An interpreter with nothing to run, in a terminal of the owner's, is a prompt he types into, like vim (the
                // Mac's c67750b5). In a session it is a program fed through `<<EOF` or a pipe, a job. With flags alone (`python -i`) it is
                // one too, and so is a console written in the language itself (ipython, irb): red memory froze it like a job (T205).
                // His Linux shell (`wsl`) is one as well.
                let stem = displayName(p.path)
                let isPrompt = from.session == nil && !from.leftBehind && (name == "wsl.exe" || ActiveWork.isInterpreter(stem)
                    && ActiveWork.isConsole(slashed(args(p.pid)), runner: ActiveWork.runners.contains(stem.lowercased())))
                found = isPrompt || (from.text.isEmpty && !from.leftBehind) ? nil : from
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
        /// Jobs whose own `steinra run` was killed: nobody stands above them any more, and the gate still counts them. Their row was their
        /// step of the moment, and its Stop ended that step while the script went on to the next (T217, the Mac's T207).
        let orphans = Set(processes.filter { gateNames[$0.pid] != nil && !isRelay($0.path) && parent($0) == nil }.map(\.pid))
        var jobs: Set<Int32> = []
        for p in processes where p.pid != ownPID && !isRelay(p.path) && inGateJob[p.pid] == nil && !isClaude(p) && !isClaudeApp(p.path)
            && (isRender(p) || command(p) != nil) {
            let up = ancestors(p)
            guard !orphans.contains(p.pid), !up.contains(where: { $0.pid == ownPID || isRelay($0.path) || orphans.contains($0.pid) }) else { continue }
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
            let client = up.first.flatMap { isRelay($0.path) ? $0 : nil }
            if client != nil || orphans.contains(p.pid) {
                // A gate job: its kind is a render when a render runs anywhere in its tree (heavy-run's Python or a
                // `bash -lc` root with Blender below), and it never joins the run order (the gate queues it).
                // The row counts what its Pause and Stop reach (`WinJobs.members`), not its shell alone: a job stood at 0 % and 6 MB over a
                // Blender of 738 % and 3.3 GB, and under heat the conductor never found it (T205). A nested job is its own row's.
                let tree = Set(tree(of: p.pid, in: index, otherRoots: relayPIDs, never: [ownPID]))
                let members = processes.filter { q in
                    tree.contains(q.pid) || (inGateJob[q.pid] == p.pid && !isRelay(q.path) && !(ancestors(q).first.map { isRelay($0.path) } ?? false))
                }
                let renders = members.contains(where: isRender), readings = members.compactMap(used)
                let from = origin(client ?? p, row: p), whose = placed(p, from, client: client)
                // The client's own `--name` until the gate's state names the pid (read every 2 s): between the two a
                // cairn `gradlew.bat` job, which Windows starts as cmd.exe, stood as "cmd" (T189).
                let name = gateNames[p.pid] ?? client.flatMap { ActiveWork.gateJobName(args($0.pid)) } ?? displayName(p.path)
                items.append(WorkItem(kind: renders ? .render : .command, name: name,
                                      detail: whose.text, cpuPercent: gateUse[p.pid] ?? (readings.isEmpty ? nil : readings.reduce(0, +)),
                                      bytes: members.reduce(0) { $0 + $1.bytes }, started: p.started, pid: p.pid,
                                      session: from.session, owner: whose.owner, viaGate: true, isLeftBehind: from.leftBehind, hasEnded: members.allSatisfy(\.hasEnded)))
                continue
            }
            // Deeper in a gate job: its row is the job's - by the chain, or by the job object when the chain broke.
            if up.contains(where: { isRelay($0.path) || orphans.contains($0.pid) }) || inGateJob[p.pid] != nil { continue }
            if isClaude(p) {
                guard isSession(p) else { continue }
                items.append(WorkItem(kind: .claudeSession, name: "Claude Code", detail: project(p.pid),  // not words: a product's name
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
                let renders = members.contains(where: isRender), readings = members.compactMap(used)
                let from = origin(p), whose = placed(p, from), window = isEditor(p) && !isHeadless(p)
                // Another maker's agent, and a window of his, are often a child's: `npx @openai/codex`, `python editor.py` in a venv, `uv run`.
                // Asked of the outermost process alone, the one was paused in mid-talk and the other frozen over unsaved work (T223).
                // The row's own program is a talk as long as it lives. One deeper down (`make chat`, a script that calls `gemini -p`) leaves the row his to add and no more:
                // Windows does not say whether a program takes the keys of its console, by which the Mac tells the two apart (T239, T240).
                let his = from.session == nil, agent = his && isKnownAgent(p), talks = his && members.contains(where: isKnownAgent)
                let shows = window || (his && members.contains { hasWindow($0.pid) })
                // An editor no session, terminal or app started is the owner's own window (owner, 2026-12-19: never
                // managed); one an agent opened that renders nothing now joins only once the owner adds it. A job left
                // behind joins only once the owner adds it, a render too (owner, 2026-12-19, T149).
                items.append(WorkItem(kind: renders ? .render : .command, name: called(p), detail: whose.text,
                                      cpuPercent: readings.isEmpty ? nil : readings.reduce(0, +),
                                      bytes: members.reduce(0) { $0 + $1.bytes }, started: p.started, pid: p.pid,
                                      session: from.session, owner: whose.owner,
                                      // Another maker's agent typed into a terminal: talked to there, never taken by the order
                                      // or the conductor by itself (the Mac's c67750b5).
                                      // A render nobody the page can name started (a scheduled task's camera recorder) is the owner's to add
                                      // too: the order and the conductor manage what a terminal or an agent started (T205).
                                      byAppOrAgent: from.byApp || talks
                                          || (from.text.isEmpty && !from.leftBehind && !window),
                                      isTalk: agent,
                                      isOwnersEditor: window && from.text.isEmpty && !from.leftBehind, isOpenEditor: !renders && shows,
                                      isLeftBehind: from.leftBehind, hasEnded: members.allSatisfy(\.hasEnded)))
            }
        }
        if var app {
            if let top = appTop(appTops, in: processes) { app.pid = top.pid; app.started = top.started }
            items.append(app)
        }
        let suspended = Set(processes.filter(\.isHeld).map(\.pid))
        for i in items.indices where suspended.contains(items[i].pid) { items[i].isPaused = true }
        for p in nameless.compactMap({ byPID[$0] }) {
            let from = origin(p), row = placed(p, from)
            // By the owner it has: the row's words carry the tag, and the folder's may be the chat's beside it by now.
            let said = from.chat.flatMap { $0.isEmpty ? nil : $0 } ?? from.text, name = row.owner?.name ?? (said.isEmpty ? row.text : said)
            if !name.isEmpty { owner(JobOwners.Found(key: JobKey(pid: p.pid, started: p.started), name: name, isAbove: !said.isEmpty && !from.byFolder, owner: row.owner), row.text) }
        }
        return items.sorted { a, b in
            if a.kind != b.kind { return a.kind < b.kind }
            let ca = a.cpuPercent ?? -1, cb = b.cpuPercent ?? -1
            return ca != cb ? ca > cb : a.pid < b.pid
        }
    }

    /// Whether each chat works now, by its process (T229): a job of its own at work, else what Claude Code writes down of it (`said`); none where neither
    /// tells, nor "idle" before its job's CPU is read (T258). A job only its folder gives to one of several chats says nothing of any of them.
    public static func states(_ items: [WorkItem], said: (Int32) -> SessionActivity.State?) -> [Int32: SessionActivity.State] {
        let own = items.filter { $0.owner?.chat == $0.session }, busy = SessionActivity.busySessions(own), unread = SessionActivity.unreadSessions(own)
        return items.filter { $0.kind == .claudeSession }.reduce(into: [:]) { out, chat in
            out[chat.pid] = SessionActivity.state(isBusy: busy.contains(chat.pid), isUnread: unread.contains(chat.pid), said: said(chat.pid))
        }
    }

    /// Arguments with the Mac's slashes, as `ActiveWork.scriptName` reads paths.
    static func slashed(_ arguments: [String]?) -> [String]? { arguments?.map { $0.replacingOccurrences(of: "\\", with: "/") } }

    /// The parent, unless its pid was reused by a process younger than the child (Windows does not re-parent orphans).
    public static func parent(of p: WinProcess, in byPID: [Int32: WinProcess]) -> WinProcess? {
        guard p.ppid != p.pid, let up = byPID[p.ppid] else { return nil }
        if up.isYounger(than: p) { return nil }
        return up
    }

    /// A pid's parent by `parent(of:in:)`, nil for a pid not listed (T117: a GPU user traced up to the gate job it
    /// runs under, `GPUUse.seen`'s `parent`).
    public static func parentPID(in processes: [WinProcess]) -> (Int32) -> Int32? {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return { pid in byPID[pid].flatMap { parent(of: $0, in: byPID) }?.pid }
    }

    /// The Claude Code session a process runs under, the outermost of these; nil when none stands above it.
    public static func session(above pid: Int32, among sessions: Set<Int32>, in processes: [WinProcess]) -> Int32? {
        let up = parentPID(in: processes)
        var cur = up(pid), found: Int32?
        for _ in 0..<ActiveWork.depth {  // bounded, like every walk up the tree
            guard let c = cur else { break }
            if sessions.contains(c) { found = c }
            cur = up(c)
        }
        return found
    }

    /// These processes and every one above them: what a job runs in. Quitting the terminal or the editor over a session or a
    /// job ends it (T203, the Mac's `RunningList.hosts`).
    public static func hosts(_ pids: Set<Int32>, in processes: [WinProcess]) -> Set<Int32> {
        let up = parentPID(in: processes)
        var out = pids
        for pid in pids {
            var cur = up(pid)
            for _ in 0..<ActiveWork.depth {  // bounded, like every walk up the tree
                guard let c = cur, out.insert(c).inserted else { break }
                cur = up(c)
            }
        }
        return out
    }

    /// A Blender or Unreal runs whose CPU this read could not tell (the list was not read for a while): it may render. The gate takes it for
    /// a render until the next read, or it let a GPU job in beside one at the idle limit (T205).
    public static func mayRender(_ processes: [WinProcess], previous: [Int32: UInt64], interval: TimeInterval) -> Bool {
        processes.contains { p in
            let name = exe(p.path)
            guard !p.isHeld, !p.hasEnded, name == "blender.exe" || name.hasPrefix("unrealeditor") else { return false }
            return interval <= 0 || interval > ActiveWork.maxInterval || previous[p.pid] == nil
        }
    }

    /// The row's process and everything under it that Pause and Stop reach (bounded, children of this user only),
    /// except a subtree another row owns and except `never` (Steinra itself), as the Mac's `ProcessTree.members`:
    /// pausing a Claude Code session must not pause the render it started, which has its own row and its own place in
    /// the run order.
    public static func tree(of root: Int32, in processes: [WinProcess], otherRoots: Set<Int32> = [],
                            never: Set<Int32> = []) -> [Int32] {
        tree(of: root, in: TreeIndex(processes), otherRoots: otherRoots, never: never)
    }

    /// Who uses the processor most, for a job that waits for the laptop to cool (T217, the Mac's `HeatMakers`): the shared rule on Windows'
    /// list, which holds this sign-in's programs - a service's share is not named. Windows' own folder is nobody's project.
    /// - gate: what runs in a job of the gate's goes by that job's name and its own account (T277): of a suite of short programs hardly one is there to be named.
    public static func heatMakers(_ processes: [WinProcess], previous: [Int32: UInt64], interval: TimeInterval, now: Date,
                                  gate: [GateUse] = [], folder: (Int32) -> String?) -> [HeatMaker] {
        let inGate = gate.reduce(into: Set<Int32>()) { $0.formUnion($1.members) }
        let rows = processes.filter { !$0.path.isEmpty && !inGate.contains($0.pid) }.map { p in
            ProcessRow(pid: p.pid, path: displayName(p.path), uid: 0, footprint: 0, cpuNanos: p.cpuNanos, started: p.started)
        }
        let others = HeatMakers.top(rows, previous: previous, interval: interval, now: now) { pid in folder(pid).flatMap { isWindows($0 + "\\") ? nil : $0 } }
        let jobs = gate.filter { $0.percent >= HeatMakers.minPercent }.map { HeatMaker(name: $0.name, count: 1, percent: $0.percent, folder: $0.folder) }
        return Array((others + jobs).sorted { ($1.percent, $0.name) < ($0.percent, $1.name) }.prefix(HeatMakers.maxListed))
    }

    /// One of the gate's running jobs as `heatMakers` names it. - percent: without the jobs asked inside it. - folder: where it was asked from.
    public struct GateUse {
        var name: String, percent: Double, members: Set<Int32>, folder: String?
        public init(name: String, percent: Double, members: Set<Int32>, folder: String?) { self.name = name; self.percent = percent; self.members = members; self.folder = folder }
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
                if byPID[pid]?.isYounger(than: c) == true { continue }
                out.append(c.pid)
                queue.append(c.pid)
            }
        }
        return out
    }

    /// The Claude Code CLI: the desktop app's `...\claude-code\<ver>\<hash>\claude.exe` (measured) or the installer's
    /// `~\.local\bin\claude.exe`, winget's `Anthropic.ClaudeCode_…`, the VS Code extension's `anthropic.claude-code-<ver>` and the Agent
    /// SDK's own copy (these three not measured here); never the Claude app's own `Claude.exe`.
    static func isClaudeCode(_ path: String) -> Bool {
        let low = path.lowercased()
        guard exe(low) == "claude.exe", !isClaudeApp(path) else { return false }
        return ["claude-code", "claudecode", "claude_agent_sdk", "\\.local\\bin\\"].contains { low.contains($0) }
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

    /// `isClaudeCode`, and the CLI npm installs: `node.exe ...\node_modules\@anthropic-ai\claude-code\cli.js`.
    public static func isClaude(_ p: WinProcess, arguments: (Int32) -> [String]?) -> Bool {
        if isClaudeCode(p.path) { return true }
        guard ["node.exe", "bun.exe"].contains(exe(p.path)), let script = arguments(p.pid)?.dropFirst().first(where: { !$0.hasPrefix("-") }) else { return false }
        return script.replacingOccurrences(of: "\\", with: "/").lowercased().contains("/@anthropic-ai/claude-code/")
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
            return ActiveWork.scriptName(slashed(arguments(p.pid)), runner: ActiveWork.runners.contains(stem.lowercased())) ?? stem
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
    public static func displayName(_ path: String) -> String {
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
