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
        /// false for a render-run render that only waits or whose render is a gate job with its own row (`RenderRuns`): no Pause.
        var pausable = true
    }

    /// What the page, the menu bar and the preview must know of a render-run render that its own file does not say.
    struct RenderFacts: Sendable, Equatable {
        var waiting = false, paused = false
        /// Paused by Steinra, which it knows whenever My jobs was last read.
        var held = false
        /// Seconds it has stood paused so far.
        var pausedFor: TimeInterval = 0
    }

    /// Owner's rule (first message, 2026-11-12): force quit only after a second confirmation — and only once a stop has
    /// had this long to work.
    static let forceAfter: TimeInterval = 10
    /// While an order is on or a stop is pending. One read of the process list takes 2.3 ms (819 pids, measured
    /// 2026-11-14), so this costs ~0.1 % CPU only while it runs.
    static let tick: Duration = .seconds(2)
    /// While only a job outside a Terminal tab is paused: killed from elsewhere, it leaves what it started stopped, and with
    /// My jobs closed nothing looked again (T196). A pause may last days, so this look is rare.
    static let heldTick: Duration = .seconds(15)

    /// Renders, commands and Claude sessions found in the process list (`ActiveWork`), whoever started them —
    /// render-run's renders left out (they have their own rows).
    private(set) var work: [WorkItem] = []
    /// The rows My jobs shows: `work` without the idle Claude Code sessions (`SessionActivity.listed`).
    var listed: [WorkItem] { SessionActivity.listed(work, states: sessions) }
    /// Each Claude Code session's state (T28): working, or idle since when. A session missing here is unknown.
    private(set) var sessions: [Int32: SessionActivity.State] = [:]
    /// render-run's renders, as last read.
    @ObservationIgnored private(set) var renders: [RenderRun] = []
    /// Which of them wait, and which only stand around a gate job.
    private(set) var renderRuns = RenderRuns()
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
    /// When the first of the jobs slowed now was.
    @ObservationIgnored private var slowedSince: Date?
    /// The owner's switch in Settings (on unless he turned it off).
    static let conductorKey = "conductor"
    static var conductorOn: Bool { UserDefaults.standard.object(forKey: conductorKey) as? Bool ?? true }
    /// Jobs Pulse paused (Pause or the order) → the processes it stopped, so Resume and Pulse's quit wake exactly those.
    private(set) var held: [JobKey: [JobKey]] = [:]
    /// Held jobs of a Terminal tab → the tab's shells, stopped with the job (`ProcessControl.tabShells`).
    @ObservationIgnored private var heldShells: [JobKey: [JobKey]] = [:]
    /// What render-run's renders use, by pid: they have no row in `work`. Not observed: the page reads it at each read of its own (`JobsStore.clock`).
    @ObservationIgnored private(set) var renderUse: [Int32: ActiveWork.Use] = [:]
    /// When each held job was paused: only a reading taken after it can say the job runs again.
    @ObservationIgnored private var heldAt: [JobKey: ContinuousClock.Instant] = [:]
    /// Seconds each living job has stood paused by Steinra in earlier pauses (`pausedSeconds`).
    @ObservationIgnored private var pausedFor: [JobKey: TimeInterval] = [:]
    /// Jobs asked to stop → when. Force quit is offered `forceAfter` seconds later if the job still runs.
    private(set) var stopping: [JobKey: Date] = [:]
    /// What the last press did, above My jobs' cards (`PageNews`: it leaves by itself).
    private(set) var news: PageNews?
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
    /// The projects the owner may put first (T209), set only when they changed.
    private(set) var projects: [String] = []
    /// Who works where, for a row that knows only a folder: a job waiting at the gate, a project to put first (T210). Set only when it changed.
    private(set) var agents = AgentNames()
    /// Whose the jobs without a row of their own are, by their processes. Set only when it changed.
    private(set) var owners = JobOwners()
    /// Who used the processor most at the last read, read only while the chip is hot (T208).
    @ObservationIgnored private(set) var heatMakers: [HeatMaker] = []
    /// A Blender or Unreal was started to render since the read before the last one (`ActiveWork.renderBegan`).
    @ObservationIgnored private var renderBegan = false
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// The pace `ticker` runs at; nil while there is none.
    @ObservationIgnored private var ticking: Duration?

    /// Whether a render runs now (`ActiveWork.renderRunning`); nil when the process list is older than `maxAge` or its
    /// CPU is not known yet — the gate then holds GPU jobs to the stricter limit, never reading unknown as room.
    func renderRunning(maxAge: TimeInterval) -> Bool? {
        guard cpuKnown, let lastRead, lastRead.age() <= maxAge else { return nil }
        return renderBegan || ActiveWork.renderRunning(work, renderRunPIDs: renders.map(\.state.pid),
                                                       waiting: renderRuns.waiting, inGateJob: renderRuns.inGateJob, noRender: renderRuns.noRender) { isPaused(pid: $0) }
    }

    /// A program's name by the last list; nil when it was not in it.
    func nameInList(_ pid: Int32) -> String? { rows.first { $0.pid == pid }.map { ($0.path as NSString).lastPathComponent } }
    /// Whether the process list is older than `age` (or was never read).
    func readOlder(than age: TimeInterval) -> Bool { lastRead.map { $0.age() > age } ?? true }
    /// What each of these jobs used of the processor by the last read, and when that was (T269); nil while no two reads near each other tell it.
    func processorUse(of pids: [Int32]) -> (use: [Int32: Double], at: Date)? {
        guard cpuKnown, let lastRead else { return nil }
        let rows = Dictionary(work.compactMap { w in w.cpuPercent.map { (w.pid, $0) } }, uniquingKeysWith: { a, _ in a })
        let use = pids.compactMap { pid in (rows[pid] ?? renderUse[pid]?.cpuPercent).map { (pid, $0) } }
        return (Dictionary(use, uniquingKeysWith: { a, _ in a }), lastRead.date)
    }
    /// The process list read within `age`, for a reader that would read it again (My jobs' refresh, T145); nil when older, or when it lacks one of
    /// these processes: a render begun since had no owner in it and stood on the wrong card for a read (T224).
    func recentRows(within age: TimeInterval, holding pids: Set<Int32> = []) -> [ProcessRow]? {
        readOlder(than: age) || !pids.isSubset(of: rows.map(\.pid)) ? nil : rows
    }
    @ObservationIgnored private var freshness = Freshness()
    @ObservationIgnored private let heldFile = StoredJSON<[JobKey]>(url: StoredJSON<[JobKey]>.supportURL("held.json"), fresh: [])
    /// The owner's pauses a script's close left paused (T174), read and emptied by the next start.
    @ObservationIgnored private let keptFile = StoredJSON<[KeptPause]>(url: StoredJSON<[KeptPause]>.supportURL("kept.json"), fresh: [])
    @ObservationIgnored private let slowedFile = StoredJSON<[JobKey]>(url: StoredJSON<[JobKey]>.supportURL("slowed.json"), fresh: [])
    /// The paused list changes several times in one step (pause B, pause C); its saves land in that order.
    @ObservationIgnored private let saves = InOrder()
    @ObservationIgnored private let lastSave = LastSave()
    @ObservationIgnored private var unsaved = UnsavedLists()
    /// Whether the jobs' files are this process's to write (`LaunchRole`): set once by `recoverAfterCrash`, at launch. Until
    /// then a quit leaves them for the next Steinra: emptied unread, they left a paused job on no list (2026-12-20).
    @ObservationIgnored private(set) var ownsFiles = false
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "jobs")

    // MARK: - Reading

    /// Called by My jobs' refresh with what it already read, and by the order's own tick.
    /// - readAt: when `rows` were read. A reading older than one already applied is dropped (`Freshness`).
    /// - lock: heavy-run's: while its job waits for memory it has no reservation, and nothing else names its process.
    func observe(rows: [ProcessRow], renders: [RenderRun], reservations: [Reservation], lock: HeavyLock?, readAt: ReadTime, step: LookStep = LookStep()) async {
        guard freshness.accept(readAt) else { return }
        let now = readAt.date
        let interval = lastRead.map { readAt.awakeSince($0) } ?? 0
        let previous = lastCPU, last = work, before = self.rows, then = lastRead?.date ?? now
        let wrapped = Set(renders.map(\.state.pid))
        let gateNames = Dictionary((GateKeeper.shared.state?.running ?? []).compactMap { j in j.pid.map { ($0, j.name) } },
                                   uniquingKeysWith: { a, _ in a })
        let heavyNames = Dictionary(reservations.map { ($0.pid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let renderPIDs = renders.map(\.state.pid), hot = Heat.isHot(GateKeeper.shared.reading?.value.hottestSoC)
        let atGate = (GateKeeper.shared.state?.waiting.compactMap(\.client) ?? []) + (GateKeeper.shared.state?.running.compactMap(\.client) ?? [])
        let nameless = Set(renderPIDs + reservations.map(\.pid) + (lock.map { [$0.pid] } ?? []) + atGate)
        let renderNames = Dictionary(renders.map { ($0.id, $0.state.name) }, uniquingKeysWith: { a, _ in a })
        let engines = Dictionary(renders.map { ($0.state.pid, $0.state.engine) }, uniquingKeysWith: { a, _ in a })
        let (found, states, wrappedUse, runs, began, makers, whose) = await Task.detached(priority: .utility) {
            step.now = .simulators
            let simulators = SimulatorProbe.open(rows, previous: previous, interval: interval, now: now)
            step.now = .jobs
            /// What one program was started with, the question asked most: which program it hangs at stands in the log.
            @Sendable func arguments(_ pid: Int32) -> [String]? { step.asks(.arguments, pid) { ProcessProbe.arguments(pid) } }
            var whose: [JobOwners.Found] = []
            let ended = EndedUse.since(before, at: then, now: rows), helpers = JobHelpers.bytes(rows, worksFor: { pid in step.asks(.helper, pid) { ProcessProbe.worksFor(pid) } })
            let found = ActiveWork.find(rows, previous: previous, interval: interval, myUID: getuid(), wrapped: wrapped,
                                        gateNames: gateNames, heavyNames: heavyNames, now: now,
                                        last: last, simulators: simulators, ended: ended, helpers: helpers, pipes: { pid in step.asks(.pipes, pid) { ProcessProbe.pipes(pid) } }, underLaunchd: { key in step.asks(.launchd, key.pid) { LaunchdProbe.shared.says(key) } },
                                        atTerminal: { pid in step.asks(.terminal, pid) { ProcessProbe.atTerminal(pid) } }, readsKeys: { pid in step.asks(.terminal, pid) { ProcessProbe.readsKeys(pid) } }, chatName: { pid in step.asks(.chat, pid) { ChatNames.shared.name(pid) } }, chatIDs: { pid in step.asks(.chat, pid) { ChatNames.shared.ids(pid) } }, startedBy: { key in step.asks(.startedBy, key.pid) { ProcessProbe.startedBy(key) } },
                                        projectsRoot: JobsProbe.projectsRoot, asked: nameless, owner: { whose.append($0) },
                                        cwd: { pid in step.asks(.folder, pid) { ProcessProbe.cwd(pid) } }, arguments: arguments)
            step.now = .sessions
            let busy = SessionActivity.busySessions(found)
            return (found, SessionActivity.states(found, busy: busy, unread: SessionActivity.unreadSessions(found), now: now, said: ChatNames.shared.state) { TranscriptWatch.shared.writes(folder: $0, now: now) },
                    ActiveWork.use(under: wrapped, rows: rows, previous: previous, interval: interval, now: now, ended: ended, helpers: helpers),
                    RenderRuns.read(renderPIDs, rows: rows, work: found, heavyNames: heavyNames, names: renderNames, engines: engines, arguments: arguments),
                    ActiveWork.renderBegan(rows, previous: previous, myUID: getuid(), arguments: ProcessProbe.arguments),
                    hot ? HeatMakers.top(rows, previous: previous, interval: interval, now: now, folder: ProcessProbe.cwd) : [], whose)
        }.value
        // A newer reading may have been applied while this one waited.
        guard freshness.newest?.isNewer(than: readAt) == false else { return }
        renderBegan = began
        let gate = GateKeeper.shared.state
        let asked = (gate?.running.compactMap(\.folder) ?? []) + (gate?.waiting.compactMap(\.folder) ?? [])
        let here = found.filter { $0.kind == .claudeSession }.compactMap { s in s.folder.map { AgentNames.Session(folder: $0, name: s.detail, pid: s.pid) } }
        let choices = FirstProject.choices(here.map(\.folder) + asked, personal: [JobsProbe.projectsRoot])
        let who = AgentNames(sessions: here, folders: asked, root: JobsProbe.projectsRoot)
        let known = OwnerMemory.shared.take(whose)
        if projects != choices { projects = choices }
        if agents != who { agents = who }
        if owners != known { owners = known }
        heatMakers = makers
        followChats(found, whose, folders: Dictionary(here.compactMap { s in s.pid.map { ($0, s.folder) } }, uniquingKeysWith: { a, _ in a }), running: gate?.running ?? [], rows: rows)
        if work != found { work = found }
        if sessions != states { sessions = states }
        lastCPU = Dictionary(rows.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
        cpuKnown = !previous.isEmpty && interval > 0 && interval <= ActiveWork.maxInterval
        lastRead = readAt
        self.rows = rows
        self.renders = renders
        renderUse = wrappedUse
        if renderRuns != runs { renderRuns = runs }
        let stoppedNow = Set(rows.filter(\.isStopped).map(JobKey.init))
        if stopped != stoppedNow { stopped = stoppedNow }
        let targets = Self.renderTargets(renders, rows: rows, runs: runs, gateJobs: Set(gateNames.keys))
        if renderTargets != targets { renderTargets = targets }
        followSlowed()
        letTalksGo()
        followGate()
        apply(stepOrder(now: now))
        hearEnds(now: now)
        forgetGone(readAt: readAt)
        writeAgain(now: now)
        if let news, news.isOver(isStopping: { stopping[$0] != nil }, isWaiting: { isQueued($0) }) { self.news = nil }
        schedule()
    }

    private var living: Set<JobKey> { Set(rows.map(JobKey.init)) }

    /// The jobs whose end he hears (T292): the page's renders and commands, but no editor he opened and no agent he talks to, which end by his own hand.
    private func hearEnds(now: Date) {
        guard arrivalFilter == nil else { return }
        let atGate = Dictionary((GateKeeper.shared.state?.running ?? []).compactMap { j in j.pid.map { ($0, j.id) } }, uniquingKeysWith: { a, _ in a })
        let jobs = work.filter { $0.kind.joinsOrder && !$0.isOwnersEditor && !$0.isOpenEditor && !$0.isTalk }.map {
            JobEnds.Job(key: $0.key, pids: Set($0.treePIDs + [$0.pid]), isLeftBehind: $0.isLeftBehind, request: atGate[$0.pid])
        } + renders.compactMap { r in
            renderTargets[r.state.pid].map { JobEnds.Job(key: $0.key, pids: [$0.key.pid], waits: renderRuns.waiting.contains($0.key.pid), request: atGate[$0.key.pid]) }
        }
        JobBell.shared.look(jobs, living: living, now: now, isStopped: { stopping[$0] != nil }) { [weak self] in self?.refreshSoon() }
    }

    /// At launch and at his choice in Settings: jobs are looked for with My jobs closed too, while he wants to hear their ends.
    func listen() { schedule() }

    /// Every row's job in page order: the work list, then render-run's renders. A render may keep the GPU busy.
    private var orderable: [(key: JobKey, name: String, gpu: Bool)] {
        work.filter(\.joinsOrder).map { ($0.key, $0.name + ($0.tag.isEmpty ? "" : " · " + $0.tag), $0.kind == .render && !$0.isBetweenRenders) }
            + renders.compactMap { r in target(render: r).flatMap { $0.joinsOrder ? ($0.key, factLine([$0.name, owners[r.state.pid]]), $0.gpu) : nil } }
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
        Target(key: w.key, name: w.called, isApp: w.kind == .claudeApp, joinsOrder: w.joinsOrder, gpu: w.kind == .render && !w.isBetweenRenders,
               wokenBy: w.wokenBy)
    }

    /// nil until the render's process has been seen in the process list (its start time makes the key).
    /// A render the gate started (`steinra run -- render-run.sh …`) is queued by the gate, never by the run order too.
    func target(render r: RenderRun) -> Target? { renderTargets[r.state.pid] }

    private static func renderTargets(_ renders: [RenderRun], rows: [ProcessRow], runs: RenderRuns, gateJobs: Set<Int32>) -> [Int32: Target] {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(renders.compactMap { r in
            byPID[r.state.pid].map {
                let wokenBy = ActiveWork.wokenBy($0.pid, in: byPID), own = runs.isOwn($0.pid)
                return (r.state.pid, Target(key: JobKey($0), name: r.state.name,
                                            joinsOrder: own && wokenBy == nil && !ActiveWork.startedByGate($0.pid, rows: rows, gateJobs: gateJobs), gpu: !runs.noRender.contains(r.state.pid), wokenBy: wokenBy, pausable: own))
            }
        }, uniquingKeysWith: { a, _ in a })
    }

    func isPaused(_ key: JobKey) -> Bool { held[key] != nil || stopped.contains(key) }

    /// For the gate's state, which knows its jobs by pid.
    func isPaused(pid: Int32) -> Bool { held.keys.contains { $0.pid == pid } || stopped.contains { $0.pid == pid } }

    /// Stopped by somebody else (Ctrl-Z in its tab, `kill -STOP`): on no list of Steinra's, so only a press can wake it.
    func isStoppedElsewhere(_ key: JobKey) -> Bool { held[key] == nil && stopped.contains(key) }

    /// It waits its turn in the order, paused by it.
    func isQueued(_ key: JobKey?) -> Bool { key.flatMap(placed).map { !order.isRunning($0) } ?? false }

    /// The entry of the order a job goes by: itself, or the render-run script whose step it is.
    private func placed(_ key: JobKey) -> JobKey? {
        if order.position(of: key) != nil { return key }
        guard order.isOn, let script = work.first(where: { $0.key == key && $0.viaGate })?.wrapper else { return nil }
        return order.entries.first { $0.key.pid == script && $0.request == nil }?.key
    }

    /// The job it stands behind in his order and waits for, by name (T290).
    func waitsFor(_ key: JobKey) -> String? { placed(key).flatMap { order.waitsFor[$0] } }

    /// How long a job has stood paused by Steinra, this pause included.
    func pausedSeconds(_ key: JobKey) -> TimeInterval { (pausedFor[key] ?? 0) + (standsSince(key).map(Self.seconds) ?? 0) }
    /// Since when it stands paused by Steinra, with the script it is a step of too.
    private func standsSince(_ key: JobKey) -> ContinuousClock.Instant? {
        heldAt[key] ?? placed(key).flatMap { held[$0]?.contains(key) == true ? heldAt[$0] : nil }
    }
    /// An agent gives up on a job that says nothing for half an hour (bg-guard's limit); its row says so ten minutes before (T290).
    static let standsLong: TimeInterval = 1_200
    func hasStoodLong(_ key: JobKey) -> Bool { isQueued(key) && standsSince(key).map { Self.seconds(since: $0) >= Self.standsLong } ?? false }
    private static func seconds(since start: ContinuousClock.Instant) -> TimeInterval { start.duration(to: .now) / .seconds(1) }

    /// By render-run's pid. A render that is a gate job is paused through that job's row.
    var renderFacts: [Int32: RenderFacts] {
        Dictionary(renders.compactMap { r in
            guard let key = renderTargets[r.state.pid]?.key else { return nil }
            let inside = work.filter { $0.wrapper == r.state.pid && $0.viaGate }.map(\.key)
            let keys = renderRuns.judged(r.state.pid, own: key, inside: inside)
            return (r.state.pid, RenderFacts(waiting: renderRuns.waiting.contains(r.state.pid), paused: keys.allSatisfy(isPaused), held: keys.allSatisfy { held[$0] != nil },
                                             pausedFor: keys.map(pausedSeconds).max() ?? 0))
        }, uniquingKeysWith: { a, _ in a })
    }

    func isSlowed(_ key: JobKey) -> Bool { slowed[key] != nil }

    func canForceQuit(_ key: JobKey, now: Date = Date()) -> Bool {
        // Well before the stop: the clock was set back, and the wait is not served a second time.
        stopping[key].map { !$0.isWithin(Self.forceAfter, of: now) } ?? false
    }

    // MARK: - The owner's buttons

    /// - stops: the job the sentence says was asked to stop.
    func say(_ text: String, stops: JobKey? = nil) { news = PageNews(text, stops: stops) }

    /// The owner's Pause takes the job out of the order, as his Resume does: left in, the order's next step (5 s) let #1
    /// or a job with room run again, so "Pause all" woke it at once (the laptop's d2728e51, ported T123).
    /// false when nothing was reached.
    @discardableResult func pause(_ t: Target) -> Bool {
        guard t.wokenBy == nil, t.pausable else { return false }
        spare(t.key)
        order.remove(t.key)
        guard held[t.key] != nil || hold(t.key, pressed: true) else { return false }
        // The row says that it is paused, and what of its memory stays taken, for as long as that is so (T299).
        news = nil
        return true
    }

    func resume(_ t: Target) {
        spare(t.key)
        order.remove(t.key)
        // Someone else's pause (Ctrl-Z in a tab stops the whole group) is not in `held`: every process of the job is woken. Its first
        // one alone ran on beside a frozen ffmpeg, under "Resumed" (T205).
        let elsewhere = held[t.key] == nil
        release(t.key)
        if elsewhere { wakeStopped(t.key) } else { ProcessControl.send(.resume, to: [t.key]) }
        say(tf(.jobResumedNote, ["job": t.name]))
        refreshSoon()
    }

    func stop(_ t: Target) {
        spare(t.key)
        order.remove(t.key)
        heldAt[t.key] = nil
        // With the paused ones what the job runs besides: a pause is not proof that it had reached everything.
        let kept = held.removeValue(forKey: t.key) ?? []
        let members = kept + stopReach(of: t.key).filter { !kept.contains($0) }, waiting = stoppedClients(of: t.key) + stoppedReaders(of: t.key)
        defer { ProcessControl.send(.resume, to: waiting); wakeShell(of: t.key) }
        saveHeld()
        let asked: Bool
        if t.isApp {
            ProcessControl.send(.resume, to: members)  // a paused app cannot answer the quit request
            asked = ProcessControl.quitApp(t.key, force: false)
        } else {
            GateKeeper.shared.markStopped(members, at: Date())
            asked = !ProcessControl.send(.stop, to: members).isEmpty
            if !asked { GateKeeper.shared.markStopped(members, at: nil) }
            GateKeeper.shared.ended(byHim: members)
        }
        // It ended by itself while the question was open: nothing was asked, and its row goes with the next look.
        guard asked else { news = nil; refreshSoon(); return }
        JobBell.shared.hush()
        stopping[t.key] = Date()
        Self.log.notice("stop requested")
        say(tf(.jobStopAsked, ["job": t.name, "time": Format.duration(Self.forceAfter)]), stops: t.key)
        refreshSoon()
    }

    func forceQuit(_ t: Target) {
        let members = t.isApp ? [] : stopReach(of: t.key), waiting = stoppedClients(of: t.key) + stoppedReaders(of: t.key)
        defer { ProcessControl.send(.resume, to: waiting); wakeShell(of: t.key) }
        GateKeeper.shared.markStopped(members, at: Date())
        let reached = t.isApp ? ProcessControl.quitApp(t.key, force: true) : !ProcessControl.send(.forceQuit, to: members).isEmpty
        if !reached { GateKeeper.shared.markStopped(members, at: nil) }
        GateKeeper.shared.ended(byHim: members)
        guard reached else { news = nil; refreshSoon(); return }
        JobBell.shared.hush()
        Self.log.notice("force quit")
        say(tf(.jobForceQuitDone, ["job": t.name]))
        refreshSoon()
    }

    func addToOrder(_ t: Target) {
        guard t.joinsOrder else { return }
        order.add(t.key, name: t.name, gpu: t.gpu, present: orderable.map(\.key))
        guard order.position(of: t.key) != nil else { return }  // not taken: its start is unread
        // Stopped by somebody else, it is on no list the order wakes: its row said "running" over a frozen job (T205). Before the step: one
        // that has to wait is paused again by the order, but the script and the gate's client around it are not (T206).
        if isStoppedElsewhere(t.key) { wakeStopped(t.key) }
        apply(stepOrder(now: Date()), pressed: true)
        // "Waits as #N" only when it waits: a job the Mac had room for runs at once and its row says "running" (T123); #1
        // waits while gamer mode is on. Its own place: another job may have joined in the same step.
        news = order.isRunning(t.key) ? (order.entries.count == 1 ? PageNews(tf(.orderFirstNote, ["job": t.name])) : nil)
            : order.position(of: t.key).map { PageNews(tf(.orderWaitsAs, ["job": t.name, "place": numberText($0 + 1)]), turn: .init(t.key, waits: true)) }
        schedule()
    }

    /// Out of the order: it runs again at once, and so does one that had waited for it alone.
    func removeFromOrder(_ key: JobKey) {
        spare(key)
        order.remove(key)
        release(key)
        apply(stepOrder(now: Date()), pressed: true)
        schedule()
    }

    func move(_ key: JobKey, by offset: Int) {
        order.move(key, by: offset)
        orderPressed = Date()
        apply(stepOrder(now: Date()), pressed: true)
    }

    // MARK: - A place in the order for every job (T290)

    /// When he last gave a job a place: at the gate the ones that go first by his word hold the others from then on, ten minutes of their own waiting at most (`Gate.First.since`).
    @ObservationIgnored private var orderPressed = Date.distantPast

    /// What a row of My jobs is in the order; nil for one that gets no place: a chat, the Claude app, an editor he opened, a job its terminal wakes at once.
    /// A gate job inside another one is that one's: it has the place, and with it what it asks for next.
    func entry(_ row: JobCards.Row) -> RunOrder.Entry? {
        func entry(of w: WorkItem) -> RunOrder.Entry { RunOrder.Entry(key: w.key, name: w.called, gpu: w.kind == .render && !w.isBetweenRenders) }
        switch row.job {
        case .work(let w):
            // Only the gate's: a command inside another job may have joined the order by itself, and has its own place.
            return w.canBePlaced ? entry(of: (w.viaGate ? around(w.pid) : nil) ?? w) : nil
        case .render(let r, let step):
            guard let t = target(render: r), t.wokenBy == nil, t.pausable || step != nil else { return nil }
            return RunOrder.Entry(key: t.key, name: t.name, gpu: t.gpu)
        case .waiting(let w, _):
            // A step of a render-run script: the script has the place, and with it the steps it asks for next.
            if let script = row.script.flatMap({ target(render: $0) }) { return RunOrder.Entry(key: script.key, name: script.name, gpu: script.gpu) }
            // Asked from inside another job: put behind that one, each waited for the other's end (T319).
            if let outer = w.client.flatMap(around) { return entry(of: outer) }
            guard let client = w.client.flatMap({ pid in rows.first { $0.pid == pid } }).map(JobKey.init) ?? DemoJobs.key(w.id) else { return nil }
            return RunOrder.Entry(key: client, name: w.name, gpu: false, request: w.id)
        case .starting, .reserved, .heavy: return nil
        }
    }

    /// His press on a job's Order button.
    /// - index: 0 is the first. - before: what the button named before it that the order does not hold yet.
    func place(_ job: RunOrder.Entry, at index: Int, before: [RunOrder.Entry]) {
        // First by his word: neither slowed for the project he put first nor eased off by the conductor any more.
        if index == 0 { spare(job.key) }
        order.place(job, at: index, before: before, present: orderable.map(\.key))
        guard let place = order.position(of: job.key) else { return }  // not taken: its start is unread
        orderPressed = Date()
        Self.log.notice("order: he gave a job place \(place + 1, privacy: .public) of \(self.order.entries.count, privacy: .public)")
        // As in `addToOrder`: one somebody else stopped is on no list the order wakes.
        if job.request == nil, isStoppedElsewhere(job.key) { wakeStopped(job.key) }
        apply(stepOrder(now: Date()), pressed: true)
        // One that waits at the gate says there what for.
        let ahead = job.request == nil ? order.entries.prefix(place).last?.name : nil
        news = order.waitsFor[job.key] != nil ? PageNews(tf(.orderWaitsAs, ["job": job.name, "place": numberText(place + 1)]), turn: .init(job.key, waits: true))
            : ahead.map { PageNews(tf(.orderRunsOn, ["job": job.name, "first": $0]), turn: .init(job.key, waits: false)) }
        schedule()
    }

    /// The gate's waiting jobs that have a place, in its order; whom each waits for; and when he last changed it. A job of the gate's that stands still is named too, for the steps asked
    /// inside it.
    func gatePlaces(_ state: GateState?) -> (placed: [String], behind: [String: String], pressed: Date) {
        guard order.isOn, let state else { return ([], [:], .distantPast) }
        var placed: [String] = [], behind: [String: String] = [:]
        for e in order.entries {
            let ids = e.request.map { [$0] } ?? asked(by: e.key.pid, state).map(\.id) + state.running.filter { $0.pid == e.key.pid }.map(\.id)
            placed += ids
            if let ahead = order.waitsFor[e.key] { for id in ids { behind[id] = ahead } }
        }
        return (placed, behind, orderPressed)
    }

    /// What Steinra makes stand still or run slowed now, for `steinra status` (T314); the longest held first.
    func holds(_ state: GateState?) -> [GateState.Hold] {
        let names = Dictionary(work.map { ($0.key, $0.called) } + renderTargets.values.map { ($0.key, $0.name) }, uniquingKeysWith: { a, _ in a })
        let atGate = Dictionary((state?.running ?? []).compactMap { j in j.pid.map { ($0, j.name) } }, uniquingKeysWith: { a, _ in a })
        return Set(held.keys).union(slowed.keys).compactMap { key in
            let behind = order.waitsFor[key], stands = held[key] != nil
            return GateState.Hold.why(isPaused: stands, level: conductor.levels[key], forHeat: conductor.isForHeat(key), behind: behind, inOrder: order.position(of: key) != nil,
                                      yields: firstYield.behind.contains(key)).map {
                GateState.Hold(name: atGate[key.pid] ?? names[key] ?? "a job", pid: key.pid, isPaused: stands, why: $0, since: heldAt[key].map { Date(timeIntervalSinceNow: -Self.seconds(since: $0)) }, behind: behind)  // not words: for the agents
            }
        }.sorted { ($0.since ?? .distantFuture, $0.pid) < ($1.since ?? .distantFuture, $1.pid) }
    }

    /// What holds memory and never asked at the gate (T334): an emulator, a render or a build started beside the line.
    func outside(_ state: GateState?) -> [GateState.Outside] {
        // With its `steinra run`: in the look that lets it start its own process is not known yet, and the script around it was named as one that never asked (T341).
        let atGate = Set((state?.running ?? []).flatMap { [$0.pid, $0.client].compactMap { $0 } }), table = ProcessTree.children(rows)
        func below(_ pid: Int32) -> Set<Int32> {
            var found: Set<Int32> = [pid], next = [pid]
            while let at = next.popLast() { for child in table[at] ?? [] where found.insert(child.pid).inserted { next.append(child.pid) } }
            return found
        }
        return GateState.Outside.list(work: work, renders: renders.map { ($0.state.pid, $0.state.name, owners[$0.state.pid], renderUse[$0.state.pid]?.bytes ?? 0) }, atGate: atGate, below: below)
    }

    /// The places, from 1, of the gate's waiting jobs that have one, for the page's "#2 waiting".
    func linePlaces(_ waiting: [GateState.Waiting]) -> [String: Int] {
        guard order.isOn else { return [:] }
        return Dictionary(waiting.compactMap { w in
            let script = w.client.flatMap(asker)
            return order.entries.firstIndex { $0.request == w.id || $0.request == nil && $0.key.pid == script }.map { (w.id, $0 + 1) }
        }, uniquingKeysWith: { a, _ in a })
    }

    /// The outermost job of the page that this process runs in, or that it is.
    private func around(_ pid: Int32) -> WorkItem? { ProcessTree.around(pid, in: work, rows: rows) }
    /// Whose step it is that waits at the gate: the render-run script's, or the job's it was asked in.
    private func asker(_ client: Int32) -> Int32? { renderRuns.clients[client] ?? around(client)?.pid }

    /// What a render-run script, or a job, has asked for at the gate and waits for.
    private func asked(by job: Int32, _ state: GateState?) -> [GateState.Waiting] {
        (state?.waiting ?? []).filter { $0.client.flatMap(asker) == job }
    }

    /// The entries that cannot use the Mac now (`RunOrder.step`): at the gate, short of memory or before their time; and a script with nothing at work but such a step.
    private var stuck: Set<JobKey> {
        let gate = GateKeeper.shared, cannot = gate.stuck
        guard order.isOn, !cannot.isEmpty else { return [] }
        return Set(order.entries.filter { e in
            if let request = e.request { return cannot.contains(request) }
            let steps = asked(by: e.key.pid, gate.state)
            guard !steps.isEmpty, steps.allSatisfy({ cannot.contains($0.id) }) else { return false }
            if renders.contains(where: { $0.state.pid == e.key.pid }) { return !renderRuns.isOwn(e.key.pid) && !work.contains { $0.viaGate && $0.wrapper == e.key.pid } }
            return !work.contains { $0.viaGate && $0.key != e.key && around($0.pid)?.key == e.key }
        }.map(\.key))
    }

    /// A job of the order that waited at the gate and was let run: the order holds its own process from now on.
    private func followGate() {
        let waited = order.entries.filter { $0.request != nil }
        guard !waited.isEmpty, let running = GateKeeper.shared.state?.running else { return }
        var next = order
        for e in waited {
            guard let pid = running.first(where: { $0.id == e.request })?.pid, let job = rows.first(where: { $0.pid == pid }).map(JobKey.init) else { continue }
            next.follow(e.key, as: job)
            if next.position(of: job) == 0 { spare(job) }
        }
        if next != order { order = next }
    }

    /// The gate's steps inside a render-run script, which stand still with it: they are jobs of their own everywhere else. One he paused himself keeps his pause.
    private func steps(of key: JobKey) -> [JobKey] { work.filter { $0.viaGate && $0.wrapper == key.pid && held[$0.key] == nil }.map(\.key) }

    func leaveRunning(_ key: JobKey) { order.leaveRunning(key) }

    /// T48's "Pause all jobs": every render and command My jobs lists — the gate's jobs and render-run's renders
    /// included — that is not paused already. Claude Code sessions and the Claude app are never touched: a paused session
    /// is an agent frozen mid-answer. Reads the process list first, since My jobs may not have read it for a while.
    /// Returns how many it paused, nil when macOS gave no list of processes; "Resume all" (or `resumeAll`) wakes them.
    func pauseAll() async -> Int? {
        await readKnowingUse()
        guard !readOlder(than: 10) else { return nil }
        let targets = listed.filter { $0.kind == .render || $0.kind == .command }.map(target)
            + renders.compactMap { target(render: $0) }.filter(\.pausable)
        var paused = 0
        for t in targets where t.wokenBy == nil {
            if held[t.key] != nil {
                // Waiting in the order or eased off by the conductor: the owner's pause now, or the first job's pause
                // below made it #1 and it started (T148).
                spare(t.key)
                order.remove(t.key)
            } else if !isPaused(t.key), pause(t) {
                paused += 1
            }
        }
        // One note for the lot, not the last job's own "Paused …".
        if paused > 1 { say(tf(.intentPaused, ["count": numberText(paused)])) }
        return paused
    }

    /// Ends the order and wakes everything Pulse paused.
    func resumeAll() {
        order.reset()
        for key in Array(held.keys) { release(key) }
        undoConductor()
        say(tf(.orderCleared, ["app": ThisApp.name]))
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
        let jobs = Conductor.jobs(managed(), work: work, uses: renderUse, weighs: !byTest, place: { order.position(of: $0) }, isFirst: { firstYield.own.contains($0) },
                                  isSlowed: { firstYield.behind.contains($0) })
        let change = conductor.step(jobs: jobs, pressure: reading.pressure, heat: reading.hottestSoC,
                                       hold: reading.gamerMode, now: now)
        // A job the conductor let go of — ended, paused by someone else, spared — does not stay slowed, unless the first project has it so.
        for key in slowed.keys where conductor.levels[key] == nil && !firstYield.behind.contains(key) { unslow(key) }
        // One it had paused whose row went away while it still runs is woken, not left frozen.
        for key in conductor.letGo where living.contains(key) { wake(key) }
        guard let change else { return }
        switch change {
        case .slow(let key):
            let reached = ProcessControl.background(true, members(of: key))
            guard !reached.isEmpty else { conductor.unreached(key); return }
            let known = Set(reached)
            noteSlowing()
            slowed[key] = reached + (slowed[key] ?? []).filter { !known.contains($0) }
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
            if !firstYield.behind.contains(key) { unslow(key) }
            Self.log.notice("conductor: a job back to full speed after calm")
        }
        refreshSoon()
    }

    /// Why the conductor stepped, for the log: memory, the chip's heat (T94), or both.
    private static func cause(_ reading: GateReading) -> String {
        let red = reading.pressure == .critical, hot = Heat.isHot(reading.hottestSoC)
        return red && hot ? "memory pressure red and chip hot" : hot ? "chip hot" : "memory pressure red"  // not words: log only
    }

    /// The jobs Steinra may ease off by itself: renders and commands a terminal or an agent started, and the gate's. Paused by someone else
    /// (the owner, the order's wait, Ctrl-Z), a job is not its to touch.
    private func managed() -> [JobKey] {
        let gateJobs = Set(GateKeeper.shared.children), ownerOnly = self.ownerOnly
        var seen = Set<JobKey>()
        return (orderable.map(\.key).filter { !ownerOnly.contains($0) || conductor.levels[$0] != nil } + gateJobs.filter(living.contains)).filter { key in
            seen.insert(key).inserted && (conductor.levels[key] == .paused || !isPaused(key)) && (arrivalFilter?(key) ?? true)
        }
    }

    // MARK: - The project the owner put first (T209)

    /// Whose jobs run slowed for it and which are its own.
    @ObservationIgnored private var firstYield = FirstYield()

    /// One look, after the gate's (`FirstYield`).
    /// - gateWork: it has a job at the gate that runs, or waits for anything but memory. - gateFolders: the folder each running gate job was asked from.
    func yield(to project: FirstProject?, gateWork: Bool, gateFolders: [Int32: String], now: Date) async {
        guard readingOverride == nil else { return }
        guard let project, project.isOn(at: now) else { giveBack(firstYield.end()); return }
        // A look comes every 5 s, and a list read more than `ActiveWork.maxInterval` after the one before knows no CPU: at 15 it never did (T218).
        if readOlder(than: gateWork || !firstYield.behind.isEmpty ? 4 : 9) { await readAndObserve() }
        let cpu = Dictionary(work.map { ($0.key, $0.cpuPercent) }, uniquingKeysWith: { a, _ in a })
        let step = firstYield.look(for: project, jobs: managed(), known: orderable.map(\.key), alive: living, gateWork: gateWork, now: now,
                                   isOwn: { project.holds(folder(of: $0, asked: gateFolders, for: project)) }, cpu: { cpu[$0] ?? renderUse[$0.pid]?.cpuPercent },
                                   isPaused: { isPaused($0) }, isHeld: { conductor.levels[$0] == .paused })
        giveBack(step.giveBack)
        var count = 0
        for key in step.slow where slowed[key] == nil {
            let reached = ProcessControl.background(true, members(of: key))
            guard !reached.isEmpty else { firstYield.refuse(key); continue }
            noteSlowing()
            slowed[key] = reached
            count += 1
        }
        guard count > 0 else { return }
        saveSlowed()
        refreshSoon()
        Self.log.notice("first project: \(count, privacy: .public) other jobs slowed")
    }

    /// One the conductor has eased off for heat or memory stays so until its own calm.
    private func giveBack(_ keys: Set<JobKey>) {
        for key in keys where conductor.levels[key] == nil { unslow(key) }
        if !keys.isEmpty { Self.log.notice("first project: \(keys.count, privacy: .public) other jobs back to full speed") }
    }

    /// Where a job works (`FirstProject.place`); its chat's folder also once that chat has closed (T237).
    private func folder(of key: JobKey, asked: [Int32: String], for project: FirstProject) -> String? {
        project.place(asked: asked[key.pid], session: ChatNames.shared.folder(of: key), own: { ProcessProbe.cwd(key.pid) }, personal: [JobsProbe.projectsRoot])
    }

    /// The folder of the chat behind each row and each `steinra run`, kept for as long as they live (`ChatFolders`): a chat only guessed by the job's folder is none, or
    /// it stood before the one the job names itself, for good (T239).
    private func followChats(_ work: [WorkItem], _ asked: [JobOwners.Found], folders: [Int32: String], running: [GateState.Job], rows: [ProcessRow]) {
        var found: [JobKey: String] = [:]
        for w in work where w.isOwnerSure { found[w.key] = w.owner?.chat.flatMap { folders[$0] } }
        for a in asked where a.isAbove { found[a.key] = a.owner?.chat.flatMap { folders[$0] } }
        let byPID = Dictionary(rows.map { ($0.pid, JobKey($0)) }, uniquingKeysWith: { a, _ in a })
        let askers = Dictionary(running.compactMap { j in j.pid.flatMap { byPID[$0] }.flatMap { key in j.client.map { (key, $0) } } }, uniquingKeysWith: { a, _ in a })
        ChatNames.shared.follow(found, askers: askers, alive: Set(byPID.values))
    }

    /// The owner acted on the job himself: the conductor lets go of it, and a slowing it did is undone (a pause the
    /// owner's own button answers).
    private func spare(_ key: JobKey) {
        let eased = conductor.spare(key) != nil, behind = firstYield.leave(key, stands: GateKeeper.shared.first != nil)
        if eased || behind { unslow(key) }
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
        firstYield.startOver()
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
    /// - table, alive: of the list just read, built once for all of them (T205: rebuilt for each slowed process, every read).
    /// The gate clients under them too: one born under a slowed script is in background mode like it, and so was the job it started when its
    /// turn came, hours after the script was given back and on no list (T209). What a client runs is a job of its own.
    private func started(by known: [JobKey], _ table: [Int32: [ProcessRow]], alive: Set<JobKey>) -> [JobKey] {
        let clients = Set(rows.filter { ActiveWork.isRelay($0.path) }.map(JobKey.init))
        var seen = Set<JobKey>()
        let members = known.filter { !clients.contains($0) }.flatMap { members(of: $0, table: table, alive: alive) }
        let born = members.flatMap { table[$0.pid] ?? [] }.map(JobKey.init).filter(clients.contains)
        return (members + born).filter { seen.insert($0).inserted }
    }

    /// A process started by a slowed one is born in background mode and stays there when its parent is given back (T148,
    /// measured 2026-12-19): each read adds it to what calm, the owner, quit and a crash give back.
    private func followSlowed() {
        guard !slowed.isEmpty || !unslowed.isEmpty else { return }
        let table = ProcessTree.children(rows), alive = living
        let lent = lendDaemons(table, alive: alive)
        let apart = apart(from: Array(slowed.values.joined()) + unslowed.values.joined(), since: slowedSince)
        // One that hangs under launchd by itself goes back with any of them: whose it was nobody can say.
        var free = slowed.isEmpty ? apart : []
        for (key, known) in unslowed where slowed[key] == nil { free += started(by: known, table, alive: alive) }
        ProcessControl.background(false, free)
        unslowed = [:]
        guard let first = slowed.keys.min(by: { $0.pid < $1.pid }) else { slowedSince = nil; return }
        var found = lent
        let listed = Set(slowed.values.joined())
        for (key, known) in slowed {
            let seen = Set(known), born = started(by: known, table, alive: alive).filter { !seen.contains($0) } + (key == first ? apart.filter { !listed.contains($0) } : [])
            // Ended ones leave it: a build's thousands were walked again at every read.
            let still = known.filter { $0 == key || alive.contains($0) }
            guard !born.isEmpty || still.count < known.count else { continue }
            slowed[key] = still + born
            found = found || !born.isEmpty
        }
        if found { saveSlowed() }
    }

    /// A build tool's daemon goes slowed with the job it builds for, and back when that build is over (`BuildDaemons.turns`). true when one did.
    private func lendDaemons(_ table: [Int32: [ProcessRow]], alive: Set<JobKey>) -> Bool {
        let turns = BuildDaemons.turns(rows, slowed: slowed, myUID: getuid()) { members(of: $0, table: table, alive: alive) }
        let moved = turns.back.union(turns.slow.values.joined())
        guard !moved.isEmpty else { return false }
        ProcessControl.background(false, Array(turns.back))
        for (key, known) in slowed where !moved.isDisjoint(with: known) { slowed[key] = known.filter { !moved.contains($0) } }
        for (key, new) in turns.slow { slowed[key, default: []] += ProcessControl.background(true, new) }
        return true
    }

    /// `ProcessTree.leftBehind` for these processes' groups, in the list just read.
    private func apart(from known: [JobKey], since: Date?) -> [JobKey] {
        ProcessTree.leftBehind(rows, groups: ProcessTree.groups(of: Set(known), rows: rows), since: since, myUID: getuid(), launchdSays: LaunchdProbe.shared.says)
    }

    /// Since when any job is slowed. Not while jobs given back still wait for their last look (`unslowed`): what they had started before this moment
    /// counted as started before Steinra slowed anything, and stayed in background mode for good (T224).
    private func noteSlowing() { if slowed.isEmpty, unslowed.isEmpty { slowedSince = Date() } }

    private func saveSlowed() {
        write(slowed.values.flatMap { $0 }, to: slowedFile)
    }

    /// In the order asked for (`InOrder`); one that could not be written is tried again at the next looks.
    private func write(_ keys: [JobKey], to file: StoredJSON<[JobKey]>) {
        guard ownsFiles else { return }
        let log = Self.log, name = file.url.lastPathComponent
        saves.run { [lastSave] in
            var isSaved = true
            lastSave.save {
                do { try file.save(keys) } catch {
                    isSaved = false
                    log.error("\(name, privacy: .public) not saved: \(error.localizedDescription, privacy: .public)")
                }
            }
            let done = isSaved
            await MainActor.run { WorkControl.shared.unsaved.note(name, isSaved: done) }
        }
    }

    private func writeAgain(now: Date) {
        let due = unsaved.due(now)
        if due.contains(heldFile.url.lastPathComponent) { saveHeld() }
        if due.contains(slowedFile.url.lastPathComponent) { saveSlowed() }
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
            // What they started while nobody looked was born slowed too, and is on no list (T221).
            if let now = ProcessProbe.shared.read(includeUnreadable: true) { rows = now }
            let more = started(by: slowKeys, ProcessTree.children(rows), alive: living) + apart(from: slowKeys, since: nil)
            let back = ProcessControl.background(false, slowKeys + more.filter { !slowKeys.contains($0) })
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
        // What a Claude Code session started: its command that joined by itself is not held (`RunOrder.letRun`, T313).
        let sessionJobs = Set(self.work.filter { $0.session != nil }.map(\.key))
        var next = order
        let step = readingOverride.map { next.step(living: living, work: work, now: now, reading: $0, paused: paused, stuck: stuck, agents: sessionJobs) }
            ?? next.step(living: living, work: work, now: now, reading: gate.freshReading(now: now), others: gate.loading(now: now),
                         paused: paused, gamerMode: gate.gamerMode, stuck: stuck, agents: sessionJobs)
        if orderWait != next.waitReason { orderWait = next.waitReason }
        let quiet = next.withoutReason
        if quiet != order { order = quiet }
        return step
    }

    /// An agent he talks to that had joined the order before anybody could tell (`RunOrder.letGo`), or that the conductor had eased off by then: awake and at full
    /// speed again at once, and nobody's to hold.
    private func letTalksGo() {
        let agents = Set(work.filter(\.isTalk).map(\.key))
        guard !agents.isEmpty else { return }
        var next = order
        let gone = next.letGo(agents)
        if !gone.isEmpty { order = next }
        // One he put in the order himself stays managed.
        for key in Set(gone).union(agents.intersection(ownerOnly).filter { conductor.levels[$0] != nil }) {
            // Not `spare`, which keeps his own word on a job: this one may be a job again.
            if conductor.giveBack(key) != nil { unslow(key) }
            release(key)
        }
    }

    /// Wakes the jobs the order lets run, pauses the ones that wait.
    /// - pressed: after a press of the owner's, whose jobs are paused as they are now (`hold`).
    private func apply(_ step: RunOrder.Step, pressed: Bool = false) {
        for key in step.ended { release(key) }
        // A job the conductor paused for red stays paused until calm: the order's room rule is not the one to wake it.
        for key in [step.run].compactMap({ $0 }) + step.alsoRun where conductor.levels[key] != .paused { release(key) }
        for key in step.wait {
            guard let own = held[key] else { hold(key, pressed: pressed, steps: steps(of: key)); continue }
            // A step the gate had let run in the very moment its script was held.
            let late = steps(of: key).filter { !own.contains($0) }.flatMap { members(of: $0) }
            guard !late.isEmpty else { continue }
            held[key] = own + ProcessControl.send(.pause, to: late)
            saveHeld()
        }
        if !step.joined.isEmpty { say(tf(.orderJoined, ["count": numberText(step.joined.count)])) }
    }

    /// - pressed: from the owner's own press (Pause, a place in the order): the list is read again first (`membersNow`); the
    ///   order's own look and the conductor act on one just read.
    /// false when no process was reached.
    @discardableResult
    private func hold(_ key: JobKey, pressed: Bool = false, steps: [JobKey] = []) -> Bool {
        let shells = ProcessControl.tabShells(of: key, held: Set(heldShells.values.joined()))
        ProcessControl.send(.pause, to: shells)
        if !shells.isEmpty { heldShells[key] = shells }
        let paused = ProcessControl.send(.pause, to: ([key] + steps).flatMap { pressed ? membersNow(of: $0) : members(of: $0) })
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
        if let at = heldAt.removeValue(forKey: key) {
            // With the steps that stood still with their script.
            let stood = Self.seconds(since: at), steps = work.filter { w in w.key != key && held[key]?.contains(w.key) == true }.map(\.key)
            for job in [key] + steps { pausedFor[job, default: 0] += stood }
        }
        // Read before removing: a removal of a missing key still tells every view reading `held` that it changed, and the
        // order releases its running jobs on every read (T145b).
        guard held[key] != nil, let members = held.removeValue(forKey: key) else { return }
        ProcessControl.send(.resume, to: members)
        markAwake(members)
        wakeShell(of: key)
        saveHeld()
    }

    /// Woken now, though the list read before says stopped: a job the order had just let run showed Resume for two seconds, and the
    /// press took it out of the order (T206).
    private func markAwake(_ members: [JobKey]) {
        if !stopped.isDisjoint(with: members) { stopped.subtract(members) }
    }

    /// A job somebody else stopped (Ctrl-Z stops the tab's whole group): every process of it, the gate's clients around it, which no
    /// pause of Steinra's ever touches (`ProcessTree.clients`), and the rest of that group (`ProcessTree.stoppedGroup`).
    private func wakeStopped(_ key: JobKey) {
        let members = membersNow(of: key), known = Set(members), (roots, ours) = notItsOwn(key)
        let group = ProcessTree.stoppedGroup(of: key.pid, rows: rows, myUID: getuid(), otherRoots: roots, never: ours).map(JobKey.init)
        let all = members + Set(stoppedClients(of: key) + group).subtracting(known)
        ProcessControl.send(.resume, to: all)
        markAwake(all)
    }

    /// The gate's clients that stand stopped with a job, in the list last read. One left so never sees its job end: the gate counted a
    /// job that was over, and held every GPU job to the stricter limit, until `fg` (T206).
    private func stoppedClients(of key: JobKey) -> [JobKey] {
        ProcessTree.clients(of: key.pid, rows: rows, myUID: getuid()).filter(\.isStopped).map(JobKey.init)
    }

    /// `ProcessTree.stoppedReaders`, in the list last read.
    private func stoppedReaders(of key: JobKey) -> [JobKey] {
        let (roots, ours) = notItsOwn(key)
        return ProcessControl.stoppedReaders(of: key, rows: rows, otherRoots: roots, never: ours)
    }

    /// What stands stopped in a job's group and is not for it to wake: the other rows' jobs, and what Steinra itself holds.
    private func notItsOwn(_ key: JobKey) -> (roots: Set<Int32>, ours: Set<Int32>) {
        (ProcessTree.otherRoots(work, wrapped: renders.map(\.state.pid), than: key),
         Set((held.values.flatMap { $0 } + heldShells.values.flatMap { $0 }).map(\.pid)))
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
    private func members(of key: JobKey, table: [Int32: [ProcessRow]]? = nil, alive: Set<JobKey>? = nil) -> [JobKey] {
        // A pid a newer process took is not this job: no tree is built from it.
        guard (alive ?? living).contains(key) else { return [] }
        // A pipeline is one row (T144): its other commands go with it.
        let pipeline = work.first { $0.key == key }?.pipeline ?? []
        let roots = ProcessTree.otherRoots(work, wrapped: renders.map(\.state.pid), than: key)
        return ProcessTree.members(of: key.pid, pipeline: pipeline, rows: rows, myUID: getuid(), otherRoots: roots,
                                   never: [getpid()], table: table).map(JobKey.init)
    }

    /// The job's processes at the owner's press: the ones last read, up to 5 s ago (longer with the page closed), and those the
    /// job started since - a script's next render ran on under "Paused", and survived its Stop (T196; the laptop measured 12 of
    /// 67). The ones last read stay in: a root that ended since leaves its children to them.
    private func membersNow(of key: JobKey) -> [JobKey] {
        let before = members(of: key), known = Set(before)
        if let now = ProcessProbe.shared.read(includeUnreadable: true) { rows = now }
        return before + members(of: key).filter { !known.contains($0) }
    }

    /// What a Stop ends. Of a render-run render and of a gate job every step under it, one queued or running at the gate included: its
    /// script alone ended, and the shot it had started rendered on (T205).
    private func stopReach(of key: JobKey) -> [JobKey] {
        let now = membersNow(of: key), atGate = work.first { $0.key == key }?.viaGate ?? false
        guard atGate || renders.contains(where: { $0.state.pid == key.pid }), now.contains(key) else { return now }
        return ProcessTree.everything(under: key.pid, rows: rows, myUID: getuid(), never: [getpid()]).map(JobKey.init)
    }

    /// Jobs that ended by themselves or by a stop: nothing left to wake or to force quit. And a job Pulse paused that
    /// something else woke — a Quit (it wakes the app first), `fg`, `kill -CONT` — is no longer Pulse's: it leaves the
    /// paused list and the order, so the row does not say "paused" while it runs (change scan, 2026-11-14).
    private func forgetGone(readAt: ReadTime) {
        let alive = living
        // One that outlived its Stop for ten minutes goes on (Claude's own question answered with Cancel, a server that ignores it): its
        // row gets its Stop back, and the looks every 2 s end (T205).
        let asked = stopping.filter { alive.contains($0.key) && $0.value.isWithin(600, of: readAt.date) }
        if asked.count != stopping.count { stopping = asked }
        if !pausedFor.isEmpty { pausedFor = pausedFor.filter { alive.contains($0.key) } }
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
        write(held.values.flatMap { $0 } + heldShells.values.flatMap { $0.reversed() }, to: heldFile)
    }

    /// Ticks while an order is on, a stop waits for its Force quit or a Terminal tab is paused, slowly while any other job is, and as `JobSound.pace` says while he wants to hear the
    /// jobs' ends; otherwise nothing runs.
    private func schedule() {
        // A paused tab too: its job may be ended from another tab, and nothing else would look and wake the shell.
        let paces: [Duration?] = [order.isOn || !stopping.isEmpty || !heldShells.isEmpty ? Self.tick : nil, held.isEmpty ? nil : Self.heldTick, JobBell.chosen.pace.map { .seconds($0) }]
        let pace = paces.compactMap { $0 }.min()
        guard pace != ticking else { return }
        ticker?.cancel()
        ticker = nil
        ticking = pace
        guard let pace else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                // Loose, so that macOS wakes the processor for several timers at once.
                try? await Task.sleep(for: pace, tolerance: pace / 10)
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

    /// - step: where it stands, for one who waits for it (`GateKeeper`).
    func readAndObserve(step: LookStep = LookStep()) async {
        let readAt = ReadTime()
        let (rows, renders, reservations, lock) = await Task.detached(priority: .utility) {
            step.now = .list
            let rows = ProcessProbe.shared.read(includeUnreadable: true)
            step.now = .renders
            let renders = JobsProbe.renders()
            step.now = .reservations
            return (rows, renders, JobsProbe.reservations(), JobsProbe.lock())
        }.value
        // No list is no news: the last reading stands, rather than every job read as ended.
        guard let rows else { return }
        await observe(rows: rows, renders: renders, reservations: reservations, lock: lock, readAt: readAt, step: step)
    }

    /// A Blender opened from the Dock counts as rendering by its CPU alone, which takes two reads.
    private func readKnowingUse() async {
        await readAndObserve()
        guard !cpuKnown else { return }
        try? await Task.sleep(for: .seconds(1))
        await readAndObserve()
    }

    /// The apps his jobs and Claude Code sessions run in now (`RunningList.hosts`), read for a yes to quit: the question, or the list he ticked on, may have stood for minutes, and an
    /// app that a job had begun in since was quit with that job (T282, the laptop's T277).
    func appsWithJobs() async -> Set<String> {
        await readKnowingUse()
        return RunningList.hosts(work, rows: rows, renderRuns: renders.map(\.state.pid))
    }
}
