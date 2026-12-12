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
    /// Shells whose child is a command (Git Bash's bash, cmd, Windows PowerShell, PowerShell 7).
    static let shells: Set<String> = ["bash.exe", "sh.exe", "zsh.exe", "cmd.exe", "powershell.exe", "pwsh.exe"]
    /// Console plumbing a shell starts beside its command: never a job.
    static let plumbing: Set<String> = ["conhost.exe", "openconsole.exe"]
    /// A shell directly under one of these was opened by the owner: its commands are "Terminal"'s.
    static let terminals: Set<String> = ["windowsterminal.exe", "explorer.exe"]
    /// The gate's client (`steinra.exe run`, `steinra.exe mcp`; T51 part 4), the Mac's `ActiveWork.relays`: never a
    /// row - while it waits it runs nothing, and the gate's waiting list shows the job. The process it started is the
    /// job's one row (`viaGate`, named as the agent named it), whatever runs deeper in that tree.
    static let relays: Set<String> = ["steinra.exe"]

    public static func isRelay(_ path: String) -> Bool { relays.contains(exe(path)) }

    /// - gateNames: the gate's running jobs by their process's pid -> the name the agent gave ("ue-render-shot-12").
    /// - gateMembers: the gate's running jobs by their process's pid -> the pids in that job's job object
    ///   (`GateJobObject`), which hold a process whose parent chain broke on the way (T123).
    public static func find(_ processes: [WinProcess], previous: [Int32: UInt64], interval: TimeInterval, now: Date = Date(),
                            ownPID: Int32 = -1, cwd: (Int32) -> String?, arguments: (Int32) -> [String]? = { _ in nil },
                            gateNames: [Int32: String] = [:], gateMembers: [Int32: Set<Int32>] = [:])
        -> [WorkItem]
    {
        let inGateJob = GateJobObject.roots(gateMembers)
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        func cpu(_ p: WinProcess) -> Double? {
            guard interval > 0, let before = previous[p.pid], p.cpuNanos >= before else { return nil }
            return Double(p.cpuNanos - before) / (interval * 1e9) * 100
        }
        func parent(_ p: WinProcess) -> WinProcess? { WinWork.parent(of: p, in: byPID) }
        func ancestors(_ p: WinProcess) -> [WinProcess] {
            var out: [WinProcess] = [], cur = parent(p)
            while let c = cur, out.count < 12 {  // bounded: a pid loop never hangs the page
                out.append(c)
                cur = parent(c)
            }
            return out
        }
        var folders: [Int32: String?] = [:]
        func folder(_ pid: Int32) -> String? {
            if let f = folders[pid] { return f }
            let f = cwd(pid)
            folders[pid] = f
            return f
        }
        func isSession(_ p: WinProcess) -> Bool { isClaudeCode(p.path) && !ancestors(p).contains { isClaudeCode($0.path) } }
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
                if isClaudeCode(c.path) {
                    let outer = ([c] + ancestors(c)).last { isClaudeCode($0.path) } ?? c
                    return (tag(outer), outer.pid, false)
                }
                if terminals.contains(exe(c.path)), shells.contains(exe(below.path)) { return ("Terminal", nil, false) }  // not words: what Windows calls it
                if starter == nil { starter = starterName(c, arguments: arguments) }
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
        func isRender(_ p: WinProcess) -> Bool {
            let name = exe(p.path)
            return name == "ffmpeg.exe"
                || ((name == "blender.exe" || name.hasPrefix("unrealeditor")) && (p.isSuspended || (cpu(p) ?? 0) >= ActiveWork.busyPercent))
        }

        var items: [WorkItem] = []
        var app: WorkItem?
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
                let tree = Set(tree(of: p.pid, in: processes)).union(gateMembers[p.pid] ?? [])
                let renders = processes.contains { tree.contains($0.pid) && isRender($0) }
                let from = origin(client)
                items.append(WorkItem(kind: renders ? .render : .command, name: gateNames[p.pid] ?? displayName(p.path),
                                      detail: from.text, cpuPercent: cpu(p), bytes: p.bytes, started: p.started, pid: p.pid,
                                      session: from.session, viaGate: true))
                continue
            }
            // Deeper in a gate job: its row is the job's - by the chain, or by the job object when the chain broke.
            if up.contains(where: { isRelay($0.path) }) || inGateJob[p.pid] != nil { continue }
            if isClaudeCode(p.path) {
                guard isSession(p) else { continue }
                items.append(WorkItem(kind: .claudeSession, name: "Claude Code", detail: folder(p.pid).map(lastPart) ?? "",  // not words: a product's name
                                      cpuPercent: cpu(p), bytes: p.bytes, started: p.started, pid: p.pid, folder: folder(p.pid)))
            } else if isClaudeApp(p.path) {
                // One row for the app and its helpers; the outermost process gives the pid and the start time.
                var row = app ?? WorkItem(kind: .claudeApp, name: "Claude", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: p.pid)  // not words: a product's name
                row.bytes += p.bytes
                if let c = cpu(p) { row.cpuPercent = (row.cpuPercent ?? 0) + c }
                if !(parent(p).map { isClaudeApp($0.path) } ?? false) { row.pid = p.pid; row.started = p.started }
                app = row
            } else if isRender(p) {
                let from = origin(p)
                items.append(WorkItem(kind: .render, name: displayName(p.path), detail: from.text, cpuPercent: cpu(p),
                                      bytes: p.bytes, started: p.started, pid: p.pid, session: from.session))
            } else if !shells.contains(name), !plumbing.contains(name), let up = parent(p), shells.contains(exe(up.path)) {
                // A command a shell started; one younger than `minCommandAge` is a session's quick `grep`, gone before
                // the next read.
                // Claude Code's own hook wrapper (bg-guard) is the session's machinery around a job, not a job.
                guard !isSessionMachinery(p, arguments: arguments) else { continue }
                let from = origin(p)
                if !from.text.isEmpty, p.started.map({ now.timeIntervalSince($0) >= ActiveWork.minCommandAge }) ?? true {
                    items.append(WorkItem(kind: .command, name: displayName(p.path), detail: from.text, cpuPercent: cpu(p),
                                          bytes: p.bytes, started: p.started, pid: p.pid, session: from.session,
                                          byAppOrAgent: from.byApp))
                }
            }
        }
        if let app { items.append(app) }
        let suspended = Set(processes.filter(\.isSuspended).map(\.pid))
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
        guard !never.contains(root) else { return [] }
        var children: [Int32: [WinProcess]] = [:]
        for p in processes where p.pid != p.ppid { children[p.ppid, default: []].append(p) }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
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
    static func isClaudeApp(_ path: String) -> Bool {
        let low = path.lowercased()
        return exe(low) == "claude.exe" && (low.contains("\\windowsapps\\claude_") || low.contains("\\anthropicclaude\\"))
    }

    /// What started a command when no session or terminal did: an interpreter's script (`python agent.py` -> "agent"),
    /// else the program's name. nil for a shell, plumbing, Windows' own programs, the Claude app (its helpers are its
    /// row) and an unread path.
    static func starterName(_ p: WinProcess, arguments: (Int32) -> [String]?) -> String? {
        let name = exe(p.path)
        guard !p.path.isEmpty, !shells.contains(name), !plumbing.contains(name), !isClaudeApp(p.path),
              !isWindows(p.path), !terminals.contains(name), !relays.contains(name) else { return nil }
        guard !isSessionMachinery(p, arguments: arguments) else { return nil }
        let stem = displayName(p.path)
        if ActiveWork.isInterpreter(stem) {
            let args = arguments(p.pid)?.map { $0.replacingOccurrences(of: "\\", with: "/") }
            return ActiveWork.scriptName(args, runner: ActiveWork.runners.contains(stem.lowercased())) ?? stem
        }
        return stem
    }

    /// Claude Code's own hooks (bg-guard, quiet-run) run from the user's `.claude` folder and start a session's
    /// background jobs, then detach: they are the session's machinery - neither a job's starter (measured: every
    /// background job on the laptop read "bg_guard" until 2026-11-28) nor a job of their own (the wrapper was listed as
    /// "python3", with Pause and Start an order, until the same day's part 3 check).
    static func isSessionMachinery(_ p: WinProcess, arguments: (Int32) -> [String]?) -> Bool {
        if p.path.lowercased().contains("\\.claude\\") { return true }
        guard ActiveWork.isInterpreter(displayName(p.path)) else { return false }
        return arguments(p.pid)?.contains { $0.replacingOccurrences(of: "\\", with: "/").lowercased().contains("/.claude/") } == true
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
