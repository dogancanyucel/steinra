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
    static let jobPrograms: Set<String> = ["pwsh", "wt", "python", "pythonw", "node", "java", "javaw", "code"]

    /// - Parameters:
    ///   - windowsFolder: `GetWindowsDirectoryW`, e.g. `C:\WINDOWS`; a program inside it is Windows' own.
    ///   - ownName: Steinra's own executable name.
    /// - Returns: every program with its Quit and note, in the order given.
    public static func rows(_ programs: [WinProgram], windowsFolder: String, ownName: String) -> [Row] {
        let suggested = Set(FreeUpPlanner.plan(programs.compactMap { p -> Candidate? in
            guard quitNote(p, windowsFolder: windowsFolder, ownName: ownName).canQuit,
                  !jobPrograms.contains(p.plainName) else { return nil }
            return candidate(p)
        }).suggestions.map(\.appPath))
        return programs.map { p in
            let (canQuit, note) = quitNote(p, windowsFolder: windowsFolder, ownName: ownName)
            let isSuggested = canQuit && suggested.contains(key(p))
            return Row(program: p, canQuit: canQuit, note: isSuggested ? .suggested : note)
        }
    }

    /// What the suggestions would give back, for the "Could free" figure.
    public static func freedBytes(_ rows: [Row]) -> UInt64 {
        rows.filter { $0.note == .suggested }.reduce(0) { $0 + $1.program.bytes }
    }

    static func quitNote(_ p: WinProgram, windowsFolder: String, ownName: String) -> (canQuit: Bool, note: Note?) {
        if p.name.lowercased() == ownName.lowercased() { return (false, .keptRunning) }
        if p.plainName == "claude" { return (false, .endsClaudeSessions) }
        // An unreadable path cannot be told from Windows' own, so it gets no Quit (unknown is not safe).
        guard !p.path.isEmpty else { return (false, .keptRunning) }
        if isInside(p.path, folder: windowsFolder) || p.plainName == "explorer" { return (false, .partOfWindows) }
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

    /// How a Quit ended, from the program's processes when Quit was confirmed and those running now under its name.
    /// A process id that is new is a copy something started again (`QuitOutcome.cameBack`); Windows may reuse an
    /// ended process's id, which reads as still open - the owner then presses Quit again, never a wrong "quit".
    public static func outcome(asked: [UInt32], runningNow: [UInt32]) -> QuitOutcome {
        let before = Set(asked), now = Set(runningNow)
        if !before.isDisjoint(with: now) { return .stillOpen }
        return now.isEmpty ? .gone : .cameBack
    }

    /// Where a Quit's answer shows (T51-msg): beside the rows on screen that are the program it was asked of, by name
    /// as Windows' names compare, so it sits where the owner pressed Quit even when that row is far down the page.
    /// Empty means no row shows it (the program ended, or its row is folded away): the answer goes to the page top.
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
