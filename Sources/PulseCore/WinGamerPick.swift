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

    /// The biggest first.
    /// - jobPIDs: every process of every My jobs row (sessions too): a program holding one is a job's, listed with its
    ///   Pause and Stop, never offered for Quit or Force Quit (T202, G3-2: a render's ffmpeg or Git Bash's bash, not on
    ///   the name list, was offered, and Force Quit ended every process of that name).
    ///   nil: they could not be read, so nothing is offered (T223).
    public static func lists(_ rows: [WinFreeUp.Row], jobPIDs: Set<UInt32>?, windowsFolder: String, ownName: String) -> Lists {
        guard let jobPIDs else { return Lists(apps: [], background: []) }
        let free = lines(rows, windowsFolder: windowsFolder, ownName: ownName).filter { jobPIDs.isDisjoint(with: $0.program.pids) }
            .sorted { a, b in (b.program.bytes, a.program.name, a.program.path) < (a.program.bytes, b.program.name, b.program.path) }
        return Lists(apps: Array(free.filter(\.canQuit).map(\.program).prefix(GamerPick.shown)),
                     background: Array(free.filter { isBackground($0) }.map(\.program).prefix(GamerPick.shown)))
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
        guard let jobPIDs else { return ([], []) }
        let want = Set(saved.ids)
        let mine = lines(rows, windowsFolder: windowsFolder, ownName: ownName).filter { want.contains(id($0.program)) && jobPIDs.isDisjoint(with: $0.program.pids) }
        return (mine.filter(\.canQuit).map(\.program), mine.filter { isBackground($0) }.map(\.program))
    }

    /// What a quit from the frame came to for one program.
    public enum Answer: Sendable, Equatable { case asked, gone, open }
    public static func answer(windowsAsked: Int, stillRuns: Bool) -> Answer { windowsAsked > 0 ? .asked : stillRuns ? .open : .gone }
    public static func answer(_ end: WinFreeUp.Forced) -> Answer { end == .stillOpen ? .open : .gone }
}
