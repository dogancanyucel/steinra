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
    /// - named: the lines that stand there whatever their size (`Choice.named`).
    public static func lists(_ entries: [RunningEntry], hosts: Set<String> = [], named: Set<String> = []) -> Lists {
        let quittable = entries.filter { $0.quit != nil && !hosts.contains($0.id) }
        return Lists(apps: lines(quittable.filter { $0.kind == .app }, named: named, id: \.id),
                     background: lines(quittable.filter { [.backgroundApp, .service, .simulator].contains($0.kind) }, named: named, id: \.id))
    }

    /// The biggest `shown`, and the named ones past them: an app of his saved choice past the eighth place was offered at each start with no line to untick it on (T277, T282).
    static func lines<Line>(_ all: [Line], named: Set<String>, id: (Line) -> String) -> [Line] {
        all.enumerated().filter { $0.offset < shown || named.contains(id($0.element)) }.map(\.element)
    }

    /// What one press quits: the ticked lines still running. A ticked app that quit on its own since is not asked again.
    public static func chosen(_ lists: Lists, ticked: Set<String>) -> [RunningEntry] {
        (lists.apps + lists.background).filter { ticked.contains($0.id) }
    }

    /// His choice while gamer mode is on, from the press that turns it on. The preview closes at every click beside it, on the "Save?" of an app it has just asked to quit too, and
    /// opened again it had the saved ticks in place of his (T282).
    public struct Choice: Sendable, Equatable {
        public private(set) var ticked: Set<String>
        /// What gamer mode has quit: still of his choice. Its tick goes with the quit and its line with the app, so a choice quit first and saved then was stored empty, under the
        /// word "Saved" (T277, T282).
        public private(set) var closed: Set<String>
        /// All that was ticked since gamer mode began: a line past the eighth place that went with its tick would vanish under the pointer.
        public private(set) var named: Set<String>
        public var pauseJobs: Bool

        public init(ticked: Set<String> = [], closed: Set<String> = [], pauseJobs: Bool = false) {
            self.ticked = ticked; self.closed = closed; named = ticked; self.pauseJobs = pauseJobs
        }
        public init(_ saved: Saved) { self.init(ticked: Set(saved.ids), pauseJobs: saved.pauseJobs) }

        /// A press on a line. His untick takes it out of his choice for good, quit by gamer mode or not.
        public mutating func toggle(_ id: String) {
            if ticked.remove(id) != nil { closed.remove(id) } else { tick([id]) }
        }

        /// Tick all, or once every line is ticked Untick all, which leaves nothing. A saved app that does not run now has no line: Tick all dropped it from his choice.
        public mutating func tickAll(_ ids: [String]) {
            if areTicked(ids) { (ticked, closed) = ([], []) } else { tick(ids) }
        }
        public func areTicked(_ ids: [String]) -> Bool { !ids.isEmpty && ticked.isSuperset(of: ids) }

        public mutating func quit(_ ids: [String]) { ticked.subtract(ids); closed.formUnion(ids) }

        /// What Save choice keeps.
        public var saved: Saved { Saved(ids: ticked.union(closed).sorted(), pauseJobs: pauseJobs) }

        private mutating func tick(_ ids: [String]) { ticked.formUnion(ids); named.formUnion(ids) }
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
            want.contains($0.id) && $0.quit != nil && !hosts.contains($0.id) && [.app, .backgroundApp, .service, .simulator].contains($0.kind)
        }
    }
}
