import Foundation

/// How long each row of My jobs has worked and has left (T226): a render by its frames, any other job by the earlier runs of its name. One rule for
/// the rows and for "Mac free in", which counts the same jobs.
public struct JobTimes {
    var past: PastRuns
    /// heavy-run's own ledger (`Ledger.runs`), for a job it runs now (`WorkItem.heavy`, `RenderRuns.heavy`).
    var heavyRuns: [String: [Double]]
    var renderHolds: [Int32: HeavyHold]
    /// The gate's running jobs, and what each has worked (`GateRuns`).
    var granted: [GateState.Job]
    var gateWorked: (Int32) -> TimeInterval?
    /// Seconds a job has stood paused; a render's by render-run's pid.
    var pausedFor: (JobKey) -> TimeInterval
    var renderPausedFor: (Int32) -> TimeInterval
    public private(set) var now: Date

    public init(past: PastRuns = PastRuns(), heavyRuns: [String: [Double]] = [:], renderHolds: [Int32: HeavyHold] = [:], granted: [GateState.Job] = [],
                gateWorked: @escaping (Int32) -> TimeInterval? = { _ in nil }, pausedFor: @escaping (JobKey) -> TimeInterval = { _ in 0 },
                renderPausedFor: @escaping (Int32) -> TimeInterval = { _ in 0 }, now: Date) {
        self.past = past; self.heavyRuns = heavyRuns; self.renderHolds = renderHolds; self.granted = granted; self.gateWorked = gateWorked
        self.pausedFor = pausedFor; self.renderPausedFor = renderPausedFor; self.now = now
    }

    /// A job's earlier runs, and how long this one has worked by the clock they were taken with: Steinra's ledger counts from the grant, heavy-run's
    /// from its command, after the wait for memory. By one clock against the other's runs, a job that had waited an hour was "past its typical 20m"
    /// in its first minute (T224).
    struct Measure { var runs: [Double] = [], worked: TimeInterval? = nil }

    /// None when the runs are too few, or when nothing says which runs are its own.
    func measure(_ row: JobCards.Row) -> Measure {
        switch row.job {
        case .work(let w): return known(w.pid, w.heavy, paused: pausedFor(w.key)) ?? Measure()
        case .render(let r, let step):
            // The whole script's, by the gate or heavy-run around it or inside it under its name; a step of another name ends before the script.
            if let whole = known(r.id, renderHolds[r.id], paused: renderPausedFor(r.id)) { return whole }
            guard let step, step.name == r.state.name else { return Measure() }
            return known(step.pid, step.heavy, paused: pausedFor(step.key)) ?? Measure()
        // heavy-run's ledger knows no project: "build" of another one gives no time to what waits here. It may only keep a like name's from being lent.
        case .waiting(let w, _): return Measure(runs: past.of(w.name, in: w.folder, mine: heavyRuns[w.name] ?? []))
        case .starting(let j): return Measure(runs: past.of(j.name, in: j.folder, mine: heavyRuns[j.name] ?? []), worked: since(j.grantedAt))
        case .reserved(let r): return Measure(runs: PastRuns.heavy(r.name, in: heavyRuns, mine: past.runs(of: r.name, in: nil)))
        case .heavy(let l): return Measure(runs: PastRuns.heavy(l.name, in: heavyRuns, mine: past.runs(of: l.name, in: nil)), worked: l.running ? since(l.started) : nil)
        }
    }

    /// Its own name in either ledger before a like one in any (T233). Its own one or two runs are asked before a like name's are lent, whichever ledger they are
    /// in: after two hours of shot-12 in Steinra's, heavy-run's five one-minute shots made the next one "past its typical 1m" (T235).
    private func known(_ pid: Int32, _ hold: HeavyHold?, paused: TimeInterval) -> Measure? {
        let job = granted.first { $0.pid == pid }
        func gate(alike: Bool) -> Measure? {
            guard let job else { return nil }
            // Of its own name in the other ledger alone: a step's runs say nothing of its script's. A wrong time costs trust, none does not (T239).
            let runs = past.of(job.name, in: job.folder, alike: alike, mine: heavyRuns[job.name] ?? [])
            return runs.isEmpty ? nil : Measure(runs: runs, worked: gateWorked(pid) ?? since(job.grantedAt))
        }
        func heavy(alike: Bool) -> Measure? {
            guard let hold else { return nil }
            let runs = PastRuns.heavy(hold.name, in: heavyRuns, alike: alike, mine: past.runs(of: hold.name, in: job?.folder))
            return runs.isEmpty ? nil : Measure(runs: runs, worked: since(hold.began, paused))
        }
        // Three runs of its own name before one or two, whichever ledger has them (T351). heavy-run's one or two are its own only under its own name: a step's say nothing of its script.
        let steinras = gate(alike: false), heavys = heavy(alike: false), isStep = job.map { $0.name != hold?.name } ?? false
        return [steinras, heavys].compactMap { $0 }.first { $0.runs.count >= PastRuns.fewest } ?? steinras ?? (isStep ? nil : heavys) ?? gate(alike: true) ?? heavy(alike: true)
    }

    private func since(_ start: Date?, _ paused: TimeInterval = 0) -> TimeInterval? { start.map { max(0, now.timeIntervalSince($0) - paused) } }

    /// Seconds it has worked, as its row says it; nil when its start is unread.
    public func worked(_ row: JobCards.Row) -> TimeInterval? {
        switch row.job {
        case .work(let w): since(w.heavy?.began, pausedFor(w.key)) ?? gateWorked(w.pid) ?? since(w.started, pausedFor(w.key))
        case .render(let r, _): since(renderHolds[r.id]?.began, renderPausedFor(r.id)) ?? gateWorked(r.id) ?? since(r.state.renders, renderPausedFor(r.id))
        case .starting(let j): since(j.grantedAt)
        case .heavy(let l): since(l.started)
        case .waiting, .reserved: nil
        }
    }

    /// Of a job that runs. A render's pace comes first: it is its own, today's.
    public func left(_ row: JobCards.Row) -> TimeLeft {
        let measure = measure(row), past = TimeLeft.of(measure.runs, worked: measure.worked)
        guard case .render(let r, _) = row.job, let done = r.framesDone, let total = r.state.frames else { return past }
        // All are written and it works on, on the film or its next step: how long that takes only its earlier runs can say. "0m left" had
        // "Mac free in" say that nothing ran (T224).
        if done >= total { return past.seconds == nil ? .unknown : past }
        return worked(row).flatMap { Progress.eta(elapsed: $0, done: done, total: total) }.map(TimeLeft.about) ?? past
    }

    /// How long a job that waits will take; nil when nobody can say.
    public func typical(_ row: JobCards.Row) -> TimeInterval? { PastRuns.middle(measure(row).runs) }

    /// Seconds until the machine is free of all of them (`AllDone`); nil while one of them has no known end. A paused job is not at work, a timed
    /// one begins when its agent said, and a program that only stands there (a server nobody asks) keeps nothing busy.
    public func allDone(_ cards: JobCards) -> TimeInterval? {
        let rows = cards.cards.flatMap(\.rows).filter(\.isJob)
        let waiting = rows.filter { row in
            guard row.standing == .waiting else { return false }
            guard case .waiting(let w, _) = row.job else { return true }
            if case .timed = w.wait { return false }
            return w.isStopped != true
        }
        return AllDone.seconds(left: rows.filter { $0.standing == .running && !stands($0) }.map { left($0).seconds }, waiting: waiting.map(typical))
    }

    private func stands(_ row: JobCards.Row) -> Bool {
        guard case .work(let w) = row.job, w.kind == .command, !w.viaGate, w.heavy == nil, let cpu = w.cpuPercent else { return false }
        return cpu < SessionActivity.busyCommandPercent
    }
}
