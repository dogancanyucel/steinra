import Foundation
import PulseCore

/// How long each of the gate's running jobs has worked, counted from look to look (T226): a job that ends leaves a line in Steinra's ledger, and
/// its row says how much is left by the earlier ones. What it stands paused and the machine's sleep are no work: neither says how long the next
/// run takes.
public struct GateRuns: Sendable, Equatable {
    /// - isWhole: seen from its grant on. One that ran before this Steinra opened is timed from its grant, pauses and the machine's sleep with it: shown
    ///   on its row, kept out of the ledger. A job paused for a night over an update stood there as 8 hours of work, and the next one, 11 minutes into
    ///   its usual 10, had "about 7h 49m left" (T224).
    struct Open: Sendable, Equatable { var job: GateState.Job, worked: TimeInterval, isWhole: Bool }
    /// The gate looks every 5 s, and a job it lets run is in that very look.
    static let firstSeen: TimeInterval = 15
    private(set) var open: [String: Open] = [:]
    private var last: Date?

    public init() {}

    /// Seconds a running job has worked, as of the last look; nil for one this Steinra does not know.
    public func worked(_ pid: Int32) -> TimeInterval? { open.values.first { $0.job.pid == pid }?.worked }

    /// One look's running jobs. Returns those that ended since the look before, each with its process.
    /// - awake: seconds the machine was awake since then.
    /// - done: what a job's client wrote as it ended.
    public mutating func look(_ running: [GateState.Job], awake: TimeInterval, now: Date, done: (String) -> GateFiles.Done?) -> [(run: JobRun, pid: Int32?)] {
        let here = Set(running.map(\.id)), before = last, awake = max(0, awake)
        var ended: [(run: JobRun, pid: Int32?)] = []
        for (id, was) in open where !here.contains(id) {
            open[id] = nil
            // One the owner cancelled as it was granted never ran; one an agent's cancel_job or Ctrl-C ended did not run to its end, whatever it said.
            guard was.isWhole, let end = done(id), end.waitEnd == nil, end.stopped != true else { continue }
            let since = before.map { min(awake, max(0, end.endedAt.timeIntervalSince($0))) } ?? 0
            ended.append((JobRun(name: was.job.name, folder: was.job.folder ?? "", seconds: was.worked + (was.job.paused ? 0 : since),
                                 exit: end.exitCode, ended: end.endedAt, memory: end.mostMemory ?? was.job.mostMemory, card: was.job.mostCard), was.job.pid))
        }
        for job in running {
            let before = open[job.id], ran = now.timeIntervalSince(job.grantedAt)
            open[job.id] = Open(job: job, worked: before.map { $0.worked + ($0.job.paused ? 0 : awake) } ?? max(0, ran),
                                isWhole: before?.isWhole ?? (ran < Self.firstSeen))
        }
        last = now
        return ended.sorted { ($0.run.ended, $0.run.name) < ($1.run.ended, $1.run.name) }
    }

    /// Of the jobs that ended, those that ran to their own end. - stopped: the processes the owner asked to stop: three of his Stops, each answered
    /// with "all well", had made a job of ten minutes one of "about 5s" (T224).
    public static func whole(_ ended: [(run: JobRun, pid: Int32?)], stopped: Set<Int32>) -> [JobRun] {
        ended.filter { e in !(e.pid.map(stopped.contains) ?? false) }.map(\.run)
    }
}
