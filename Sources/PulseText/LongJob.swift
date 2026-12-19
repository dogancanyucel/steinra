import Foundation
import PulseCore

/// A long job running now and when it should end (T25; owner, 2026-11-14: "long job progress" — the menu bar's bottom
/// row shows the time left, the preview a row per job). Two sources, the same ones My jobs reads: render-run's renders
/// (frames on disk → render-run status's own ETA) and the heavy-run job holding the lock (its typical run from the
/// ledger). A render seen only in the process list has no frame count, so no estimate: it is left out here.
public struct LongJob: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable { case heavy, render }

    public var name: String
    /// Two renders may carry one name (an unnamed run takes its command's first words).
    public var pid: Int32
    public var kind: Kind
    public var started: Date?
    /// When it should end. nil = no estimate: a render before its first frame or without a frame count, a heavy job
    /// that never finished before, or one already past its typical run — "unknown" is never shown as "0s left".
    public var finishes: Date?
    /// Frames written and the frame count (nil when render-run was not given one) for a render; nil for a heavy job and a
    /// render whose frames nobody can count.
    public var frames: (done: Int, total: Int?)?
    /// Why there is no estimate; nil when `finishes` is set.
    public var noEstimate: NoEstimate?

    public enum NoEstimate: Sendable, Equatable {
        case noPastRun, pastTypical(seconds: Double), noFrameCount, allFramesWritten, noFrameYet
    }

    public var id: String { "\(kind)-\(pid)-\(name)" }

    public static func == (a: LongJob, b: LongJob) -> Bool {
        a.name == b.name && a.pid == b.pid && a.kind == b.kind && a.started == b.started && a.finishes == b.finishes
            && a.frames?.done == b.frames?.done && a.frames?.total == b.frames?.total && a.noEstimate == b.noEstimate
    }

    public init(name: String, pid: Int32 = 0, kind: Kind, started: Date?, finishes: Date?, frames: (done: Int, total: Int?)? = nil,
                noEstimate: NoEstimate? = nil) {
        self.name = name; self.pid = pid; self.kind = kind; self.started = started; self.finishes = finishes
        self.frames = frames; self.noEstimate = noEstimate
    }

    /// A heavy-run job: it should end at start + its typical (median) run.
    public static func heavy(name: String, started: Date?, typicalSeconds: Double?, now: Date) -> LongJob {
        guard let started, let typical = typicalSeconds, typical > 0 else {
            return LongJob(name: name, kind: .heavy, started: started, finishes: nil, noEstimate: .noPastRun)
        }
        let end = started.addingTimeInterval(typical)
        guard end > now else {
            return LongJob(name: name, kind: .heavy, started: started, finishes: nil,
                           noEstimate: .pastTypical(seconds: typical))
        }
        return LongJob(name: name, kind: .heavy, started: started, finishes: end)
    }

    /// A render-run render: frames done so far give the pace (`Progress.eta`, render-run status's own rule).
    public static func render(_ s: RenderState, framesDone: Int?, now: Date) -> LongJob {
        let frames = framesDone.map { (done: $0, total: s.frames) }
        guard let total = s.frames, let framesDone else {
            return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: nil, frames: frames, noEstimate: .noFrameCount)
        }
        guard framesDone < total else {
            return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: nil, frames: frames, noEstimate: .allFramesWritten)
        }
        guard let eta = Progress.eta(elapsed: now.timeIntervalSince(s.renders), done: framesDone, total: s.frames) else {
            return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: nil, frames: frames, noEstimate: .noFrameYet)
        }
        return LongJob(name: s.name, pid: s.pid, kind: .render, started: s.renders, finishes: now.addingTimeInterval(eta), frames: frames)
    }

    /// Seconds left at `now`; nil without an estimate or once the estimate has passed (the next read brings a new one).
    public func left(at now: Date) -> TimeInterval? {
        guard let finishes, finishes > now else { return nil }
        return finishes.timeIntervalSince(now)
    }

    /// The preview's second line: "140/300 frames · 12m left", "about 12m left (typical run)", "past its typical 20m".
    public func status(at now: Date) -> String {
        let time: String
        if let l = left(at: now) {
            time = tf(kind == .heavy ? .jobLeftTypical : .jobLeft, ["time": Format.shortDuration(l)])
        } else {
            switch noEstimate {
            case .noPastRun: time = t(.jobNoPastRun)
            case .pastTypical(let s): time = tf(.jobPastTypical, ["time": Format.shortDuration(s)])
            case .noFrameCount: time = t(.jobNoFrameCount)
            case .allFramesWritten: time = t(.jobAllFramesWritten)
            case .noFrameYet: time = t(.jobNoFrameYet)
            case nil: time = t(.jobEstimatePassed)
            }
        }
        return [frames.map(Self.framesText), time].compactMap { $0 }.joined(separator: " · ")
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
        return sorted(r + [LongJob.heavy(name: heavy.name, started: heavy.started, typicalSeconds: heavy.typicalSeconds, now: now)])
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
