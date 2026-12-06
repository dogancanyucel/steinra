import Foundation

/// T44: a timed job an agent set, as the owner is told about it (owner, 2026-11-20: "no approval, only shown, and a
/// job that is set is told as a notification").
public struct TimedJob: Sendable, Equatable {
    public var id: String, name: String, at: Date
    public init(id: String, name: String, at: Date) { self.id = id; self.name = name; self.at = at }
}

/// Which timed jobs the owner was told about. The first look after Steinra starts only learns the ones already set —
/// they were told before it was quit — so a relaunch never tells them again; every one that appears later is told
/// once. A request is written only after its client saw Steinra's first look (`Steinra.ensureRunning`), so a job set
/// as Steinra starts is not learned silently.
public struct TimedNotices: Sendable, Equatable {
    private var known: Set<String>?
    public init() {}

    /// The jobs to tell about now, from every timed request still asked (waiting or started).
    public mutating func toTell(_ timed: [TimedJob]) -> [TimedJob] {
        let ids = Set(timed.map(\.id))
        guard let before = known else {
            known = ids
            return []
        }
        // Forgetting the ones gone keeps the set as small as the line.
        known = ids
        return timed.filter { !before.contains($0.id) }
    }

    /// The alert that tells it, at `now`. Its key holds the id, so the page lists each job once.
    public static func alert(_ job: TimedJob, now: Date) -> Alert {
        Alert(kind: .timedJob, key: "timed-" + job.id, facts: .timedJob(job: job.name, at: job.at), time: now)
    }
}
