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

    /// The ledger as it was read.
    public mutating func take(_ read: PastRuns) { past = read }

    /// Seconds a running job has worked, as of the last look; nil for one the gate does not run.
    public func worked(_ pid: Int32) -> TimeInterval? { runs.worked(pid) }

    /// The owner stopped a job with these processes: how long it ran is no whole run's time, whatever it answers with.
    public mutating func endedByHim(_ pids: [Int32]) { stopped.formUnion(pids) }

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
