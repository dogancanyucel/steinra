import Foundation
import PulseCore

/// A long job running now and when it should end (T25; owner, 2026-11-14: "long job progress" — the menu bar's bottom
/// row shows the time left, the preview a row per job). Two sources, the same ones My jobs reads: render-run's renders
/// (frames on disk → render-run status's own ETA) and the heavy-run job holding the lock (its earlier runs from the
/// ledger). A render seen only in the process list has no frame count, so no estimate: it is left out here.
public struct LongJob: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable { case heavy, render }

    public var name: String
    /// Two renders may carry one name (an unnamed run takes its command's first words).
    public var pid: Int32
    public var kind: Kind
    public var started: Date?
    /// When it should end. nil = no estimate: a render before its first frame or without a frame count, a heavy job with under three
    /// earlier runs, or one that has run longer than each of them — "unknown" is never shown as "0s left".
    public var finishes: Date?
    /// Frames written and the frame count (nil when render-run was not given one) for a render; nil for a heavy job and a
    /// render whose frames nobody can count.
    public var frames: (done: Int, total: Int?)?
    /// Why there is no estimate; nil when `finishes` is set.
    public var noEstimate: NoEstimate?
    /// Whose it is (`AgentNames`): the preview named the render and nobody who renders (T210).
    public var agent: String?

    public enum NoEstimate: Sendable, Equatable {
        /// No earlier run of its name ended well, or it has worked longer than the one or two that did.
        case fewRuns
        case pastTypical(seconds: Double), noFrameCount, allFramesWritten, noFrameYet, paused
    }

    public var id: String { "\(kind)-\(pid)-\(name)" }

    public static func == (a: LongJob, b: LongJob) -> Bool {
        a.name == b.name && a.pid == b.pid && a.kind == b.kind && a.started == b.started && a.finishes == b.finishes
            && a.frames?.done == b.frames?.done && a.frames?.total == b.frames?.total && a.noEstimate == b.noEstimate && a.agent == b.agent
    }

    public init(name: String, pid: Int32 = 0, kind: Kind, started: Date?, finishes: Date?, frames: (done: Int, total: Int?)? = nil,
                noEstimate: NoEstimate? = nil) {
        self.name = name; self.pid = pid; self.kind = kind; self.started = started; self.finishes = finishes
        self.frames = frames; self.noEstimate = noEstimate
    }

    /// A heavy-run job: when it should end by the earlier runs of its name (`TimeLeft.of`), the rule My jobs' rows have too.
    public static func heavy(name: String, started: Date?, runs: [Double], now: Date) -> LongJob {
        var job = LongJob(name: name, kind: .heavy, started: started, finishes: nil)
        switch TimeLeft.of(runs, worked: started.map { max(0, now.timeIntervalSince($0)) }) {
        case .about(let left): job.finishes = now.addingTimeInterval(left)
        case .past(let typical): job.noEstimate = .pastTypical(seconds: typical)
        case .unknown: job.noEstimate = .fewRuns
        }
        return job
    }

    /// A render-run render: frames done so far give the pace (`Progress.eta`, render-run status's own rule).
    /// - paused: it stands still now, so it has no time left to tell. - pausedFor: the seconds it has stood still so far: counted as work,
    ///   10 frames in 10 minutes and a night's pause read as 73 hours to go (T205).
    public static func render(_ s: RenderState, framesDone: Int?, now: Date, paused: Bool = false, pausedFor: TimeInterval = 0) -> LongJob {
        let frames = framesDone.map { (done: $0, total: s.frames) }
        guard let total = s.frames, let framesDone else {
            return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: nil, frames: frames, noEstimate: .noFrameCount)
        }
        guard framesDone < total else {
            return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: nil, frames: frames, noEstimate: .allFramesWritten)
        }
        if paused { return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: nil, frames: frames, noEstimate: .paused) }
        guard let eta = Progress.eta(elapsed: max(0, now.timeIntervalSince(s.renders) - pausedFor), done: framesDone, total: s.frames) else {
            return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: nil, frames: frames, noEstimate: .noFrameYet)
        }
        return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: now.addingTimeInterval(eta), frames: frames)
    }

    /// Seconds left at `now`; nil without an estimate or once the estimate has passed (the next read brings a new one).
    public func left(at now: Date) -> TimeInterval? {
        guard let finishes, finishes > now else { return nil }
        return finishes.timeIntervalSince(now)
    }

    /// The preview's second line: "Gatherfall-games · 140/300 frames · 12m left", "about 12m left (typical run)", "past its typical 20m".
    public func status(at now: Date) -> String {
        let time: String
        if let l = left(at: now) {
            time = tf(kind == .heavy ? .jobLeftTypical : .jobLeft, ["time": Format.shortDuration(l)])
        } else {
            switch noEstimate {
            case .fewRuns: time = t(.jobEndUnknown)
            case .pastTypical(let s): time = tf(.jobPastTypical, ["time": Format.shortDuration(s)])
            case .noFrameCount: time = t(.jobNoFrameCount)
            case .allFramesWritten: time = t(.jobAllFramesWritten)
            case .noFrameYet: time = t(.jobNoFrameYet)
            case .paused: time = t(.workPaused)
            case nil: time = t(.jobEstimatePassed)
            }
        }
        return factLine([agent, frames.map(Self.framesText), time])
    }

    /// "140/300 frames", "12/? frames".
    public static func framesText(_ f: (done: Int, total: Int?)) -> String {
        labelledText(t(.jobFrames), numberText(f.done) + "/" + (f.total.map { numberText($0) } ?? "?"))
    }
}

public enum LongJobs {
    /// The jobs running now. `renders` are built when their frames were counted (`LongJob.render` at that read), so the
    /// time left counts down between reads instead of growing with a frame count that is not re-read yet.
    /// A heavy-run job and a render of the same name are one job (a render started under heavy-run): the render is
    /// kept, its frames give the better estimate.
    public static func current(heavy: RunningJob?, renders r: [LongJob], now: Date) -> [LongJob] {
        guard let heavy, !r.contains(where: { $0.name == heavy.name }) else { return sorted(r) }
        var job = LongJob.heavy(name: heavy.name, started: heavy.started, runs: heavy.runs, now: now)
        job.agent = heavy.agent
        return sorted(r + [job])
    }

    /// Latest finish first; jobs without an estimate after them, by name — a stable order, so the preview does not jump.
    static func sorted(_ jobs: [LongJob]) -> [LongJob] {
        jobs.sorted { a, b in
            switch (a.finishes, b.finishes) {
            case let (x?, y?): x != y ? x > y : a.name < b.name
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): a.name < b.name
            }
        }
    }

    /// What the menu bar's bottom row adds: nil when no long job runs; "—" when jobs run but none has an estimate now;
    /// otherwise the longest time left — when the Mac is free of them. A job without an estimate does not hide another
    /// one's: "12m" beside an unknown says more than "—".
    public static func labelText(_ jobs: [LongJob], now: Date) -> String? {
        guard !jobs.isEmpty else { return nil }
        guard let longest = jobs.compactMap({ $0.left(at: now) }).max() else { return "—" }
        return Format.shortDuration(longest)
    }
}
