import Foundation
import PulseCore

/// What a row of My jobs says beside its name (T226), as texts the page makes at each read: a row is drawn again only when one of them reads
/// differently, once a minute for most (T144, T145b).
public struct JobRowWords: Equatable, Sendable {
    /// "CPU 108% · 5.0 GB · 2m so far"; a test's with the simulator it runs in: "iPhone 18 Pro · iOS 27.2 · CPU 180% · 3.4 GB".
    public var facts: String
    /// "about 6m left", "end not known yet", "#1 waiting · then about 4m"; nil for a job that stands paused and for the Claude app.
    public var end: String?
    /// `end` is a time.
    public var isKnown = false
    /// How much of a render's frames is written; nil when nobody counts them.
    public var done: Double?

    public init(_ row: JobCards.Row, times: JobTimes) {
        let worked = times.worked(row).map { tf(.jobsElapsed, ["time": Format.shortDuration($0)]) }
        let paused = row.standing == .paused ? t(.workPaused) : nil
        // T290: whom it stands still for, and that its agent may not wait as long as he does.
        let stands = [row.after.map { tf(.orderAfter, ["job": $0]) }, row.isLong ? t(.orderStandsLong) : nil]
        switch row.job {
        case .work(let w):
            let cpu = paused ?? w.cpuPercent.map { tf(.workCPU, ["percent": Format.percent($0)]) } ?? t(.workCPUWaiting)
            facts = factLine([w.kind == .claudeApp ? t(.workClaudeAppDetail) : row.from, w.isLeftBehind ? t(.workBackground) : nil] + stands + w.simulators + [cpu, Format.bytes(w.bytes), worked])
        case .render(let r, _):
            done = r.framesDone.flatMap { done in r.state.frames.map { min(max(Double(done) / Double(max($0, 1)), 0), 1) } }
            // Still at the gate: its elapsed time and frames would read as a render that writes nothing.
            let progress = row.standing == .waiting ? [] : [r.framesDone.map { LongJob.framesText((done: $0, total: r.state.frames)) }, worked]
            facts = factLine([row.from, paused] + stands + [r.state.engine, r.state.preset] + progress)
        case .waiting(let w, let place):
            // One that stands still waits for nothing but its time, when it has one (T235).
            let stands = w.isStopped == true
            facts = factLine([row.from, stands ? t(.workPaused) : nil, stands && w.wait == nil ? nil : GateWords.reason(w.wait)])
            end = factLine([tf(.orderPlace, ["place": numberText(place)]), Self.then(times.typical(row))])
            isKnown = false
            return
        case .starting:
            facts = factLine([row.from, t(.orderRunning), worked])
        case .reserved(let r):
            facts = factLine([row.from, tf(.jobsTakes, ["used": Format.gigabytes(r.usedGB), "need": Format.gigabytes(r.needGB)])])
        case .heavy(let l):
            facts = factLine([row.from, l.running ? nil : t(.jobsHeavyWaiting), tf(.jobsHeavyLine, [
                "since": l.since, "elapsed": times.worked(row).map { Format.shortDuration($0) } ?? "—", "need": Format.gigabytes(l.needGB, digits: 0)])])
        }
        guard row.isJob, row.standing != .paused else { return }
        guard row.standing == .running else { end = Self.then(times.typical(row)); return }
        switch times.left(row) {
        case .about(let left) where left > 0: (end, isKnown) = (tf(.jobLeftAbout, ["time": Format.shortDuration(left)]), true)
        case .past(let typical): end = tf(.jobPastTypical, ["time": Format.shortDuration(typical)])
        case .about, .unknown: end = Self.noFrames(row) ?? t(.jobEndUnknown)
        }
    }

    private static func then(_ typical: TimeInterval?) -> String? { typical.map { tf(.jobThenAbout, ["time": Format.shortDuration($0)]) } }

    /// Why a render's frames tell no end.
    private static func noFrames(_ row: JobCards.Row) -> String? {
        guard case .render(let r, _) = row.job, let done = r.framesDone, let total = r.state.frames else { return nil }
        return t(done >= total ? .jobAllFramesWritten : .jobNoFrameYet)
    }
}

/// A card's line under its chat's name: "working · CPU 214% · 10.2 GB", "idle since 21:20 · CPU 343% · 8.0 GB".
public struct JobCardWords: Equatable, Sendable {
    public var facts: String
    public init(_ card: JobCards.Card, isPaused: Bool) {
        let state: String? = switch card.state {
        case _ where isPaused: t(.workPaused)
        case .working: t(.sessionWorking)
        case .idle(let since): tf(.sessionIdleSince, ["time": Format.moment(since)])
        case nil: nil
        }
        guard card.id != .other else { facts = t(.jobsOtherNote); return }
        facts = factLine([state, card.cpuPercent.map { tf(.workCPU, ["percent": Format.percent($0)]) }, card.bytes > 0 ? Format.bytes(card.bytes) : nil])
    }
}
