import Foundation

/// T115 (owner, 2026-12-06: Windows' Game mode takes the Mac's gamer mode, DECISIONS "T115"): the preview frame's two
/// quit lists, Windows' twin of `GamerPick`. Apps = programs with a window Steinra may ask to close (Free up memory's
/// Quit rule, `WinFreeUp.rows`); background = windowless programs outside Windows' folder, which have no window to close,
/// so ending one is a Force Quit behind a second confirmation (HARD RULES). Nothing starts ticked; the lists hold the
/// biggest `GamerPick.shown` each, and the owner's saved choice is matched by path over every program running.
public enum WinGamerPick {
    public struct Lists: Sendable, Equatable {
        public var apps: [WinProgram]
        public var background: [WinProgram]
        public init(apps: [WinProgram], background: [WinProgram]) { self.apps = apps; self.background = background }
        public var all: [WinProgram] { apps + background }
    }

    /// A program's line across runs: its path without case, never a process id (`GamerPick.Saved.ids`).
    public static func id(_ p: WinProgram) -> String { p.path.lowercased() }

    /// The programs' lines: a file name two makers use is two of them, each with its size and its tick. One line for both stood under the first one's
    /// path: ticked by his saved choice, Quit ticked ended the other maker's too, and with that one first his own had no line at all (T223).
    private static func lines(_ rows: [WinFreeUp.Row], windowsFolder: String, ownName: String) -> [WinFreeUp.Row] {
        WinFreeUp.rows(rows.flatMap(\.program.byPlace), windowsFolder: windowsFolder, ownName: ownName)
    }

    /// Whether no job of his runs in it. A program holding one is a job's, listed with its Pause and Stop, never offered for Quit or Force Quit (T202, G3-2: a render's ffmpeg or Git
    /// Bash's bash, not on the name list, was offered, and Force Quit ended every process of that name). Asked again once he has said yes: the question may have stood for minutes, and
    /// what a job began in meanwhile was ended with that job (T277).
    /// - jobPIDs: every process of every My jobs row, sessions too. nil: they could not be read, so nothing is offered (T223).
    public static func isFree(_ p: WinProgram, of jobPIDs: Set<UInt32>?) -> Bool { jobPIDs?.isDisjoint(with: p.pids) ?? false }

    /// The biggest first, and every ticked one: past the eighth place a program of his saved choice was offered at each start of game mode with no line to untick it on (T277).
    /// - jobPIDs: as `isFree` has it.
    public static func lists(_ rows: [WinFreeUp.Row], jobPIDs: Set<UInt32>?, ticked: Set<String> = [], windowsFolder: String, ownName: String) -> Lists {
        let free = lines(rows, windowsFolder: windowsFolder, ownName: ownName).filter { isFree($0.program, of: jobPIDs) }
            .sorted { a, b in (b.program.bytes, a.program.name, a.program.path) < (a.program.bytes, b.program.name, b.program.path) }
        func shown(_ all: [WinFreeUp.Row]) -> [WinProgram] { GamerPick.lines(all.map(\.program), named: ticked, id: id) }
        return Lists(apps: shown(free.filter(\.canQuit)), background: shown(free.filter { isBackground($0) }))
    }

    /// Tick all; once every line is ticked, Untick all, which leaves nothing: a saved line that does not run now stood ticked on, and Save choice kept it (T277).
    public static func tickAll(_ lists: Lists, ticked: Set<String>) -> Set<String> {
        var choice = GamerPick.Choice(ticked: ticked)
        choice.tickAll(lists.all.map(id))
        return choice.ticked
    }

    /// What Save choice keeps: the ticks, and what the frame has closed since game mode began. Its tick goes with the quit and its line with the program, so his choice, quit first
    /// and saved then, was stored empty under the word "Saved" (T277). Not told by its line: a program takes a moment to close, and stands there unticked until the next read.
    public static func saving(ticked: Set<String>, closed: Set<String>) -> [String] { GamerPick.Choice(ticked: ticked, closed: closed).saved.ids }

    /// A press on a line. His untick takes it out of his choice for good, closed by the frame or not.
    public static func toggle(_ id: String, ticked: inout Set<String>, closed: inout Set<String>) {
        var choice = GamerPick.Choice(ticked: ticked, closed: closed)
        choice.toggle(id)
        (ticked, closed) = (choice.ticked, choice.closed)
    }

    /// A windowless program the owner may end from the frame: not Windows' own, Steinra, Claude or a nameless one
    /// (`WinFreeUp.quitNote` gives those other notes), not a program that may hold one of his jobs (they are listed as
    /// jobs, with Pause and Stop), and not one game mode keeps at its own priority - a launcher or anti-cheat ended
    /// mid-game ends the game, and voice and capture are what he uses while he plays (`WinGameMode.keepNormal`).
    static func isBackground(_ row: WinFreeUp.Row) -> Bool {
        let p = row.program
        guard row.note == .noWindow, !WinFreeUp.jobPrograms.contains(p.plainName),
              !FreeUpPlanner.isProtected(WinFreeUp.candidate(p)) else { return false }
        let file = (p.path.split(separator: "\\").last.map(String.init) ?? p.name).lowercased()
        return !WinGameMode.keepNormal.contains(file) && !WinGameMode.keepNormalPrefixes.contains(where: file.hasPrefix)
    }

    /// What Quit ticked asks: the ticked lines still on the lists, apps first.
    public static func chosen(_ lists: Lists, ticked: Set<String>) -> (apps: [WinProgram], background: [WinProgram]) {
        (lists.apps.filter { ticked.contains(id($0)) }, lists.background.filter { ticked.contains(id($0)) })
    }

    /// The saved lines running now, from every program (not only the shown eight), each in the list it belongs to now:
    /// a saved app that runs windowless today is offered as background, so it gets the second confirmation. Of a file name two makers use, only
    /// the processes that run from the saved place: told by the first one's path, the other maker's were ended too, or his own not offered (T223).
    public static func offer(_ saved: GamerPick.Saved, rows: [WinFreeUp.Row], jobPIDs: Set<UInt32>?, windowsFolder: String, ownName: String)
        -> (apps: [WinProgram], background: [WinProgram]) {
        let want = Set(saved.ids)
        let mine = lines(rows, windowsFolder: windowsFolder, ownName: ownName).filter { want.contains(id($0.program)) && isFree($0.program, of: jobPIDs) }
        return (mine.filter(\.canQuit).map(\.program), mine.filter { isBackground($0) }.map(\.program))
    }

    /// What a quit from the frame came to for one program.
    public enum Answer: Sendable, Equatable { case asked, gone, open }
    public static func answer(windowsAsked: Int, stillRuns: Bool) -> Answer { windowsAsked > 0 ? .asked : stillRuns ? .open : .gone }
    public static func answer(_ end: WinFreeUp.Forced) -> Answer { end == .stillOpen ? .open : .gone }
}
