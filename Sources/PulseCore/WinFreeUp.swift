/// Free up memory on Windows (T51): which running programs get a Quit, which are suggested, and how a Quit ended.
/// Pure facts in, decisions out, so the rule is tested on both machines; PulseWinProbes reads the facts and
/// PulseText words the notes. The Mac's `RunningList` and `FreeUpPlanner` hold the same owner rules (2026-11-12:
/// nothing closed without a confirmation, never a system process) for macOS's facts.

/// One program as Windows shows it: every process with that executable name, summed.
public struct WinProgram: Sendable, Equatable {
    public var name: String
    /// The first readable executable path; empty when Windows gave none.
    public var path: String
    public var pids: [UInt32]
    /// The private working set, Task Manager's "Memory" column.
    public var bytes: UInt64
    /// One of its processes owns a visible top-level window - the only thing a normal quit (`WM_CLOSE`) can reach.
    public var hasWindow: Bool
    /// One of its windows is the foreground one: the program in use.
    public var isForeground: Bool
    /// Each process's start (seconds since 1970) as read with it: Windows reuses an ended process's id, and a quit or
    /// force quit confirmed minutes later acts only on the process that still has its start (T202, G3-3).
    public var starts: [UInt32: Double] = [:]

    /// One process of the program. Two programs, or two versions of one, may have one executable name.
    public struct Process: Sendable, Equatable {
        /// Empty when Windows gave none.
        public var path: String
        public var bytes: UInt64
        public var hasWindow: Bool
        public init(path: String, bytes: UInt64, hasWindow: Bool) { self.path = path; self.bytes = bytes; self.hasWindow = hasWindow }
    }
    public var each: [UInt32: Process] = [:]
    /// The processes of the same name that `part` left out: still running after a quit, they are not this program come back.
    public var others: Set<UInt32> = []
    /// The folder that tells it from another maker's program of the same file name that runs beside it; nil when its name does.
    public var folder: String?
    /// Its name where it stands beside others.
    public var label: String { folder.map { name + " · " + $0 } ?? name }

    /// Every place a process of it runs from, each once.
    public var places: [String] {
        var seen = Set<String>()
        return ([path] + pids.compactMap { each[$0]?.path }).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// One program for each place it runs from, told apart by the folder nearest to the file that differs. A process Windows gives no path for is nobody's.
    public var byPlace: [WinProgram] {
        guard !each.isEmpty else { return [self] }
        let all = places
        func folders(_ path: String) -> [String] { path.split(separator: "\\").dropLast().reversed().map(String.init) }
        return all.compactMap { place in
            var one = part { $0.lowercased() == place.lowercased() }
            let mine = folders(place), rest = all.filter { $0 != place }.map(folders)
            if !rest.isEmpty {
                one?.folder = mine.indices.first { i in rest.allSatisfy { i >= $0.count || $0[i].lowercased() != mine[i].lowercased() } }.map { mine[$0] } ?? place
            }
            return one
        }
    }

    /// The processes that run from a place `isMine` names; nil when none does. A page that found a program by its folder quit
    /// every program of that name: Quit now on one vendor's launcher.exe closed another's too (T211, the Mac's T206).
    public func part(_ isMine: (String) -> Bool) -> WinProgram? {
        guard !each.isEmpty else { return isMine(path) ? self : nil }
        let mine = pids.filter { each[$0].map { !$0.path.isEmpty && isMine($0.path) } ?? false }
        guard let first = mine.first, let place = each[first]?.path else { return nil }
        guard mine.count < pids.count else { return self }
        var out = self
        out.path = place
        out.pids = mine
        out.others = others.union(Set(pids).subtracting(mine))
        out.each = each.filter { mine.contains($0.key) }
        out.starts = starts.filter { mine.contains($0.key) }
        out.bytes = out.each.values.reduce(0) { $0 + $1.bytes }
        out.hasWindow = out.each.values.contains(where: \.hasWindow)
        return out
    }

    public init(name: String, path: String, pids: [UInt32], bytes: UInt64, hasWindow: Bool, isForeground: Bool) {
        self.name = name; self.path = path; self.pids = pids; self.bytes = bytes
        self.hasWindow = hasWindow; self.isForeground = isForeground
    }

    /// The name without ".exe", as `FreeUpPlanner` matches names ("claude", "blender").
    public var plainName: String {
        let lower = name.lowercased()
        return lower.hasSuffix(".exe") ? String(lower.dropLast(4)) : lower
    }
}

public enum WinFreeUp {
    /// Why a program has no Quit, or what to know before it. PulseText writes the words.
    public enum Note: Sendable, Equatable {
        case suggested, keptRunning, endsClaudeSessions, partOfWindows, noWindow, mayRunAJob
    }

    public struct Row: Sendable, Equatable {
        public var program: WinProgram
        public var canQuit: Bool
        public var note: Note?
    }

    /// Programs that may hold one of the owner's jobs: Quit stays (a normal quit lets them ask to save), but they are
    /// never suggested. `FreeUpPlanner.isProtected` already keeps out names holding "blender", "unreal" and
    /// "terminal" (Windows Terminal); these are Windows' own shells and runtimes outside the Windows folder.
    /// The terminals are My jobs' own list (Rio, added there alone, was suggested with vim in it: T223), and the editors with a terminal inside:
    /// Cursor or Rider was suggested with an agent or a build in it (T203, the Mac's a0b6a4d3).
    static let jobPrograms: Set<String> = Set(WinWork.terminals.map { String($0.dropLast(4)) }).subtracting(["explorer"])
        .union(["pwsh", "wt", "python", "pythonw", "node", "java", "javaw", "code", "cursor", "windsurf", "zed", "vscodium", "antigravity",  // not words: programs' names
                "idea64", "pycharm64", "webstorm64", "rider64", "clion64", "studio64", "devenv", "phpstorm64", "goland64", "rustrover64", "rubymine64", "datagrip64"])  // not words: programs' names

    /// - Parameters:
    ///   - windowsFolder: `GetWindowsDirectoryW`, e.g. `C:\WINDOWS`; a program inside it is Windows' own.
    ///   - ownName: Steinra's own executable name.
    ///   - hosts: the processes My jobs' jobs and sessions run as and under (`WinWork.hosts`): a program holding one keeps
    ///     its Quit and is never suggested, whatever its name (T203). nil: they could not be read, so nothing is suggested - read as none, the
    ///     terminal over a session was (T223).
    /// - Returns: every program with its Quit and note, in the order given.
    public static func rows(_ programs: [WinProgram], windowsFolder: String, ownName: String, hosts known: Set<UInt32>? = []) -> [Row] {
        let hosts = known ?? []
        let suggested = known == nil ? [] : Set(FreeUpPlanner.plan(programs.compactMap { p -> Candidate? in
            guard quitNote(p, windowsFolder: windowsFolder, ownName: ownName).canQuit,
                  !jobPrograms.contains(p.plainName), hosts.isDisjoint(with: p.pids) else { return nil }
            return candidate(p)
        }).suggestions.map(\.appPath))
        return programs.map { p in
            let (canQuit, note) = quitNote(p, windowsFolder: windowsFolder, ownName: ownName)
            let isSuggested = canQuit && suggested.contains(key(p))
            let holdsJob = canQuit && !hosts.isDisjoint(with: p.pids)
            return Row(program: p, canQuit: canQuit, note: isSuggested ? .suggested : holdsJob ? .mayRunAJob : note)
        }
    }

    /// What the suggestions would give back, for the "Could free" figure.
    public static func freedBytes(_ rows: [Row]) -> UInt64 {
        rows.filter { $0.note == .suggested }.reduce(0) { $0 + $1.program.bytes }
    }

    /// A program and how much of its memory Windows has compressed or moved into the page file.
    public struct Paged: Sendable, Equatable {
        public var row: Row, bytes: UInt64
    }

    /// What one process holds there. It is asked every two minutes, and Windows gives the number of one that has ended to another program meanwhile, which stood there with the other
    /// one's gigabytes and a Quit beside them: with its start (`WinProgram.starts`) it is that process alone.
    public struct Held: Sendable, Equatable {
        public var bytes: UInt64, started: Double?
        public init(bytes: UInt64, started: Double? = nil) { self.bytes = bytes; self.started = started }
    }

    /// Whose memory that is, the most first (T301, the Mac's `RunningList.swapped`, T293): Windows brings none of it back by itself; its program does, by using it or by its end.
    /// - held: by process, as `PagedMemory` read it.
    public static func paged(_ rows: [Row], held: [UInt32: Held]) -> [Paged] {
        let all = rows.map { row in
            Paged(row: row, bytes: row.program.pids.reduce(0) { n, pid in n + (held[pid].flatMap { $0.started == row.program.starts[pid] ? $0.bytes : nil } ?? 0) })
        }
        return Array(all.filter { $0.bytes >= RunningList.swapFloor }.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.row.program.name < $1.row.program.name }.prefix(RunningList.swapRows))
    }

    /// What of his runs in a program now, for the question before it goes and once more after his yes (T302): a chat before a job, for with the chat its jobs go too.
    /// - sessions, jobs: `WinWork.hosts` of each; nil while they could not be read: not known, which is not "none".
    public static func work(in p: WinProgram, sessions: Set<UInt32>?, jobs: Set<UInt32>?) -> Note? {
        guard let sessions, let jobs else { return .mayRunAJob }
        if !sessions.isDisjoint(with: p.pids) { return .endsClaudeSessions }
        return jobs.isDisjoint(with: p.pids) ? nil : .mayRunAJob
    }

    static func quitNote(_ p: WinProgram, windowsFolder: String, ownName: String) -> (canQuit: Bool, note: Note?) {
        if p.name.lowercased() == ownName.lowercased() { return (false, .keptRunning) }
        if p.plainName == "claude" { return (false, .endsClaudeSessions) }
        // An unreadable path cannot be told from Windows' own, so it gets no Quit (unknown is not safe).
        guard !p.path.isEmpty else { return (false, .keptRunning) }
        // Any place of it: a program with Windows' own ssh.exe beside it went by the first one's, and Force Quit reached Windows' (T223).
        if p.places.contains(where: { isInside($0, folder: windowsFolder) }) || p.plainName == "explorer" { return (false, .partOfWindows) }
        guard p.hasWindow else { return (false, .noWindow) }
        if FreeUpPlanner.isProtected(candidate(p)) || jobPrograms.contains(p.plainName) { return (true, .mayRunAJob) }
        return (true, nil)
    }

    /// The planner's view of a program: its key is the path, so two programs never share a suggestion.
    static func candidate(_ p: WinProgram) -> Candidate {
        Candidate(name: p.plainName, appPath: key(p), bundleID: "", bytes: p.bytes, isFrontmost: p.isForeground)
    }

    static func key(_ p: WinProgram) -> String { p.name.lowercased() }

    /// Windows paths compare without case; `C:\WINDOWS2\x.exe` is not inside `C:\WINDOWS`.
    static func isInside(_ path: String, folder: String) -> Bool {
        let base = folder.lowercased(), lower = path.lowercased()
        guard !base.isEmpty else { return false }
        let slash = base.hasSuffix("\\") ? base : base + "\\"
        return lower.hasPrefix(slash)
    }

    /// What a Force Quit came to: done only when every process that still ran ended. One of two (the other started as administrator) was
    /// told as done, and none left to end as still open (T205; My jobs' T167).
    public enum Forced: Sendable { case done, wasGone, stillOpen }
    public static func forced(ran: Int, ended: Int) -> Forced { ran == 0 ? .wasGone : ended >= ran ? .done : .stillOpen }

    /// How a Quit ended, from the program's processes when Quit was confirmed and those running now under its name.
    /// A process id that is new is a copy something started again (`QuitOutcome.cameBack`); Windows may reuse an
    /// ended process's id, which reads as still open - the owner then presses Quit again, never a wrong "quit".
    public static func outcome(asked: [UInt32], runningNow: [UInt32]) -> QuitOutcome {
        let before = Set(asked), now = Set(runningNow)
        if !before.isDisjoint(with: now) { return .stillOpen }
        return now.isEmpty ? .gone : .cameBack
    }

    /// The processes running now that a Quit of `asked` is judged by: those of its name, without the ones it was not asked of.
    public static func runningNow(_ asked: WinProgram, in programs: [WinProgram]) -> [UInt32] {
        (programs.first { $0.name.lowercased() == asked.name.lowercased() }?.pids ?? []).filter { !asked.others.contains($0) }
    }

    /// The programs in use, by their processes: the foreground window's or, while that is Steinra's own or nobody's (the focus changing hands),
    /// the next one below it that is neither minimized nor hidden. On this page Steinra is always in front, so the program he came from was
    /// suggested (T211). Windows lists the windows that stay on top before every other one: with a video playing in a corner he had come from
    /// that, and Word was suggested again (T223); those count too, a missed suggestion costs nothing.
    /// - below: the windows from the top down.
    public static func inUse(_ foreground: UInt32?, own: UInt32, below: [(pid: UInt32, onScreen: Bool, onTop: Bool)]) -> Set<UInt32> {
        if let foreground, foreground != own { return [foreground] }
        var out = Set<UInt32>()
        for window in below where window.pid != own && window.onScreen {
            out.insert(window.pid)
            if !window.onTop { break }
        }
        return out
    }

    /// Where a Quit's answer shows (T51-msg): beside the rows on screen that are the program it was asked of, by name
    /// as Windows' names compare, so it sits where the owner pressed Quit even when that row is far down the page.
    /// Empty means no row shows it (the program ended, or its row is folded away): the answer goes to the page top.
    /// - asked, shown: on a page where two programs of one executable name are two rows (Open at login, T211), told by their processes: by the
    ///   name the answer stood on both, and Force Quit… on the first of them ended the other (T223).
    public static func answerRows(asked: Set<UInt32>, shown: [[UInt32]]) -> [Int] { shown.indices.filter { !asked.isDisjoint(with: shown[$0]) } }

    public static func answerRows(quitName: String?, shown: [String]) -> [Int] {
        guard let name = quitName?.lowercased(), !name.isEmpty else { return [] }
        return shown.indices.filter { shown[$0].lowercased() == name }
    }
}

/// T111: a Store app of the older kind (UWP - Calculator, the Microsoft Store) draws into a content window of its own
/// process, held inside a frame window that Windows' ApplicationFrameHost owns. The frame is the window on the taskbar,
/// so the app read as windowless (no Quit) and its frame as Windows' own. Measured on the laptop (2026-12-05, Calculator):
/// open, the frame's child content window is CalculatorApp's; minimized, that content window leaves the frame and stands
/// as a top-level window of the same title, and WM_CLOSE to it does nothing (still running 15 s later), while WM_CLOSE to
/// the frame ended the app in 124-141 ms, open or minimized - what the frame's own close button sends.
public enum WinAppFrames {
    public static let frameClass = "ApplicationFrameWindow"  // not words: Windows' window class
    public static let contentClass = "Windows.UI.Core.CoreWindow"  // not words: Windows' window class

    /// One top-level window as the walk reads it.
    public struct Seen: Sendable, Equatable {
        public var id: Int
        public var pid: UInt32
        public var className: String
        public var title: String
        /// Visible, unowned and no tool window: one with a taskbar button.
        public var onTaskbar: Bool
        /// A frame's child content windows' processes.
        public var contentPids: [UInt32]
        public init(id: Int, pid: UInt32, className: String, title: String, onTaskbar: Bool, contentPids: [UInt32] = []) {
            self.id = id; self.pid = pid; self.className = className; self.title = title
            self.onTaskbar = onTaskbar; self.contentPids = contentPids
        }
    }

    public struct Owner: Sendable, Equatable {
        public var id: Int
        public var pid: UInt32
        public init(id: Int, pid: UInt32) { self.id = id; self.pid = pid }
    }

    /// Each taskbar window with the process a normal quit of it closes: a frame stands for the one app whose content it
    /// holds - its child's process, or, minimized, the process of the one content window with its title; a content
    /// window a frame stands for is left out, as closing it does nothing. A frame whose app cannot be told stays its
    /// host's (Windows' own: no Quit), never a guess.
    public static func owners(_ seen: [Seen]) -> [Owner] {
        var framed: [Int: UInt32] = [:]
        for s in seen where s.onTaskbar && s.className == frameClass {
            let inside = Set(s.contentPids.filter { $0 != s.pid })
            if inside.count == 1 { framed[s.id] = inside.first; continue }
            guard inside.isEmpty, !s.title.isEmpty else { continue }
            let named = Set(seen.filter { $0.className == contentClass && $0.title == s.title && $0.pid != s.pid }.map(\.pid))
            if named.count == 1 { framed[s.id] = named.first }
        }
        let apps = Set(framed.values)
        return seen.compactMap { s in
            guard s.onTaskbar, !(s.className == contentClass && apps.contains(s.pid)) else { return nil }
            return Owner(id: s.id, pid: framed[s.id] ?? s.pid)
        }
    }
}
