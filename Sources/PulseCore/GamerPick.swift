import Foundation

/// T101 gamer mode's quit lists (owner, 2026-12-06: he quits the apps he picks, and the background items he picks; his
/// words in DECISIONS): the open apps and what runs in the background, each line one Steinra may quit
/// (`RunningList` already leaves out macOS, Steinra, the Claude app and the Finder). Nothing starts ticked — the owner
/// picks; the game itself is an open app like any other, so it is never ticked for him.
public enum GamerPick {
    /// Lines per list, biggest first: the preview is 280 pt wide and must fit the screen (T74); the rest are on
    /// Free up memory's full list.
    public static let shown = 8

    public struct Lists: Sendable, Equatable {
        public var apps: [RunningEntry]
        public var background: [RunningEntry]
    }

    /// `entries` come biggest first (`RunningList.build`); a line without a Quit is left out, and one of `hosts`
    /// (`RunningList.hosts`): its job has its own row above, with Pause and Stop.
    public static func lists(_ entries: [RunningEntry], hosts: Set<String> = []) -> Lists {
        let quittable = entries.filter { $0.quit != nil && !hosts.contains($0.id) }
        return Lists(apps: Array(quittable.filter { $0.kind == .app }.prefix(shown)),
                     background: Array(quittable.filter { $0.kind == .backgroundApp || $0.kind == .service }.prefix(shown)))
    }

    /// What one press quits: the ticked lines still running. A ticked app that quit on its own since is not asked again.
    public static func chosen(_ lists: Lists, ticked: Set<String>) -> [Candidate] {
        (lists.apps + lists.background).filter { ticked.contains($0.id) }.compactMap(\.quit)
    }

    /// The owner's saved choice (2026-12-06: he ticks inside the frame and saves; the next press offers it): the lines
    /// to quit by their `RunningEntry.id` (a bundle's or a program's path, the same from run to run, never a pid) and
    /// whether every heavy job is paused. Each press asks once before acting (HARD RULES, his pick that day).
    public struct Saved: Codable, Sendable, Equatable {
        public var ids: [String]
        public var pauseJobs: Bool
        public init(ids: [String], pauseJobs: Bool) { self.ids = ids; self.pauseJobs = pauseJobs }
        public static let none = Saved(ids: [], pauseJobs: false)
        public var isEmpty: Bool { ids.isEmpty && !pauseJobs }
    }

    /// The saved lines running now that Steinra may quit, biggest first — from the whole list, not only the shown eight.
    public static func offer(_ saved: Saved, entries: [RunningEntry], hosts: Set<String> = []) -> [RunningEntry] {
        let want = Set(saved.ids)
        return entries.filter {
            want.contains($0.id) && $0.quit != nil && !hosts.contains($0.id) && [.app, .backgroundApp, .service].contains($0.kind)
        }
    }
}
