import AppKit
import Darwin
import os
import PulseCore
import PulseText
import PulseProbes

/// What My jobs can act on — the processes behind its rows — and the owner's run order (2026-11-14, DECISIONS). Lives as
/// long as Pulse: the order goes on with the window closed, and everything Pulse paused is resumed when Pulse quits.
///
/// The one place that turns the process list into the work list: My jobs' 5 s refresh and the order's own 2 s check
/// both go through `observe`, so the rows and the order never disagree about what runs.
@MainActor @Observable
final class WorkControl {
    /// One for the app: the order and the paused list must outlive the page, and the Dock delegate wakes them at quit.
    static let shared = WorkControl()
    private init() {}

    /// A row's handle: the job's process and how it is ended.
    struct Target: Sendable, Equatable {
        var key: JobKey
        var name: String
        /// The Claude app: Stop and Force quit go through AppKit like the Dock's.
        var isApp = false
        /// Renders and commands; not a Claude Code session, the Claude app or a gate job (`WorkItem.joinsOrder`).
        var joinsOrder = true
        /// A render: in the order it waits while the GPU is busy (`RunOrder.Entry.gpu`).
        var gpu = false
    }

    /// Owner's rule (first message, 2026-11-12): force quit only after a second confirmation — and only once a stop has
    /// had this long to work.
    static let forceAfter: TimeInterval = 10
    /// While an order is on or a stop is pending. One read of the process list takes 2.3 ms (819 pids, measured
    /// 2026-11-14), so this costs ~0.1 % CPU only while it runs; with no order nothing ticks.
    static let tick: Duration = .seconds(2)

    /// Renders, commands and Claude sessions found in the process list (`ActiveWork`), whoever started them —
    /// render-run's renders left out (they have their own rows).
    private(set) var work: [WorkItem] = []
    /// The rows My jobs shows: `work` without the idle Claude Code sessions (`SessionActivity.listed`).
    var listed: [WorkItem] { SessionActivity.listed(work, states: sessions) }
    /// Each Claude Code session's state (T28): working, or idle since when. A session missing here is unknown.
    private(set) var sessions: [Int32: SessionActivity.State] = [:]
    /// render-run's renders, as last read.
    private(set) var renders: [JobsProbe.Render] = []
    private(set) var order = RunOrder()
    /// The conductor (T30): answers red memory pressure for every render and command. Only `conduct` steps it.
    private(set) var conductor = Conductor()
    /// Jobs the conductor slowed → the processes it put in background mode, so calm, the owner, quit and a crash bring
    /// back exactly those.
    private(set) var slowed: [JobKey: [JobKey]] = [:]
    /// The owner's switch in Settings (on unless he turned it off).
    static let conductorKey = "conductor"
    static var conductorOn: Bool { UserDefaults.standard.object(forKey: conductorKey) as? Bool ?? true }
    /// Jobs Pulse paused (Pause or the order) → the processes it stopped, so Resume and Pulse's quit wake exactly those.
    private(set) var held: [JobKey: [JobKey]] = [:]
    /// When each held job was paused: only a reading taken after it can say the job runs again.
    private var heldAt: [JobKey: Date] = [:]
    /// Jobs asked to stop → when. Force quit is offered `forceAfter` seconds later if the job still runs.
    private(set) var stopping: [JobKey: Date] = [:]
    var message: String?
    /// `--order-selftest` only: which new work may join, and which jobs the conductor may touch, so the test never
    /// pauses or slows another session's job. nil = all.
    var arrivalFilter: ((JobKey) -> Bool)?
    /// `--order-selftest` only: the Mac's room as the test sets it, so "no room", "room" and "red" can each be shown on
    /// real processes. nil = the gate's own reading.
    var readingOverride: GateReading?

    private var rows: [ProcessRow] = []
    /// Gate jobs seen as renders: they stay renders while they live (`ActiveWork.keepGateRenders`).
    private var gateRendered: Set<JobKey> = []
    private var lastCPU: [Int32: UInt64] = [:]
    private var lastRead: Date?
    /// The last read had one before it, so its CPU percents — and with them which Blender or Unreal is rendering rather
    /// than only open (`ActiveWork.busyPercent`) — are known.
    private var cpuKnown = false
    private var ticker: Task<Void, Never>?

    /// Whether a render runs now (`ActiveWork.renderRunning`); nil when the process list is older than `maxAge` or its
    /// CPU is not known yet — the gate then holds GPU jobs to the stricter limit, never reading unknown as room.
    func renderRunning(now: Date, maxAge: TimeInterval) -> Bool? {
        guard cpuKnown, let lastRead, now.timeIntervalSince(lastRead) <= maxAge else { return nil }
        return ActiveWork.renderRunning(work, renderRunPIDs: renders.map(\.state.pid),
                                        waiting: ActiveWork.waitingAtGate(rows)) { isPaused(pid: $0) }
    }

    /// Whether the process list is older than `age` (or was never read).
    func readOlder(than age: TimeInterval, now: Date) -> Bool { lastRead.map { now.timeIntervalSince($0) > age } ?? true }
    private var freshness = Freshness()
    private let heldFile = StoredJSON<[JobKey]>(url: StoredJSON<[JobKey]>.supportURL("held.json"), fresh: [])
    private let slowedFile = StoredJSON<[JobKey]>(url: StoredJSON<[JobKey]>.supportURL("slowed.json"), fresh: [])
    /// The paused list changes several times in one step (pause B, pause C); its saves land in that order.
    private let saves = InOrder()
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "jobs")

    // MARK: - Reading

    /// Called by My jobs' refresh with what it already read, and by the order's own tick.
    /// - readAt: when `rows` were read. A reading older than one already applied is dropped (`Freshness`).
    func observe(rows: [ProcessRow], renders: [JobsProbe.Render], readAt: Date) async {
        guard freshness.accept(readAt) else { return }
        let now = readAt
        let interval = lastRead.map { now.timeIntervalSince($0) } ?? 0
        let previous = lastCPU
        let wrapped = Set(renders.map(\.state.pid))
        let gateNames = Dictionary((GateKeeper.shared.state?.running ?? []).compactMap { j in j.pid.map { ($0, j.name) } },
                                   uniquingKeysWith: { a, _ in a })
        let (found, states) = await Task.detached(priority: .utility) {
            let found = ActiveWork.find(rows, previous: previous, interval: interval, myUID: getuid(), wrapped: wrapped,
                                        gateNames: gateNames, now: now,
                                        cwd: ProcessProbe.cwd, arguments: ProcessProbe.arguments)
            let busy = SessionActivity.busySessions(found)
            return (found, SessionActivity.states(found, busy: busy, now: now) { TranscriptProbe.writes(folder: $0) })
        }.value
        // A newer reading may have been applied while this one waited.
        guard freshness.newest == readAt else { return }
        let kept = ActiveWork.keepGateRenders(found, rendered: gateRendered)
        work = kept.items
        gateRendered = kept.rendered
        sessions = states
        lastCPU = Dictionary(rows.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
        cpuKnown = !previous.isEmpty && interval > 0
        lastRead = now
        self.rows = rows
        self.renders = renders
        apply(stepOrder(now: now))
        forgetGone(readAt: readAt)
        schedule()
    }

    private var living: Set<JobKey> { Set(rows.map(JobKey.init)) }

    /// Every row's job in page order: the work list, then render-run's renders. A render may keep the GPU busy.
    private var orderable: [(key: JobKey, name: String, gpu: Bool)] {
        work.filter(\.joinsOrder).map { ($0.key, $0.name + ($0.detail.isEmpty ? "" : " · " + $0.detail), $0.kind == .render) }
            + renders.compactMap { r in target(render: r).flatMap { $0.joinsOrder ? ($0.key, $0.name, true) : nil } }
    }

    /// The listed jobs new work is taken from (`step` uses `work` only to find arrivals). A command another app or
    /// agent started joins only when the owner adds it (`WorkItem.byAppOrAgent`).
    private var arrivals: [(key: JobKey, name: String, gpu: Bool)] {
        let own = orderable.filter { !ownerOnly.contains($0.key) }
        guard let arrivalFilter else { return own }
        return own.filter { arrivalFilter($0.key) }
    }

    /// Rows the order and the conductor take only once the owner put them in the order (`ActiveWork.autoManaged`).
    private var ownerOnly: Set<JobKey> {
        let auto = Set(ActiveWork.autoManaged(work) { order.position(of: $0) != nil }.map(\.key))
        return Set(work.filter(\.joinsOrder).map(\.key)).subtracting(auto)
    }

    func target(_ w: WorkItem) -> Target {
        Target(key: w.key, name: w.name, isApp: w.kind == .claudeApp, joinsOrder: w.joinsOrder, gpu: w.kind == .render)
    }

    /// nil until the render's process has been seen in the process list (its start time makes the key).
    /// A render the gate started (`steinra run -- render-run.sh …`) is queued by the gate, never by the run order too.
    func target(render r: JobsProbe.Render) -> Target? {
        rows.first { $0.pid == r.state.pid }.map {
            Target(key: JobKey($0), name: r.state.name, joinsOrder: !ActiveWork.startedByGate($0.pid, rows: rows), gpu: true)
        }
    }

    func isPaused(_ key: JobKey) -> Bool { held[key] != nil || rows.contains { JobKey($0) == key && $0.isStopped } }

    /// For the gate's state, which knows its jobs by pid.
    func isPaused(pid: Int32) -> Bool { held.keys.contains { $0.pid == pid } || rows.contains { $0.pid == pid && $0.isStopped } }

    func isSlowed(_ key: JobKey) -> Bool { slowed[key] != nil }

    func canForceQuit(_ key: JobKey, now: Date = Date()) -> Bool {
        stopping[key].map { now.timeIntervalSince($0) >= Self.forceAfter } ?? false
    }

    // MARK: - The owner's buttons

    /// The owner's Pause takes the job out of the order, as his Resume does: left in, the order's next step (5 s) let #1
    /// or a job with room run again, so "Pause all" woke it at once (the laptop's d2728e51, ported T123).
    func pause(_ t: Target) {
        spare(t.key)
        if order.position(of: t.key) != nil { order.remove(t.key) }
        guard held[t.key] == nil else { return }
        hold(t.key)
        message = tf(.jobPausedNote, ["job": t.name])
    }

    func resume(_ t: Target) {
        spare(t.key)
        if order.position(of: t.key) != nil { order.remove(t.key) }
        release(t.key)
        // Someone else's pause (Ctrl-Z in a shell) is not in `held`: wake the process itself.
        ProcessControl.send(.resume, to: [t.key])
        message = tf(.jobResumedNote, ["job": t.name])
        refreshSoon()
    }

    func stop(_ t: Target) {
        spare(t.key)
        if order.position(of: t.key) != nil { order.remove(t.key) }
        heldAt[t.key] = nil
        let members = held.removeValue(forKey: t.key) ?? self.members(of: t.key)
        saveHeld()
        if t.isApp {
            ProcessControl.send(.resume, to: members)  // a paused app cannot answer the quit request
            _ = ProcessControl.quitApp(t.key, force: false)
        } else {
            ProcessControl.send(.stop, to: members)
        }
        stopping[t.key] = Date()
        Self.log.notice("stop requested")
        message = tf(.jobStopAsked, ["job": t.name, "time": Format.duration(Self.forceAfter)])
        refreshSoon()
    }

    func forceQuit(_ t: Target) {
        if t.isApp {
            _ = ProcessControl.quitApp(t.key, force: true)
        } else {
            ProcessControl.send(.forceQuit, to: members(of: t.key))
        }
        Self.log.notice("force quit")
        message = tf(.jobForceQuitDone, ["job": t.name])
        refreshSoon()
    }

    func addToOrder(_ t: Target) {
        guard t.joinsOrder else { return }
        order.add(t.key, name: t.name, gpu: t.gpu, present: orderable.map(\.key))
        apply(stepOrder(now: Date()))
        // "Waits as #N" only when it waits: a job the Mac had room for runs at once and its row says "running" (T123).
        message = order.entries.count == 1 ? tf(.orderFirstNote, ["job": t.name])
            : order.isRunning(t.key) ? nil : tf(.orderWaitsAs, ["job": t.name, "place": numberText(order.entries.count)])
        schedule()
    }

    func removeFromOrder(_ key: JobKey) {
        spare(key)
        order.remove(key)
        release(key)
        schedule()
    }

    func move(_ key: JobKey, by offset: Int) {
        order.move(key, by: offset)
        apply(stepOrder(now: Date()))
    }

    func leaveRunning(_ key: JobKey) { order.leaveRunning(key) }

    /// T48's "Pause all jobs": every render and command My jobs lists — the gate's jobs and render-run's renders
    /// included — that is not paused already. Claude Code sessions and the Claude app are never touched: a paused session
    /// is an agent frozen mid-answer. Reads the process list first, since My jobs may not have read it for a while.
    /// Returns how many it paused; "Resume all" (or `resumeAll`) wakes them.
    func pauseAll() async -> Int {
        await readAndObserve()
        let targets = listed.filter { $0.kind == .render || $0.kind == .command }.map(target)
            + renders.compactMap { target(render: $0) }
        var paused = 0
        for t in targets where !isPaused(t.key) {
            pause(t)
            paused += 1
        }
        // One note for the lot, not the last job's own "Paused …".
        if paused > 1 { message = tf(.intentPaused, ["count": numberText(paused)]) }
        return paused
    }

    /// Ends the order and wakes everything Pulse paused.
    func resumeAll() {
        order.reset()
        for key in Array(held.keys) { release(key) }
        undoConductor()
        message = tf(.orderCleared, ["app": ThisApp.name])
        schedule()
    }

    // MARK: - The conductor (T30)

    /// One look by the conductor, after each gate look (every 5 s). With pressure not red and nothing to undo it reads
    /// nothing — the process list is read only while the conductor has work (2.3 ms a read, measured 2026-11-14).
    /// - byTest: `--order-selftest`'s own call; while the test sets the Mac's room (`readingOverride`), the gate's real
    ///   looks do not drive the conductor, so the test's clock is the only one.
    func conduct(reading: GateReading, now: Date, byTest: Bool = false) async {
        guard byTest || readingOverride == nil else { return }
        guard Self.conductorOn else {
            if conductor.isActing { undoConductor() }
            return
        }
        guard reading.pressure == .critical || Heat.isHot(reading.hottestSoC) || conductor.isActing else { return }
        if lastRead.map({ now.timeIntervalSince($0) > 4 }) ?? true { await readAndObserve() }
        let gateJobs = Set(GateKeeper.shared.children)
        var seen = Set<JobKey>()
        let ownerOnly = self.ownerOnly
        let candidates = (orderable.map(\.key).filter { !ownerOnly.contains($0) } + gateJobs.filter(living.contains)).filter { key in
            // Paused by someone else (the owner, the order's wait, Ctrl-Z) is not the conductor's to touch.
            seen.insert(key).inserted && (conductor.levels[key] == .paused || !isPaused(key))
                && (arrivalFilter?(key) ?? true)
        }
        let jobs = candidates.map { Conductor.Job(key: $0, place: order.position(of: $0)) }
        let change = conductor.step(jobs: jobs, pressure: reading.pressure, heat: reading.hottestSoC,
                                       hold: reading.gamerMode, now: now)
        // A job the conductor let go of — ended, paused by someone else, spared — does not stay slowed.
        for key in slowed.keys where conductor.levels[key] == nil { unslow(key) }
        // One it had paused whose row went away while it still runs is woken, not left frozen.
        for key in conductor.letGo where living.contains(key) { release(key) }
        guard let change else { return }
        switch change {
        case .slow(let key):
            let reached = ProcessControl.background(true, members(of: key))
            if !reached.isEmpty { slowed[key] = reached; saveSlowed() }
            Self.log.notice("conductor: slowed the least needed job, \(Self.cause(reading), privacy: .public)")
        case .pause(let key):
            hold(key)
            Self.log.notice("conductor: paused the least needed job, \(Self.cause(reading), privacy: .public) still")
        case .resume(let key):
            release(key)
            Self.log.notice("conductor: resumed a job (slowed) after calm")
        case .unslow(let key):
            unslow(key)
            Self.log.notice("conductor: a job back to full speed after calm")
        }
        refreshSoon()
    }

    /// Why the conductor stepped, for the log: memory, the chip's heat (T94), or both.
    private static func cause(_ reading: GateReading) -> String {
        let red = reading.pressure == .critical, hot = Heat.isHot(reading.hottestSoC)
        return red && hot ? "memory pressure red and chip hot" : hot ? "chip hot" : "memory pressure red"  // not words: log only
    }

    /// The owner acted on the job himself: the conductor lets go of it, and a slowing it did is undone (a pause the
    /// owner's own button answers).
    private func spare(_ key: JobKey) {
        if conductor.spare(key) != nil { unslow(key) }
    }

    /// Switched off, "Resume all", or Steinra quits: every job the conductor slowed or paused runs at full speed again.
    private func undoConductor() {
        for (key, level) in conductor.reset() where level == .paused { release(key) }
        for key in Array(slowed.keys) { unslow(key) }
    }

    private func unslow(_ key: JobKey) {
        guard let members = slowed.removeValue(forKey: key) else { return }
        ProcessControl.background(false, members)
        saveSlowed()
    }

    private func saveSlowed() {
        let keys = slowed.values.flatMap { $0 }, file = slowedFile, log = Self.log
        saves.run {
            do { try file.save(keys) } catch { log.error("slowed.json not saved: \(error.localizedDescription, privacy: .public)") }
        }
    }

    // MARK: - Pulse's own life

    /// At quit: a job Pulse paused must not stay frozen with nobody left to resume it.
    func wakeEverythingBeforeQuit() {
        ProcessControl.send(.resume, to: held.values.flatMap { $0 })
        ProcessControl.background(false, slowed.values.flatMap { $0 })
        held = [:]
        heldAt = [:]
        slowed = [:]
        _ = conductor.reset()
        // Written before the process ends, not on a background task that quitting would cut off.
        try? heldFile.save([])
        try? slowedFile.save([])
    }

    /// At launch: Pulse may have died (crash, force quit) holding jobs paused. Resume them; the start-time check skips any
    /// pid a new process took meanwhile.
    func recoverAfterCrash() async {
        let file = heldFile, slowFile = slowedFile
        let (keys, slowKeys) = await Task.detached(priority: .utility) { (file.current(), slowFile.current()) }.value
        if !slowKeys.isEmpty {
            let back = ProcessControl.background(false, slowKeys)
            Self.log.notice("back to full speed: \(back.count, privacy: .public) of \(slowKeys.count, privacy: .public) processes left slowed")
            saveSlowed()
        }
        guard !keys.isEmpty else { return }
        let woke = ProcessControl.send(.resume, to: keys)
        Self.log.notice("resumed \(woke.count, privacy: .public) of \(keys.count, privacy: .public) processes left paused")
        saveHeld()
    }

    // MARK: - Inside

    /// The order's look, with the gate's reading of the Mac (T30): waiting jobs go on while there is room.
    private func stepOrder(now: Date) -> RunOrder.Step {
        let gate = GateKeeper.shared
        if let readingOverride { return order.step(living: living, work: arrivals, now: now, reading: readingOverride) }
        return order.step(living: living, work: arrivals, now: now, reading: gate.freshReading(now: now), others: gate.loading(now: now))
    }

    /// Wakes the jobs the order lets run, pauses the ones that wait.
    private func apply(_ step: RunOrder.Step) {
        for key in step.ended { release(key) }
        // A job the conductor paused for red stays paused until calm: the order's room rule is not the one to wake it.
        for key in [step.run].compactMap({ $0 }) + step.alsoRun where conductor.levels[key] != .paused { release(key) }
        for key in step.wait where held[key] == nil { hold(key) }
        if !step.joined.isEmpty { message = tf(.orderJoined, ["count": numberText(step.joined.count)]) }
    }

    private func hold(_ key: JobKey) {
        let paused = ProcessControl.send(.pause, to: members(of: key))
        guard !paused.isEmpty else { return }  // gone meanwhile: nothing to wake later
        held[key] = paused
        heldAt[key] = Date()
        saveHeld()
    }

    private func release(_ key: JobKey) {
        heldAt[key] = nil
        guard let members = held.removeValue(forKey: key) else { return }
        ProcessControl.send(.resume, to: members)
        saveHeld()
    }

    /// The job's processes: the Claude app → every process in Claude.app's tree except the Claude Code sessions and
    /// commands, which are rows of their own; any other job → its process and what runs under it.
    private func members(of key: JobKey) -> [JobKey] {
        // A pid a newer process took is not this job: no tree is built from it.
        guard living.contains(key) else { return [] }
        let roots = Set(work.map(\.pid)).union(renders.map(\.state.pid)).subtracting([key.pid])
        return ProcessTree.members(of: key.pid, rows: rows, myUID: getuid(), otherRoots: roots, never: [getpid()])
            .map(JobKey.init)
    }

    /// Jobs that ended by themselves or by a stop: nothing left to wake or to force quit. And a job Pulse paused that
    /// something else woke — a Quit (it wakes the app first), `fg`, `kill -CONT` — is no longer Pulse's: it leaves the
    /// paused list and the order, so the row does not say "paused" while it runs (change scan, 2026-11-14).
    private func forgetGone(readAt: Date) {
        let alive = living
        stopping = stopping.filter { alive.contains($0.key) }
        for key in held.keys where !alive.contains(key) { release(key) }
        for key in slowed.keys where !alive.contains(key) { slowed[key] = nil; saveSlowed() }
        let running = Set(rows.filter { !$0.isStopped }.map(JobKey.init))
        // A job paused after this reading was taken shows running in it: only older pauses are judged.
        for key in held.keys where running.contains(key) && (heldAt[key] ?? .distantFuture) < readAt {
            // Its other processes were paused with it and nobody woke them: wake them too, or they stay frozen.
            release(key)
            _ = conductor.spare(key)
            if order.position(of: key) != nil { order.remove(key) }
        }
    }

    private func saveHeld() {
        let keys = held.values.flatMap { $0 }, file = heldFile, log = Self.log
        saves.run {
            do { try file.save(keys) } catch { log.error("held.json not saved: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Ticks while an order is on or a stop waits for its Force quit; otherwise nothing runs.
    private func schedule() {
        let needed = order.isOn || !stopping.isEmpty
        if !needed { ticker?.cancel(); ticker = nil; return }
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tick)
                guard let self, !Task.isCancelled else { return }
                await self.readAndObserve()
            }
        }
    }

    private func refreshSoon() {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            await readAndObserve()
        }
    }

    func readAndObserve() async {
        let readAt = Date()
        let (rows, renders) = await Task.detached(priority: .utility) {
            (ProcessProbe().read(includeUnreadable: true), JobsProbe.renders())
        }.value
        // No list is no news: the last reading stands, rather than every job read as ended.
        guard let rows else { return }
        await observe(rows: rows, renders: renders, readAt: readAt)
    }
}
