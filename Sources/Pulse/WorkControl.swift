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
        /// The program that wakes it whenever it is paused (`WorkItem.wokenBy`): it gets no Pause.
        var wokenBy: String? = nil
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
    @ObservationIgnored private(set) var renders: [JobsProbe.Render] = []
    private(set) var order = RunOrder()
    /// Why the first waiting job waits. Apart from `order`: its numbers move on every gate look, and in `order` they drew
    /// every row's buttons again (T148).
    private(set) var orderWait: GateWait?
    /// The conductor (T30): answers red memory pressure for every render and command. Only `conduct` steps it. No view
    /// reads it, and it steps every 5 s while the chip is hot.
    @ObservationIgnored private(set) var conductor = Conductor()
    /// Jobs the conductor slowed → the processes it put in background mode, so calm, the owner, quit and a crash bring
    /// back exactly those.
    private(set) var slowed: [JobKey: [JobKey]] = [:]
    /// Jobs given back since the last read: what they started after the read before is given back by the next one.
    @ObservationIgnored private var unslowed: [JobKey: [JobKey]] = [:]
    /// The owner's switch in Settings (on unless he turned it off).
    static let conductorKey = "conductor"
    static var conductorOn: Bool { UserDefaults.standard.object(forKey: conductorKey) as? Bool ?? true }
    /// Jobs Pulse paused (Pause or the order) → the processes it stopped, so Resume and Pulse's quit wake exactly those.
    private(set) var held: [JobKey: [JobKey]] = [:]
    /// Held jobs of a Terminal tab → the tab's shells, stopped with the job (`ProcessControl.tabShells`).
    @ObservationIgnored private var heldShells: [JobKey: [JobKey]] = [:]
    /// CPU % of render-run's renders, by pid: they have no row in `work`.
    @ObservationIgnored private var renderCPU: [Int32: Double] = [:]
    /// When each held job was paused: only a reading taken after it can say the job runs again.
    @ObservationIgnored private var heldAt: [JobKey: ContinuousClock.Instant] = [:]
    /// Jobs asked to stop → when. Force quit is offered `forceAfter` seconds later if the job still runs.
    private(set) var stopping: [JobKey: Date] = [:]
    var message: String?
    /// `--order-selftest` only: which new work may join, and which jobs the conductor may touch, so the test never
    /// pauses or slows another session's job. nil = all.
    @ObservationIgnored var arrivalFilter: ((JobKey) -> Bool)?
    /// `--order-selftest` only: the Mac's room as the test sets it, so "no room", "room" and "red" can each be shown on
    /// real processes. nil = the gate's own reading.
    @ObservationIgnored var readingOverride: GateReading?

    // T145b: what only this class reads is not observed. `observe` set every property each read (the 1,160-process list
    // too), so every row's buttons (`JobControls`) were drawn again every 5 s, ~12 of them a read with nothing changed;
    // what views read is set only when it changed.
    @ObservationIgnored private var rows: [ProcessRow] = []
    /// The listed processes that are stopped (`isPaused`): what views needed of `rows`.
    private(set) var stopped: Set<JobKey> = []
    /// Each render-run render's handle, by its pid, once its process has been seen (`target(render:)`).
    private var renderTargets: [Int32: Target] = [:]
    @ObservationIgnored private var lastCPU: [Int32: UInt64] = [:]
    @ObservationIgnored private var lastRead: ReadTime?
    /// The last read had one before it, so its CPU percents — and with them which Blender or Unreal is rendering rather
    /// than only open (`ActiveWork.busyPercent`) — are known.
    @ObservationIgnored private var cpuKnown = false
    @ObservationIgnored private var ticker: Task<Void, Never>?

    /// Whether a render runs now (`ActiveWork.renderRunning`); nil when the process list is older than `maxAge` or its
    /// CPU is not known yet — the gate then holds GPU jobs to the stricter limit, never reading unknown as room.
    func renderRunning(maxAge: TimeInterval) -> Bool? {
        guard cpuKnown, let lastRead, lastRead.age() <= maxAge else { return nil }
        return ActiveWork.renderRunning(work, renderRunPIDs: renders.map(\.state.pid),
                                        waiting: ActiveWork.waitingAtGate(rows, arguments: ProcessProbe.arguments)) { isPaused(pid: $0) }
    }

    /// Whether the process list is older than `age` (or was never read).
    func readOlder(than age: TimeInterval) -> Bool { lastRead.map { $0.age() > age } ?? true }
    /// The process list read within `age`, for a reader that would read it again (My jobs' refresh, T145); nil when older.
    func recentRows(within age: TimeInterval) -> [ProcessRow]? { readOlder(than: age) ? nil : rows }
    @ObservationIgnored private var freshness = Freshness()
    @ObservationIgnored private let heldFile = StoredJSON<[JobKey]>(url: StoredJSON<[JobKey]>.supportURL("held.json"), fresh: [])
    /// The owner's pauses a script's close left paused (T174), read and emptied by the next start.
    @ObservationIgnored private let keptFile = StoredJSON<[KeptPause]>(url: StoredJSON<[KeptPause]>.supportURL("kept.json"), fresh: [])
    @ObservationIgnored private let slowedFile = StoredJSON<[JobKey]>(url: StoredJSON<[JobKey]>.supportURL("slowed.json"), fresh: [])
    /// The paused list changes several times in one step (pause B, pause C); its saves land in that order.
    @ObservationIgnored private let saves = InOrder()
    @ObservationIgnored private let lastSave = LastSave()
    /// Whether the jobs' files are this process's to write (`LaunchRole`): set once by `recoverAfterCrash`, at launch. Until
    /// then a quit leaves them for the next Steinra: emptied unread, they left a paused job on no list (2026-12-20).
    @ObservationIgnored private(set) var ownsFiles = false
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "jobs")

    // MARK: - Reading

    /// Called by My jobs' refresh with what it already read, and by the order's own tick.
    /// - readAt: when `rows` were read. A reading older than one already applied is dropped (`Freshness`).
    func observe(rows: [ProcessRow], renders: [JobsProbe.Render], reservations: [Reservation], readAt: ReadTime) async {
        guard freshness.accept(readAt) else { return }
        let now = readAt.date
        let interval = lastRead.map { readAt.awakeSince($0) } ?? 0
        let previous = lastCPU, last = work
        let wrapped = Set(renders.map(\.state.pid))
        let gateNames = Dictionary((GateKeeper.shared.state?.running ?? []).compactMap { j in j.pid.map { ($0, j.name) } },
                                   uniquingKeysWith: { a, _ in a })
        let heavyNames = Dictionary(reservations.map { ($0.pid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let (found, states, wrappedCPU) = await Task.detached(priority: .utility) {
            let found = ActiveWork.find(rows, previous: previous, interval: interval, myUID: getuid(), wrapped: wrapped,
                                        gateNames: gateNames, heavyNames: heavyNames, now: now,
                                        last: last, pipes: ProcessProbe.pipes, underLaunchd: LaunchdProbe.shared.says,
                                        cwd: ProcessProbe.cwd, arguments: ProcessProbe.arguments)
            let busy = SessionActivity.busySessions(found)
            return (found, SessionActivity.states(found, busy: busy, now: now) { TranscriptWatch.shared.writes(folder: $0, now: now) },
                    ActiveWork.cpuPercent(under: wrapped, rows: rows, previous: previous, interval: interval, now: now))
        }.value
        // A newer reading may have been applied while this one waited.
        guard freshness.newest?.isNewer(than: readAt) == false else { return }
        if work != found { work = found }
        if sessions != states { sessions = states }
        lastCPU = Dictionary(rows.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
        cpuKnown = !previous.isEmpty && interval > 0 && interval <= ActiveWork.maxInterval
        lastRead = readAt
        self.rows = rows
        self.renders = renders
        renderCPU = wrappedCPU
        let stoppedNow = Set(rows.filter(\.isStopped).map(JobKey.init))
        if stopped != stoppedNow { stopped = stoppedNow }
        let targets = Self.renderTargets(renders, rows: rows)
        if renderTargets != targets { renderTargets = targets }
        followSlowed()
        apply(stepOrder(now: now))
        forgetGone(readAt: readAt)
        schedule()
    }

    private var living: Set<JobKey> { Set(rows.map(JobKey.init)) }

    /// Every row's job in page order: the work list, then render-run's renders. A render may keep the GPU busy.
    private var orderable: [(key: JobKey, name: String, gpu: Bool)] {
        work.filter(\.joinsOrder).map { ($0.key, $0.name + ($0.tag.isEmpty ? "" : " · " + $0.tag), $0.kind == .render && !$0.isBetweenRenders) }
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
        Target(key: w.key, name: w.name, isApp: w.kind == .claudeApp, joinsOrder: w.joinsOrder, gpu: w.kind == .render && !w.isBetweenRenders,
               wokenBy: w.wokenBy)
    }

    /// nil until the render's process has been seen in the process list (its start time makes the key).
    /// A render the gate started (`steinra run -- render-run.sh …`) is queued by the gate, never by the run order too.
    func target(render r: JobsProbe.Render) -> Target? { renderTargets[r.state.pid] }

    private static func renderTargets(_ renders: [JobsProbe.Render], rows: [ProcessRow]) -> [Int32: Target] {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(renders.compactMap { r in
            byPID[r.state.pid].map {
                let wokenBy = ActiveWork.wokenBy($0.pid, in: byPID)
                return (r.state.pid, Target(key: JobKey($0), name: r.state.name,
                                            joinsOrder: wokenBy == nil && !ActiveWork.startedByGate($0.pid, rows: rows), gpu: true, wokenBy: wokenBy))
            }
        }, uniquingKeysWith: { a, _ in a })
    }

    func isPaused(_ key: JobKey) -> Bool { held[key] != nil || stopped.contains(key) }

    /// For the gate's state, which knows its jobs by pid.
    func isPaused(pid: Int32) -> Bool { held.keys.contains { $0.pid == pid } || stopped.contains { $0.pid == pid } }

    func isSlowed(_ key: JobKey) -> Bool { slowed[key] != nil }

    func canForceQuit(_ key: JobKey, now: Date = Date()) -> Bool {
        // Well before the stop: the clock was set back, and the wait is not served a second time.
        stopping[key].map { !$0.isWithin(Self.forceAfter, of: now) } ?? false
    }

    // MARK: - The owner's buttons

    /// The owner's Pause takes the job out of the order, as his Resume does: left in, the order's next step (5 s) let #1
    /// or a job with room run again, so "Pause all" woke it at once (the laptop's d2728e51, ported T123).
    func pause(_ t: Target) {
        guard t.wokenBy == nil else { return }
        spare(t.key)
        order.remove(t.key)
        guard held[t.key] != nil || hold(t.key) else { return }
        message = tf(.jobPausedNote, ["job": t.name])
    }

    func resume(_ t: Target) {
        spare(t.key)
        order.remove(t.key)
        release(t.key)
        // Someone else's pause (Ctrl-Z in a shell) is not in `held`: wake the process itself.
        ProcessControl.send(.resume, to: [t.key])
        message = tf(.jobResumedNote, ["job": t.name])
        refreshSoon()
    }

    func stop(_ t: Target) {
        spare(t.key)
        order.remove(t.key)
        heldAt[t.key] = nil
        let members = held.removeValue(forKey: t.key) ?? self.members(of: t.key)
        defer { wakeShell(of: t.key) }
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
        defer { wakeShell(of: t.key) }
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
        guard order.position(of: t.key) != nil else { return }  // not taken: its start is unread
        apply(stepOrder(now: Date()))
        // "Waits as #N" only when it waits: a job the Mac had room for runs at once and its row says "running" (T123); #1
        // waits while gamer mode is on.
        message = order.isRunning(t.key) ? (order.entries.count == 1 ? tf(.orderFirstNote, ["job": t.name]) : nil)
            : tf(.orderWaitsAs, ["job": t.name, "place": numberText(order.entries.count)])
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
        for t in targets where t.wokenBy == nil {
            if held[t.key] != nil {
                // Waiting in the order or eased off by the conductor: the owner's pause now, or the first job's pause
                // below made it #1 and it started (T148).
                spare(t.key)
                order.remove(t.key)
            } else if !isPaused(t.key) {
                pause(t)
                paused += 1
            }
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
        if byTest || readOlder(than: 4) { await readAndObserve() }
        let gateJobs = Set(GateKeeper.shared.children)
        var seen = Set<JobKey>()
        let ownerOnly = self.ownerOnly
        let candidates = (orderable.map(\.key).filter { !ownerOnly.contains($0) || conductor.levels[$0] != nil } + gateJobs.filter(living.contains)).filter { key in
            // Paused by someone else (the owner, the order's wait, Ctrl-Z) is not the conductor's to touch.
            seen.insert(key).inserted && (conductor.levels[key] == .paused || !isPaused(key))
                && (arrivalFilter?(key) ?? true)
        }
        let cpu = Dictionary(work.map { ($0.key, $0.cpuPercent) }, uniquingKeysWith: { a, _ in a })
        let jobs = candidates.map { Conductor.Job(key: $0, place: order.position(of: $0), cpu: cpu[$0] ?? renderCPU[$0.pid]) }
        let change = conductor.step(jobs: jobs, pressure: reading.pressure, heat: reading.hottestSoC,
                                       hold: reading.gamerMode, now: now)
        // A job the conductor let go of — ended, paused by someone else, spared — does not stay slowed.
        for key in slowed.keys where conductor.levels[key] == nil { unslow(key) }
        // One it had paused whose row went away while it still runs is woken, not left frozen.
        for key in conductor.letGo where living.contains(key) { wake(key) }
        guard let change else { return }
        switch change {
        case .slow(let key):
            let reached = ProcessControl.background(true, members(of: key))
            guard !reached.isEmpty else { conductor.unreached(key); return }
            slowed[key] = reached
            saveSlowed()
            Self.log.notice("conductor: slowed the least needed job, \(Self.cause(reading), privacy: .public)")
        case .pause(let key):
            guard hold(key) else { conductor.unreached(key); unslow(key); return }
            Self.log.notice("conductor: paused the least needed job, \(Self.cause(reading), privacy: .public) still")
        case .resume(let key):
            wake(key)
            Self.log.notice("conductor: resumed a job (slowed) after calm")
        case .free(let key):
            wake(key)  // its slowing is undone above: it has no level any more
            Self.log.notice("conductor: a job became the most needed and runs at full speed again")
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

    /// The conductor gives a job back. One the run order keeps waiting stays paused, now for the order: woken, it ran
    /// until the order's next look paused it again (T148).
    private func wake(_ key: JobKey) {
        if order.position(of: key) != nil, !order.isRunning(key) { return }
        release(key)
    }

    /// Switched off, "Resume all", or Steinra quits: every job the conductor slowed or paused runs at full speed again.
    private func undoConductor() {
        for (key, level) in conductor.reset() where level == .paused { wake(key) }
        for key in Array(slowed.keys) { unslow(key) }
    }

    private func unslow(_ key: JobKey) {
        guard let members = slowed.removeValue(forKey: key) else { return }
        ProcessControl.background(false, members)
        unslowed[key] = members
        saveSlowed()
        refreshSoon()
    }

    /// These and everything under them now: asked of each, since the job's own process may have ended before its helpers.
    private func started(by known: [JobKey]) -> [JobKey] {
        var seen = Set<JobKey>()
        return known.flatMap(members(of:)).filter { seen.insert($0).inserted }
    }

    /// A process started by a slowed one is born in background mode and stays there when its parent is given back (T148,
    /// measured 2026-12-19): each read adds it to what calm, the owner, quit and a crash give back.
    private func followSlowed() {
        for (key, known) in unslowed where slowed[key] == nil { ProcessControl.background(false, started(by: known)) }
        unslowed = [:]
        var found = false
        for (key, known) in slowed {
            let seen = Set(known), born = started(by: known).filter { !seen.contains($0) }
            guard !born.isEmpty else { continue }
            slowed[key] = known + born
            found = true
        }
        if found { saveSlowed() }
    }

    private func saveSlowed() {
        let keys = slowed.values.flatMap { $0 }, file = slowedFile, log = Self.log
        guard ownsFiles else { return }
        saves.run { [lastSave] in
            lastSave.save {
                do { try file.save(keys) } catch { log.error("slowed.json not saved: \(error.localizedDescription, privacy: .public)") }
            }
        }
    }

    // MARK: - Pulse's own life

    /// At quit: a job Pulse paused must not stay frozen with nobody left to resume it - except, when a script closes
    /// Steinra for a moment (an install, a test copy), the jobs the owner paused himself (owner, 2026-12-19, T174): they
    /// stay paused and on held.json, and kept.json tells the next Steinra to take them up.
    func wakeEverythingBeforeQuit(keepingOwnerPauses: Bool = false) {
        let kept = keepingOwnerPauses && ownsFiles ? KeptPause.owners(held: held, shells: heldShells, order: order, conductor: conductor) : []
        let stay = Set(kept.map(\.job)), stayShells = Set(kept.flatMap { $0.shells ?? [] })
        // What slowed jobs started since the last read goes back too.
        if !slowed.isEmpty || !unslowed.isEmpty {
            if let now = ProcessProbe.shared.read(includeUnreadable: true) { rows = now }
            followSlowed()
        }
        ProcessControl.send(.resume, to: held.filter { !stay.contains($0.key) }.values.flatMap { $0 }
            + heldShells.values.flatMap { $0.reversed() }.filter { !stayShells.contains($0) })
        heldShells = [:]
        ProcessControl.background(false, slowed.values.flatMap { $0 })
        held = [:]
        heldAt = [:]
        slowed = [:]
        _ = conductor.reset()
        // Written before the process ends, not on a background task that quitting would cut off. held.json first: cut
        // between the two, the next start wakes everything, as after a crash.
        guard ownsFiles else { return }
        lastSave.last {
            try? heldFile.save(kept.flatMap(\.processes) + kept.flatMap { ($0.shells ?? []).reversed() })
            try? keptFile.save(kept)
            try? slowedFile.save([])
        }
    }

    /// At launch: Pulse may have died (crash, force quit) holding jobs paused. Resume them; the start-time check skips any
    /// pid a new process took meanwhile. The owner's pauses a script's close kept stay paused and are Steinra's again: his
    /// Resume, his Quit and a crash restart wake them. Three small files read on the main thread, before anything can pause a
    /// job or quit: read in the background, a quit or a Pause could come first and write over them.
    func recoverAfterCrash() {
        ownsFiles = true
        let kept = keptFile.current(), listed = heldFile.current(), slowKeys = slowedFile.current()
        // Emptied before they are taken up, so a crash from here on wakes them.
        if !kept.isEmpty { try? keptFile.save([]) }
        let (keys, adopt) = KeptPause.recovery(held: listed, kept: kept, alive: ProcessProbe.alive)
        for pause in adopt {
            held[pause.job] = pause.processes
            heldAt[pause.job] = .now
            if let shells = pause.shells, !shells.isEmpty { heldShells[pause.job] = shells }
        }
        if !adopt.isEmpty {
            Self.log.notice("kept \(adopt.count, privacy: .public) of the owner's pauses from before")
            saveHeld()
            schedule()
        }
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
    /// Steps a copy: `step` is mutating, and stepping `order` itself told every view reading it (each row's buttons) that
    /// it changed on every read, an empty order too (T145b).
    private func stepOrder(now: Date) -> RunOrder.Step {
        let gate = GateKeeper.shared
        let work = arrivals
        // One the conductor paused is its own business: it keeps its ten seconds, and calm wakes it.
        let paused = Set(work.map(\.key).filter { conductor.levels[$0] != .paused && isPaused($0) })
        var next = order
        let step = readingOverride.map { next.step(living: living, work: work, now: now, reading: $0, paused: paused) }
            ?? next.step(living: living, work: work, now: now, reading: gate.freshReading(now: now), others: gate.loading(now: now),
                         paused: paused, gamerMode: gate.gamerMode)
        if orderWait != next.waitReason { orderWait = next.waitReason }
        let quiet = next.withoutReason
        if quiet != order { order = quiet }
        return step
    }

    /// Wakes the jobs the order lets run, pauses the ones that wait.
    private func apply(_ step: RunOrder.Step) {
        for key in step.ended { release(key) }
        // A job the conductor paused for red stays paused until calm: the order's room rule is not the one to wake it.
        for key in [step.run].compactMap({ $0 }) + step.alsoRun where conductor.levels[key] != .paused { release(key) }
        for key in step.wait where held[key] == nil { hold(key) }
        if !step.joined.isEmpty { message = tf(.orderJoined, ["count": numberText(step.joined.count)]) }
    }

    /// false when no process was reached.
    @discardableResult
    private func hold(_ key: JobKey) -> Bool {
        let shells = ProcessControl.tabShells(of: key, held: Set(heldShells.values.joined()))
        ProcessControl.send(.pause, to: shells)
        if !shells.isEmpty { heldShells[key] = shells }
        let paused = ProcessControl.send(.pause, to: members(of: key))
        guard !paused.isEmpty else {  // gone meanwhile: nothing to wake later
            wakeShell(of: key)
            return false
        }
        held[key] = paused
        heldAt[key] = .now
        saveHeld()
        schedule()
        return true
    }

    private func release(_ key: JobKey) {
        heldAt[key] = nil
        // Read before removing: a removal of a missing key still tells every view reading `held` that it changed, and the
        // order releases its running jobs on every read (T145b).
        guard held[key] != nil, let members = held.removeValue(forKey: key) else { return }
        ProcessControl.send(.resume, to: members)
        wakeShell(of: key)
        saveHeld()
    }

    /// After its job, so the shell never sees it stopped.
    private func wakeShell(of key: JobKey) {
        guard let shells = heldShells.removeValue(forKey: key) else { return }
        // One that another paused job of the tab still needs stays.
        let needed = Set(heldShells.values.joined())
        ProcessControl.send(.resume, to: shells.reversed().filter { !needed.contains($0) })
    }

    /// The job's processes: the Claude app → every process in Claude.app's tree except the Claude Code sessions and
    /// commands, which are rows of their own; any other job → its process and what runs under it.
    private func members(of key: JobKey) -> [JobKey] {
        // A pid a newer process took is not this job: no tree is built from it.
        guard living.contains(key) else { return [] }
        // A pipeline is one row (T144): its other commands go with it.
        let pipeline = work.first { $0.key == key }?.pipeline ?? []
        let roots = ProcessTree.otherRoots(work, wrapped: renders.map(\.state.pid), than: key)
        return ProcessTree.members(of: key.pid, pipeline: pipeline, rows: rows, myUID: getuid(), otherRoots: roots,
                                   never: [getpid()]).map(JobKey.init)
    }

    /// Jobs that ended by themselves or by a stop: nothing left to wake or to force quit. And a job Pulse paused that
    /// something else woke — a Quit (it wakes the app first), `fg`, `kill -CONT` — is no longer Pulse's: it leaves the
    /// paused list and the order, so the row does not say "paused" while it runs (change scan, 2026-11-14).
    private func forgetGone(readAt: ReadTime) {
        let alive = living
        if stopping.keys.contains(where: { !alive.contains($0) }) { stopping = stopping.filter { alive.contains($0.key) } }
        for key in held.keys where !alive.contains(key) { release(key) }
        for key in slowed.keys where !alive.contains(key) { unslow(key) }
        let running = Set(rows.filter { !$0.isStopped }.map(JobKey.init))
        // A job paused after this reading was taken shows running in it: only older pauses are judged.
        for key in held.keys where running.contains(key) && (heldAt[key].map { $0 < readAt.steady } ?? false) {
            // Its other processes were paused with it and nobody woke them: wake them too, or they stay frozen.
            release(key)
            spare(key)
            if order.position(of: key) != nil { order.remove(key) }
        }
    }

    private func saveHeld() {
        // The shells last: woken after their jobs.
        let keys = held.values.flatMap { $0 } + heldShells.values.flatMap { $0.reversed() }, file = heldFile, log = Self.log
        guard ownsFiles else { return }
        saves.run { [lastSave] in
            lastSave.save {
                do { try file.save(keys) } catch { log.error("held.json not saved: \(error.localizedDescription, privacy: .public)") }
            }
        }
    }

    /// Ticks while an order is on, a stop waits for its Force quit or a Terminal tab is paused; otherwise nothing runs.
    private func schedule() {
        // A paused tab too: its job may be ended from another tab, and nothing else would look and wake the shell.
        let needed = order.isOn || !stopping.isEmpty || !heldShells.isEmpty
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
        let readAt = ReadTime()
        let (rows, renders, reservations) = await Task.detached(priority: .utility) {
            (ProcessProbe.shared.read(includeUnreadable: true), JobsProbe.renders(), JobsProbe.reservations())
        }.value
        // No list is no news: the last reading stands, rather than every job read as ended.
        guard let rows else { return }
        await observe(rows: rows, renders: renders, reservations: reservations, readAt: readAt)
    }
}
