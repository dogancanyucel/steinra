import Foundation
import PulseCore

/// What My jobs on Windows knows of the gate jobs' times (T229): how long each has worked, what the earlier ones took, and which lines the ledger still
/// has to get. The Mac's `GateKeeper` holds the same in its own fields; there the look is a task of its own, here it is a step of the strip's timer.
public struct GateBook: Sendable {
    private var runs = GateRuns()
    private var last: ReadTime?
    /// Processes of jobs the owner stopped himself, until they are gone from the gate's list.
    private var stopped: Set<Int32> = []
    /// Ended before the ledger was read: written after it, or its reading would hold them and count them twice.
    private var early: [JobRun] = []
    /// What the earlier runs took (`JobTimes`); nil until the ledger was read.
    public private(set) var past: PastRuns?

    public init() {}

    private var refusals = 0
    /// Looks that ask for a ledger that is there and cannot be read; after them it counts as empty, or no run would be written down any more.
    static let tries = 5

    /// The ledger as it was read, nil when it could not be: a virus scanner holds it for a moment, and no job had an end until Steinra's next start (T229).
    /// Returns whether to ask for it again.
    @discardableResult
    public mutating func take(_ read: PastRuns?) -> Bool {
        if read == nil { refusals += 1 }
        guard let known = read ?? (refusals < Self.tries ? nil : PastRuns()) else { return true }
        past = known
        return false
    }

    /// What a job the gate let run counts with where that is more than its agent asked: what its earlier runs held (T276, the Mac's T271). For its first minute that much is kept from
    /// the others (`Gate.Loading`), whose free memory does not show yet what it takes. Its own start goes by its agent's ask, unlike on the Mac: in ten minutes the 16 GB laptop came to
    /// 5 GB free in 23 of 100 tries, to 6 in 7 and to 7 in 2 (6,944 minutes, 2026-12-24), so a job that waited for all it once held would wait for good.
    public func held(_ request: GateRequest, runs: Bool) -> UInt64? { runs ? past.flatMap { $0.memory(request.name, in: request.folder) }.map { max($0, request.need) } : nil }

    /// What the earlier runs of any job held, for whether it is a small one (`Gate.smallNeed`, T286). Before the ledger was read that is not known, and nobody is small.
    public func took(_ request: GateRequest) -> UInt64? { past.map { $0.memory(request.name, in: request.folder) } ?? .max }

    /// What the earlier runs of a job held of the graphics card's own memory (T357); of nobody anything before the ledger was read.
    public func onCard(_ request: GateRequest) -> PastRuns.OnCard { past?.card(request.name, in: request.folder) ?? PastRuns.OnCard() }

    /// Seconds a running job has worked, as of the last look; nil for one the gate does not run.
    public func worked(_ pid: Int32) -> TimeInterval? { runs.worked(pid) }

    /// The owner stopped a job with these processes: how long it ran is no whole run's time, whatever it answers with.
    /// - takeBack: nothing of it could be asked: it runs on, and counts.
    public mutating func endedByHim(_ pids: [Int32], takeBack: Bool = false) {
        if takeBack { stopped.subtract(pids) } else { stopped.formUnion(pids) }
    }

    /// One look's running jobs; returns the runs to write down now.
    /// - at: the look's moment on the clock that stands still while the PC sleeps: its sleep is no work.
    public mutating func look(_ running: [GateState.Job], at: ReadTime = ReadTime(), now: Date, done: (String) -> GateFiles.Done?) -> [JobRun] {
        let awake = last.map { at.awakeSince($0) } ?? 0
        last = at
        early += GateRuns.whole(runs.look(running, awake: awake, now: now, done: done), stopped: stopped)
        stopped.formIntersection(running.compactMap(\.pid))
        guard past != nil else { return [] }
        let new = early
        early = []
        for run in new { past?.add(run) }
        return new
    }
}
