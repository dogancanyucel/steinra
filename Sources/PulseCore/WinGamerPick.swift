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

    /// - rows: Free up memory's rows, biggest first.
    public static func lists(_ rows: [WinFreeUp.Row]) -> Lists {
        Lists(apps: Array(rows.filter(\.canQuit).map(\.program).prefix(GamerPick.shown)),
              background: Array(rows.filter { isBackground($0) }.map(\.program).prefix(GamerPick.shown)))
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
    /// a saved app that runs windowless today is offered as background, so it gets the second confirmation.
    public static func offer(_ saved: GamerPick.Saved, rows: [WinFreeUp.Row]) -> (apps: [WinProgram], background: [WinProgram]) {
        let want = Set(saved.ids)
        let mine = rows.filter { want.contains(id($0.program)) }
        return (mine.filter(\.canQuit).map(\.program), mine.filter { isBackground($0) }.map(\.program))
    }
}
