import Foundation

/// T44: a timed job an agent set, as the owner is told about it (owner, 2026-11-20: "no approval, only shown, and a
/// job that is set is told as a notification").
public struct TimedJob: Sendable, Equatable {
    public var id: String, name: String, at: Date
    public init(id: String, name: String, at: Date) { self.id = id; self.name = name; self.at = at }
}

/// Which timed jobs the owner was told about: each once, and none again after a relaunch.
public struct TimedNotices: Sendable, Equatable {
    private var known: Set<String>?

    /// - last: the state on disk before this Steinra's first look. The jobs it lists were told; any other is new: one set while Steinra was
    ///   away for a moment (an install or an update: `steinra run` queues without it for two minutes), or in the seconds between the last
    ///   Steinra's last look and its closing mark, whose time a clock would take for told (T205). nil: a first start, which learns silently.
    public init(last: GateState?) { known = last.map { Set($0.waiting.map(\.id) + $0.running.map(\.id)) } }

    /// The jobs to tell about now, from every timed request still asked (waiting or started).
    public mutating func toTell(_ timed: [TimedJob]) -> [TimedJob] {
        let ids = Set(timed.map(\.id))
        // Forgetting the ones gone keeps the set as small as the line.
        defer { known = ids }
        guard let before = known else { return [] }
        return timed.filter { !before.contains($0.id) }
    }

    /// The alert that tells it, at `now`. Its key holds the id, so the page lists each job once.
    public static func alert(_ job: TimedJob, now: Date) -> Alert {
        Alert(kind: .timedJob, key: "timed-" + job.id, facts: .timedJob(job: job.name, at: job.at), time: now)
    }
}
