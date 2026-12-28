import Foundation

/// Whether a Claude Code session is working now or has finished its turn and waits for the owner (T28, owner,
/// 2026-11-16: *"I could not tell whether the other, older sessions are marked as finished"* — ten sessions were listed alike,
/// working or not).
///
/// Claude Code says it itself in the file it keeps for each session that runs (`State.init(sessionFile:)`, T245). Where that says neither, the signal is the
/// session's transcript: Claude Code appends to `~/.claude/projects/<folder>/<id>.jsonl` at every step (each message, tool call and result). CPU was measured and ruled out: over one minute a working session used
/// 0.33 s and a waiting one 0.77 s (2026-11-16). A process's arguments were ruled out too: the desktop app passes
/// `--resume=<id>` only to resumed sessions, so a new session's transcript cannot be named from them.
public enum SessionActivity {
    public enum State: Equatable, Sendable {
        case working
        /// No step written since `since`: the turn is over (or the session has done nothing since it started).
        case idle(since: Date)

        /// `status` of a session's own file, written at each change; on 2026-12-23 it agreed with the transcripts of all seven chats. A third word, `waiting`, stood in
        /// one that had asked him something: that one, like any word not known, is no state here.
        public init?(sessionFile json: [String: Any]) {
            switch json["status"] as? String {
            case "busy": self = .working  // not words: what the file says
            case "idle":  // not words: what the file says
                guard let at = (json["statusUpdatedAt"] as? NSNumber)?.doubleValue else { return nil }
                self = .idle(since: Date(timeIntervalSince1970: at / 1000))
            default: return nil
            }
        }
    }

    /// A transcript written within this window is a working session. A long model reply can leave the transcript
    /// quiet for a minute or two; three minutes keeps such a turn "working".
    public static let activeWindow: TimeInterval = 180

    /// A command under a session at or above this CPU makes the session busy. A process left behind idles at 0 %: a
    /// Gradle daemon a session started sat at 0 % for 24 minutes and kept its session "working" (2026-11-16).
    public static let busyCommandPercent = 1.0

    /// The sessions with work running under them now: a render, or a command (or a render row between its renders) using the CPU. A command whose CPU is not
    /// read yet does not count (`unreadSessions`). One that outlived its shell is its chat's when it says so itself (`isOwnerSure`), never by its folder.
    public static func busySessions(_ work: [WorkItem]) -> Set<Int32> {
        sessions(of: work) { isRendering($0) || ($0.kind.joinsOrder && ($0.cpuPercent ?? 0) >= busyCommandPercent) }
    }

    /// The sessions with a command whose CPU is not read yet, as every one's is on the first read after the page opened: whether it works nobody can say, and the chat's own
    /// "idle", written as its turn ended with the job left running, stood on its card for that moment (T258).
    public static func unreadSessions(_ work: [WorkItem]) -> Set<Int32> {
        sessions(of: work) { !isRendering($0) && $0.kind.joinsOrder && $0.cpuPercent == nil }
    }

    private static func isRendering(_ w: WorkItem) -> Bool { w.kind == .render && !w.isBetweenRenders }
    private static func sessions(of work: [WorkItem], where counts: (WorkItem) -> Bool) -> Set<Int32> {
        Set(work.filter { !$0.hasEnded && counts($0) }.compactMap { $0.session ?? ($0.isOwnerSure ? $0.owner?.chat : nil) })
    }

    /// What a chat's state is by its jobs and its own word. - isUnread: one of its commands may work (`unreadSessions`): then it is not idle, only "nobody can say".
    static func state(isBusy: Bool, isUnread: Bool, said: State?) -> State? {
        if isBusy { return .working }
        if isUnread, case .idle = said { return nil }
        return said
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
    /// - busy: sessions with a command or render running under them — working whatever the transcript says. - unread: those a command of which may work (`unreadSessions`).
    /// - said: what Claude Code writes down of a session itself (`ChatNames.state`); its transcript is asked only where this is nil.
    /// - writes: the last-write times of a folder's transcripts, newest first; nil when the folder cannot be read.
    /// A session whose state cannot be told is left out (no tag), never shown as idle: two sessions in one folder with
    /// only one transcript moving cannot be told apart.
    public static func states(_ sessions: [WorkItem], busy: Set<Int32>, unread: Set<Int32> = [], now: Date, said: (Int32) -> State? = { _ in nil },
                              writes: (String) -> [Date]?) -> [Int32: State] {
        var out: [Int32: State] = [:]
        let byFolder = Dictionary(grouping: sessions.filter { $0.kind == .claudeSession }, by: { $0.folder })
        for (folder, rows) in byFolder {
            for r in rows { out[r.pid] = state(isBusy: busy.contains(r.pid), isUnread: unread.contains(r.pid), said: said(r.pid)) }
            // Its transcript stood still since its turn ended too: no word on a command left running.
            let free = rows.filter { out[$0.pid] == nil && !unread.contains($0.pid) }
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
            // A session told already may or may not be writing (a long build keeps it quiet, one just done wrote a moment ago), so the moving
            // transcripts that belong to the free sessions are only known as a range.
            let toldCount = rows.count - free.count
            let fewest = max(0, active - toldCount), most = min(active, free.count)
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
