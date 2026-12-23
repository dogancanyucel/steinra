import Foundation

/// T133 (owner, 2026-12-14): an agent's job that has waited `after` for memory is told to the owner once, with the line
/// it starts at and the free memory now, so a big job the Mac cannot make room for is not left waiting unseen.
public struct MemoryWaitNotices: Sendable, Equatable {
    /// How long a job waits for memory before the owner is told.
    public static let after: TimeInterval = 1800
    /// When each waiting job was first seen waiting for memory. Kept in memory: after Steinra restarts the clock starts
    /// again, so a job is told at most once per run of Steinra and never twice in one.
    private var since: [String: Date] = [:]
    private var told: Set<String> = []
    public init() {}

    /// The alerts to deliver now, from the waiting rows of this look. The clock runs from the first look that saw the
    /// job wait for memory until it leaves the line (started, cancelled or gone); a look where it waits for something
    /// else (pressure, heat) does not reset it, and it is told only while its reason is memory, so the numbers hold.
    public mutating func toTell(_ waiting: [GateState.Waiting], now: Date) -> [Alert] {
        let ids = Set(waiting.map(\.id))
        since = since.filter { ids.contains($0.key) }
        told.formIntersection(ids)
        var out: [Alert] = []
        for w in waiting {
            guard case .memory(let need, let available, let startsAt, let promised) = w.wait else { continue }
            // Later than now: the clock was set back, and the wait counts from here.
            let start = min(since[w.id] ?? now, now)
            since[w.id] = start
            guard now.timeIntervalSince(start) >= Self.after, !told.contains(w.id) else { continue }
            told.insert(w.id)
            out.append(Alert(kind: .memoryWait, key: "memwait-" + w.id,
                             facts: .memoryWait(job: w.name, startsAt: startsAt ?? need, free: available,
                                                waitedSeconds: Int(now.timeIntervalSince(start)), promised: promised),
                             time: now))
        }
        return out
    }
}
