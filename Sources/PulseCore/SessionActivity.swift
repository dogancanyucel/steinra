import Foundation

/// Whether a Claude Code session is working now or has finished its turn and waits for the owner (T28, owner,
/// 2026-11-16: *"I could not tell whether the other, older sessions are marked as finished"* — ten sessions were listed alike,
/// working or not).
///
/// The signal is the session's transcript: Claude Code appends to `~/.claude/projects/<folder>/<id>.jsonl` at every
/// step (each message, tool call and result). CPU was measured and ruled out: over one minute a working session used
/// 0.33 s and a waiting one 0.77 s (2026-11-16). A process's arguments were ruled out too: the desktop app passes
/// `--resume=<id>` only to resumed sessions, so a new session's transcript cannot be named from them.
public enum SessionActivity {
    public enum State: Equatable, Sendable {
        case working
        /// No step written since `since`: the turn is over (or the session has done nothing since it started).
        case idle(since: Date)
    }

    /// A transcript written within this window is a working session. A long model reply can leave the transcript
    /// quiet for a minute or two; three minutes keeps such a turn "working".
    public static let activeWindow: TimeInterval = 180

    /// A command under a session at or above this CPU makes the session busy. A process left behind idles at 0 %: a
    /// Gradle daemon a session started sat at 0 % for 24 minutes and kept its session "working" (2026-11-16).
    public static let busyCommandPercent = 1.0

    /// The sessions with work running under them now: a render, or a command (or a render row between its renders) using the CPU. A command whose CPU is not
    /// read yet does not count; the transcript decides.
    public static func busySessions(_ work: [WorkItem]) -> Set<Int32> {
        Set(work.filter { ($0.kind == .render && !$0.isBetweenRenders) || ($0.kind.joinsOrder && ($0.cpuPercent ?? 0) >= busyCommandPercent) }
            .compactMap(\.session))
    }

    /// The rows My jobs lists: every row but a Claude Code session that is idle (owner, 2026-11-16: *"bos duran
    /// agentlar gozukmesin"* — a session waiting for the owner is not running work). A session whose state is unknown
    /// stays (unknown is not idle), and so does a paused one: its Resume button lives on its row.
    public static func listed(_ work: [WorkItem], states: [Int32: State]) -> [WorkItem] {
        work.filter { w in
            guard w.kind == .claudeSession, !w.isPaused, case .idle = states[w.pid] else { return true }
            return false
        }
    }

    /// Claude Code's folder name for a working folder: every character but a letter or a digit becomes "-"
    /// ("/Users/o/Projects/Macos Optimization" → "-Users-o-Projects-Macos-Optimization"; measured on 25 folders).
    public static func transcriptFolderName(_ folder: String) -> String {
        String(folder.unicodeScalars.map { ($0.properties.isAlphabetic && $0.isASCII) || ("0"..."9").contains($0) ? Character($0) : "-" })
    }

    /// - sessions: the Claude Code rows (`folder` and `started` are read from them).
    /// - busy: sessions with a command or render running under them — working whatever the transcript says.
    /// - writes: the last-write times of a folder's transcripts, newest first; nil when the folder cannot be read.
    /// A session whose state cannot be told is left out (no tag), never shown as idle: two sessions in one folder with
    /// only one transcript moving cannot be told apart.
    public static func states(_ sessions: [WorkItem], busy: Set<Int32>, now: Date,
                              writes: (String) -> [Date]?) -> [Int32: State] {
        var out: [Int32: State] = [:]
        let byFolder = Dictionary(grouping: sessions.filter { $0.kind == .claudeSession }, by: { $0.folder })
        for (folder, rows) in byFolder {
            let free = rows.filter { !busy.contains($0.pid) }
            for r in rows where busy.contains(r.pid) { out[r.pid] = .working }
            guard !free.isEmpty, let folder, let times = writes(folder) else { continue }
            // One transcript per live session at most: the newest ones are theirs (a /clear starts a new file, and the
            // new one is the newest).
            let theirs = Array(times.prefix(rows.count))
            let active = theirs.filter { $0.isWithin(activeWindow, of: now) }.count
            let idleSince: (WorkItem) -> Date? = { r in
                // Nothing written since the process started: quiet since its start.
                switch (theirs.first, r.started) {
                case let (w?, s?): return max(w, s)
                case let (w?, nil): return w
                case let (nil, s?): return s
                case (nil, nil): return nil
                }
            }
            // A busy session may or may not be writing (a long build keeps it quiet), so the moving transcripts that
            // belong to the free sessions are only known as a range.
            let busyCount = rows.count - free.count
            let fewest = max(0, active - busyCount), most = min(active, free.count)
            if most == 0 {
                for r in free { if let since = idleSince(r) { out[r.pid] = .idle(since: since) } }
            } else if fewest == free.count {
                for r in free { out[r.pid] = .working }
            }
            // Otherwise some of them work and some wait, and nothing says which: no tag.
        }
        return out
    }
}

/// The four numbers at the top of My jobs, counted from the same rows the page lists below them (T28: "Jobs running 0"
/// and "Paused sessions 0" stood over two running commands and ten sessions, because they counted only heavy-run's
/// and the heavy-guard's files).
public struct JobTileCounts: Equatable, Sendable {
    public var running: Int
    public var renders: Int
    public var paused: Int

    /// One job is often seen three ways — a heavy-run reservation, a gate job and a command row are the same process
    /// (measured 2026-11-17: `steinra run … -- heavy-run.sh run … -- prefer.py` was counted three times, and two
    /// agents' jobs still waiting for the gate were counted as running: "Jobs running 8" over 4 running jobs). So the
    /// running and paused tiles count processes by pid, each once; a render counts only as a render.
    /// - reservations: the pids of the jobs running under heavy-run (heavy-run's own process — the command row's pid
    ///   when a shell or the gate started it).
    /// - gateRunning: the jobs the gate started for agents (`steinra run`, the MCP `run_job`); `paused` = paused by the
    ///   conductor or the owner. One whose process is not written yet (pid nil) counts on its own.
    /// - wrapperRenders / pausedWrapperRenders: the pids of render-run's renders (its bash, also the gate's job when
    ///   the gate started render-run), and of those of them paused.
    /// - guardPaused: sessions the heavy-guard paused while a heavy job runs.
    /// - work: the process list's rows (commands, renders, sessions, the Claude app).
    public init(reservations: [Int32], gateRunning: [GateState.Job] = [], wrapperRenders: [Int32], pausedWrapperRenders: [Int32],
                guardPaused: Int, work: [WorkItem]) {
        // A pid inside a row's tree or pipeline is that row's job.
        var rowOf: [Int32: Int32] = [:]
        for w in work { for pid in w.treePIDs + w.pipeline + (w.wrapper.map { [$0] } ?? []) { rowOf[pid] = w.pid } }
        func job(_ pid: Int32) -> Int32 { rowOf[pid] ?? pid }
        let renderPIDs = Set(work.filter { $0.kind == .render }.map(\.pid)).union(wrapperRenders.map(job))
        var pausedPIDs = Set(work.filter(\.isPaused).map(\.pid)).union(pausedWrapperRenders.map(job))
        var runningPIDs = Set(work.filter { $0.kind == .command }.map(\.pid)).union(reservations.map(job))
        var gateUnwritten = 0, written: Set<Int32> = []
        for g in gateRunning {
            guard let pid = g.pid else { gateUnwritten += 1; continue }
            written.insert(job(pid))
            if g.paused { pausedPIDs.insert(job(pid)) } else { runningPIDs.insert(job(pid)) }
        }
        // The process list shows a gate job from the first read, up to a look before the gate's state has its pid: that
        // row and the pidless entry are one job.
        let ahead = work.filter { $0.viaGate && !written.contains($0.pid) }.count
        gateUnwritten = max(0, gateUnwritten - ahead)
        running = runningPIDs.subtracting(pausedPIDs).subtracting(renderPIDs).count + gateUnwritten
        renders = renderPIDs.count
        paused = guardPaused + pausedPIDs.count
    }
}
