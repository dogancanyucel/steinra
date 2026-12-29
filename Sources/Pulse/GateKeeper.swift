import Foundation
import os
import PulseCore
import PulseProbes
import PulseText

/// Steinra's side of the gate (T27): on every sample it drops requests whose agent is gone, starts the first waiting
/// job when the GPU and RAM are enough (`Gate`), and publishes the state the `steinra` command reads. Then the
/// conductor (T30, `WorkControl.conduct`) answers red pressure for the gate's jobs and every other render or command.
@MainActor @Observable
final class GateKeeper {
    static let shared = GateKeeper()
    private init() {}

    /// The last state published; nil until the first look. Not observed: its time and readings change on every look,
    /// and a page reading it was drawn again every 5 s (T92) — pages read `shown`.
    @ObservationIgnored private(set) var state: GateState?
    /// The gate's jobs as My jobs shows them, set only when they changed.
    private(set) var shown = GateShown()
    /// The last reading and when it was taken: the run order judges room by it too (T30), so both lines read the Mac
    /// the same way.
    @ObservationIgnored private(set) var reading: (value: GateReading, at: Date)?

    /// The reading if it is fresh (the gate looks every 5 s), else nil — an old reading is not room.
    func freshReading(now: Date) -> GateReading? {
        guard let reading, reading.at.isWithin(GateState.staleAfter, of: now) else { return nil }
        return state?.beside(reading.value) ?? reading.value
    }

    /// The gate's jobs still loading: their declared need is not in the memory reading yet.
    func loading(now: Date) -> [Gate.Loading] {
        (state?.running ?? []).compactMap { j in
            j.grantedAt.isWithin(Gate.warmup, of: now) ? Gate.Loading(need: j.needRAM, gpu: j.onGPU) : j.stillGrows.map { Gate.Loading(need: $0, gpu: false) }
        }
    }

    /// T101 (owner, 2026-12-06): gamer mode, turned on and off only by his press in the preview; while on, nothing new
    /// starts (`GateReading.gamerMode`). Kept in memory: Steinra quitting ends it, so a forgotten one never outlives it.
    var gamerMode = false {
        didSet { if gamerMode != oldValue { Self.log.notice("gate: gamer mode \(self.gamerMode ? "on" : "off", privacy: .public)") } }
    }

    /// T209 (owner, 2026-12-22): the project he put first in My jobs, by his press only. On disk too: an update of Steinra in the middle of the
    /// evening must not end it unseen.
    private(set) var first: FirstProject?
    @ObservationIgnored private let firstFile = StoredJSON<[FirstProject]>(url: StoredJSON<[FirstProject]>.supportURL("first.json"), fresh: [])
    /// Since when a job of it waits on a hot chip with the others slowed: after `Gate.First.heatWait` it starts all the same.
    @ObservationIgnored private var firstHeatSince: Date?

    /// - folder: the project's own folder; nil ends it.
    func putFirst(_ folder: String?) {
        first = folder.map { FirstProject(folder: $0, now: Date()) }
        firstHeatSince = nil
        Self.log.notice("gate: a project first \(folder == nil ? "off" : "on", privacy: .public)")
        let file = firstFile, kept = first.map { [$0] } ?? [], log = Self.log
        Task.detached(priority: .utility) {
            do { try file.save(kept) } catch { log.error("first.json not saved: \(error.localizedDescription, privacy: .public)") }
        }
    }

    @ObservationIgnored private let files = GateFiles()
    /// T82: keeps the last GPU-time read, so two looks 5 s apart name who holds the GPU for a long-waiting job.
    @ObservationIgnored private let gpuWatch = GPUHolderWatch()
    /// T95: running jobs asked without `--gpu` that were seen on the GPU; kept while they run (`GPUUse`).
    @ObservationIgnored private var gpuSeen: Set<String> = []
    /// The GPU meter jumps between samples; the gate judges the mean of the last few.
    @ObservationIgnored private var gpuSamples: [Double] = []
    /// T105's idle start judges the CPU over the same samples as the GPU. Neither is known before the window is full: one
    /// low sample after an unread one let a GPU job start on a busy GPU (T148).
    @ObservationIgnored private var cpuSamples: [Double] = []
    static let gpuWindow = 3
    /// T269: what the running jobs used of the processor over the last minute.
    @ObservationIgnored private var recentUse = Gate.RecentUse()
    /// T271: the most memory each running job has held.
    @ObservationIgnored private var mostMemory = MostMemory()
    @ObservationIgnored private var wasSpilling = false
    /// T290: the waiting jobs that cannot use the Mac now, as of the last look (`GateDesk.Look.stuck`).
    @ObservationIgnored private(set) var stuck: Set<String> = []
    /// The gate's jobs' own processes, as of the last look: the conductor manages them with the rest.
    @ObservationIgnored private(set) var children: [JobKey] = []
    @ObservationIgnored private var looking = false
    /// The requests there were at the last look, those it could not read included: one of them is not new to the next.
    @ObservationIgnored private var looked: Set<String> = []
    /// A look that decides reads the process list again once it is older than this (the gate looks every 5 s)…
    static let renderReadAge: TimeInterval = 4
    /// …and a list older than this does not say whether a render runs.
    static let renderReadMaxAge: TimeInterval = 15
    /// Waiting jobs the owner cancelled in My jobs (owner, 2026-11-17: "add the cancel button"), and when each Cancel
    /// may go out (`GateCancels`); their rows leave the page at once.
    private(set) var cancels = GateCancels()
    var cancelled: Set<String> { cancels.ids }
    @ObservationIgnored private var lastPrune: Date = .distantPast
    /// T226: how long the gate's jobs took, by which My jobs says when one ends. Set only when the ledger was read or a job ended.
    private(set) var past = PastRuns()
    @ObservationIgnored private var runs = GateRuns()
    @ObservationIgnored private let ledger = JobLedger()
    /// The runs that ended before the ledger was read: they wait for it, or its read would forget them. nil once it was.
    @ObservationIgnored private var endedEarly: [JobRun]? = []
    @ObservationIgnored private var lastLook: ReadTime?
    /// The gate's jobs he ended himself, until they are gone from the list: no whole runs.
    @ObservationIgnored private var endedByHim: Set<Int32> = []
    func ended(byHim jobs: [JobKey]) { endedByHim.formUnion(jobs.map(\.pid)) }
    /// His Stop on jobs of the gate's, written down before they hear of it, so that their agents do not start them again (`GateFiles.markStopped`); nil takes it back.
    func markStopped(_ jobs: [JobKey], at: Date?) { if !Set(children).isDisjoint(with: jobs) { files.markStopped(jobs, at: at) } }
    /// Seconds the gate's job of this process has worked, neither paused nor with the Mac asleep, as of the last look.
    func worked(_ pid: Int32) -> TimeInterval? { runs.worked(pid) }
    /// T44: the timed jobs already told, and where a new one is told (Monitor's alert path).
    /// nil until the first look, which reads the last state of the Steinra before this one.
    @ObservationIgnored private var timedNotices: TimedNotices?
    /// T133: the first's approach to its start, handed from look to look, and the long memory waits already told.
    @ObservationIgnored private var nearLine: Gate.NearLine?
    @ObservationIgnored private var memoryWaitNotices = MemoryWaitNotices()
    @ObservationIgnored var tell: ((Alert) -> Void)?
    /// When the look under way began, and whether its hanging was told (T343). A look takes a tenth of a second; clients take a word over 20 s old for no word.
    @ObservationIgnored private var lookBegan = Date.distantPast
    @ObservationIgnored private var toldSlow = false
    private static let slowLook: TimeInterval = 10
    /// No App Nap while there are jobs to share the Mac out to (T354).
    @ObservationIgnored private let stays = StaysAwake()
    /// The crash of this day, once it was read; each look puts it into the state.
    @ObservationIgnored private var systemCrash: SystemCrash?
    /// The process list is waited for so long, then the look goes on without it: a render may run then, and a job holds what it held (T346). Beside 200 busy programs it takes 0.1 s.
    private static let listPatience: Duration = .seconds(5)
    @ObservationIgnored private var listStep = LookStep()
    @ObservationIgnored private lazy var list = PatientRead(hangs: { [weak self] in self?.tellHang() }, back: { seconds in
        GateKeeper.log.notice("gate: the process list is back after \(Int(seconds), privacy: .public) s")
    })
    /// This Steinra, for the clients that find its word old.
    nonisolated static let app = JobKey(pid: getpid(), started: ProcessProbe.started(getpid()))
    /// A job ended by itself that he wants to be told of (T333).
    @ObservationIgnored var tellEnd: ((JobRun) -> Void)?
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "gate")

    /// Another program may hold the file for a moment: taken for a list without runs, every job said "end not known yet" until Steinra's next start (T252).
    private func readPast() async {
        for wait in [1, 2, 4, 8, 0] {
            if let read = await ledger.pastIfRead() { past = read; break }
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        }
        let early = endedEarly ?? []
        endedEarly = nil
        keep(early)
    }

    private func keep(_ whole: [JobRun]) {
        guard endedEarly == nil else { endedEarly?.append(contentsOf: whole); return }
        for run in whole { past.add(run) }
        Task { [ledger] in for run in whole { await ledger.append(run) } }
    }

    func look(_ s: Sample) {
        if let g = s.gpu { gpuSamples = Array((gpuSamples + [g]).suffix(Self.gpuWindow)) } else { gpuSamples = [] }
        if let c = s.cpu { cpuSamples = Array((cpuSamples + [c]).suffix(Self.gpuWindow)) } else { cpuSamples = [] }
        // One look at a time: a slow disk must not stack them up.
        guard !looking else {
            // Which of its steps hangs is told once, while it does: on 2026-12-28 four minutes went by without a word in the log (T343).
            if !toldSlow, !lookBegan.isWithin(Self.slowLook, of: Date()) {
                toldSlow = true
                Self.log.notice("gate: a look hangs at: \(LookStep.shared.now.rawValue, privacy: .public)")
            }
            return
        }
        (looking, toldSlow, lookBegan) = (true, false, Date())
        if timedNotices == nil {
            let before = files.state()
            timedNotices = TimedNotices(last: before)
            Task { await readCrash(before: before) }
            if first == nil { first = firstFile.current().first { $0.isOn(at: s.time) } }
            Task { await readPast() }
        }
        if let first, !first.isOn(at: s.time) { putFirst(nil) }
        Task {
            await judge(s)
            looking = false
            if toldSlow { Self.log.notice("gate: the look that hung took \(Int(Date().timeIntervalSince(self.lookBegan)), privacy: .public) s") }
            send(cancels.lookFinished())
        }
    }

    /// The Mac went down by itself and is up again (T352, the laptop's T361): for an hour its agents read in `steinra status` why their jobs are gone, and he gets one notice. Read twice: macOS
    /// writes the report as it comes up, now and then after Steinra stands, and he takes no notice yet as he signs in.
    /// - before: the state the Steinra before this one left, read before the first look wrote over it.
    private func readCrash(before: GateState?) async {
        for wait in [0, 60] {
            try? await Task.sleep(for: .seconds(wait))
            guard let panics = await Task.detached(priority: .utility, operation: { PanicProbe.recent() }).value, let crash = SystemCrash.latest(panics: panics, before: before, now: Date()) else { continue }
            systemCrash = crash
            if wait > 0 { tell?(Alert(kind: .systemCrash, key: crash.key, facts: .systemCrash(crash), time: Date())) }
        }
    }

    /// Which question to macOS hangs, and about which program: by its name in the last list, for to ask macOS for it could hang too.
    private func tellHang() {
        let pid = listStep.pid, name = pid.flatMap(WorkControl.shared.nameInList)
        Self.log.notice("gate: the process list hangs at: \(self.listStep.now.rawValue, privacy: .public) \(pid.map(String.init) ?? "", privacy: .public) \(name ?? "", privacy: .public); the look goes on without it")
    }

    private func judge(_ s: Sample) async {
        let files = self.files, now = s.time, control = WorkControl.shared
        // T37: a GPU job's limit depends on whether a render runs, which only the process list tells. A look that decides goes by a list
        // read now (2.3 ms a read), not by the page's last one: a render started since then let a GPU job in beside it (T207). Until two
        // fresh reads exist the strict limit holds.
        LookStep.shared.now = .requests
        let asked = await Task.detached(priority: .utility) { files.listedRequests() }.value.subtracting(looked)
        if !asked.isEmpty { stays.set(true) }
        LookStep.shared.now = .processes
        if state?.wantsFreshList(asked: asked, now: now, listTellsPauses: false) ?? !asked.isEmpty, control.readOlder(than: Self.renderReadAge) {
            // A step of its own for each read: one that hangs goes on naming where, whoever reads beside it.
            if list.hangsSince == nil { listStep = LookStep() }
            let step = listStep
            _ = await list.run(within: Self.listPatience) { await control.readAndObserve(step: step) }
        }
        var reading = GateReading(
            availableRAM: s.memory?.forJobs, pressure: s.memory?.pressure ?? .unknown,
            gpuBusy: gpuSamples.count < Self.gpuWindow ? nil : gpuSamples.reduce(0, +) / Double(gpuSamples.count),
            totalRAM: s.memory?.total,
            renderRunning: control.renderRunning(maxAge: Self.renderReadMaxAge) ?? true,
            // T105 (owner 2026-12-05: the Mac checks CPU and temperature too): an idle, cool Mac starts a job once its own
            // need is free. The Mac passed neither, so the rule never held here (the laptop's 87bba116, ported T123).
            cpuBusy: cpuSamples.count < Self.gpuWindow ? nil : cpuSamples.reduce(0, +) / Double(cpuSamples.count),
            celsius: s.temperatures.socMax,
            hottestSoC: s.temperatures.socMax, gamerMode: gamerMode)
        reading.isSpilling = s.swap.isSpilling
        if s.swap.isSpilling != wasSpilling {
            wasSpilling = s.swap.isSpilling
            Self.log.notice("gate: \(self.wasSpilling ? "memory runs over to the SSD, nothing new starts" : "memory runs over no more", privacy: .public)")
        }
        let read = reading, spilled = s.swap.grown
        self.reading = (reading, s.time)
        let first = self.first, ignoresHeat = firstHeatSince.map { !$0.isWithin(Gate.First.heatWait, of: now) } ?? false
        let gpuWatch = self.gpuWatch, seenBefore = gpuSeen, near = nearLine, makers = control.readOlder(than: Self.renderReadMaxAge) ? [] : control.heatMakers
        let running = (state?.running ?? []).compactMap { job in job.pid.map { (id: job.id, pid: $0) } }, order = control.gatePlaces(state), holds = control.holds(state)
        // Only while a job waited at the last look: the list goes by the same read as the makers of the heat.
        let outside = state?.waiting.isEmpty ?? true || control.readOlder(than: Self.renderReadMaxAge) ? [] : control.outside(state)
        if let read = control.processorUse(of: running.map(\.pid)) { recentUse.take(read.use, at: read.at) }
        let use = recentUse, past = self.past, held = mostMemory, recent = control.recentRows(within: Self.renderReadAge)
        let prune = !lastPrune.isWithin(3600, of: now)
        if prune { lastPrune = now }
        // Only while a job runs: the list costs 2.3 ms a look.
        LookStep.shared.now = .memory
        if !running.isEmpty, list.hangsSince == nil { listStep = LookStep(); listStep.now = .memory }
        let counted = running.isEmpty ? MostMemory() : await list.run(within: Self.listPatience) {
            await Task.detached(priority: .utility) {
                var most = held
                if let rows = recent ?? ProcessProbe.shared.read(includeUnreadable: true) { most.take(running.map(\.pid), rows: rows, myUID: getuid(), helpers: JobHelpers.bytes(rows, worksFor: ProcessProbe.worksFor), simulators: { SimulatorProbe.open(rows) }, arguments: ProcessProbe.arguments) }
                return most
            }.value
        } ?? held
        cancels.lookStarted()
        let cancelledIDs = cancels.ids, crash = systemCrash
        let timed = runs, at = ReadTime(), awake = lastLook.map { at.awakeSince($0) } ?? 0
        lastLook = at
        LookStep.shared.now = .files
        let (look, clocks, ended, most) = await Task.detached(priority: .utility) {
            if prune { files.pruneDone(now: now) }
            // Of the processes as they are: with My jobs closed the last list may be hours old, and `steinra status` said PAUSED
            // of a job that ran (T205).
            let pausedIDs = Set(running.filter { ProcessProbe.isStopped($0.pid) }.map(\.id))
            /// Where the desk's own work stands: a step it asks for says its name and gives the word back.
            @Sendable func step<T>(_ name: LookStep.Name, _ work: () -> T) -> T {
                LookStep.shared.now = name
                defer { LookStep.shared.now = .files }
                return work()
            }
            LookStep.shared.now = .files
            let look = GateDesk.look(files: files, reading: read, now: now, paused: pausedIDs, cancelled: cancelledIDs,
                                 gpuHolders: { step(.gpuHolders) { gpuWatch.holders(now: now) } }, heatMakers: { makers }, gpuSeen: seenBefore, nearLine: near, first: first, ignoresHeat: ignoresHeat,
                                 place: ChatNames.shared.place,
                                 gpuUse: { jobs in step(.gpuUse) { GPUUse.seen(jobs: jobs, reading: GPUHolderWatch.readNow(now), parent: ProcessProbe.parent) } },
                                 cpuOf: { use.most($0) }, runs: { past.of($0.name, in: $0.folder) }, worked: { timed.worked($0) },
                                 held: { past.counts($0) }, mostOf: { counted[$0] }, took: { past.memory($0.name, in: $0.folder) },
                                 placed: order.placed, behind: order.behind, pressed: order.pressed, spilled: spilled, holds: holds, outside: { outside }, app: Self.app, crash: crash,
                                 stopped: { ProcessProbe.isStopped($0.pid) }, alive: ProcessProbe.alive)
            var clocks = timed
            let ended = clocks.look(look.state.running, awake: awake, now: now, done: files.done)
            return (look, clocks, ended, counted)
        }.value
        mostMemory = most
        runs = clocks
        let whole = GateRuns.whole(ended, stopped: endedByHim)
        endedByHim.formIntersection(look.state.running.compactMap(\.pid))
        if !whole.isEmpty {
            keep(whole)
            let chosen = UserDefaults.standard.string(forKey: JobMessage.key).flatMap(JobMessage.init) ?? .standard
            for run in chosen.wanted(whole) { tellEnd?(run) }
        }
        LookStep.shared.now = .pageAndOrder
        await apply(look, reading: reading, at: now)
    }

    private func apply(_ look: GateDesk.Look, reading: GateReading, at now: Date) async {
        state = look.state
        stays.set(StaysAwake.hasWork(look.state))
        for _ in look.gpuSeen.subtracting(gpuSeen) { Self.log.notice("gate: a job asked without --gpu was seen on the GPU") }
        gpuSeen = look.gpuSeen
        if look.nearLine != nil, look.nearLine != nearLine { Self.log.notice("gate: the first job is near its start; jobs that fit near it are held for a while") }
        nearLine = look.nearLine
        stuck = look.stuck
        let jobs = GateShown(running: look.state.running, waiting: look.state.waiting)
        if jobs != shown { shown = jobs }
        // T131: the free memory and the line a job was started on, so a job held after its start can be read back
        // against what Steinra saw (a bare "a job started" left Noodlewhy's 18 vs 19.2 GB question unanswerable).
        for id in look.granted {
            guard let r = look.running.first(where: { $0.request.id == id })?.request else { continue }
            let others = look.running.filter { $0.request.id != id }, usual = Gate.startsAt(r, reading: reading, running: others, now: now)
            // Below the usual line only the first in line starts, once it has waited (T336).
            let line = reading.availableRAM.map { $0 < usual } ?? false ? Gate.startsAt(r, reading: reading, running: others, now: now, isFirst: true) : usual
            Self.log.notice("""
                gate: a job started at \(reading.availableRAM.map(GateText.gb) ?? "unknown", privacy: .public) free, asked \(GateText.gb(r.need), privacy: .public), \
                line \(GateText.gb(line), privacy: .public)
                """)
        }
        if !look.dropped.isEmpty { Self.log.notice("gate: \(look.dropped.count, privacy: .public) requests dropped, their agent gone") }
        children = GateDesk.children(look.running, parent: ProcessProbe.parent)
        looked = look.asked
        cancels.lookApplied(asked: look.asked)
        for job in timedNotices?.toTell(look.timed) ?? [] {
            Self.log.notice("gate: an agent set a timed job")
            tell?(TimedNotices.alert(job, now: now))
        }
        for alert in memoryWaitNotices.toTell(look.state.waiting, now: now) {
            Self.log.notice("gate: a job has waited 30 min for memory")
            tell?(alert)
        }
        await WorkControl.shared.yield(to: first, gateWork: look.firstHasWork,
                                       gateFolders: Dictionary(look.running.compactMap { r in r.request.child.map { ($0.pid, r.request.folder) } }, uniquingKeysWith: { a, _ in a }), now: now)
        // Counted from the look that slowed the others, for as long as the chip stays hot: 30 s each time would hold it again and again.
        if !look.firstHasWork || !Heat.isHot(reading.hottestSoC) { firstHeatSince = nil } else if firstHeatSince == nil, look.firstWaitsForHeat { firstHeatSince = now }
        await WorkControl.shared.conduct(reading: reading, now: now)
    }

    /// My jobs' Cancel on a waiting job: it leaves the line and its agent is told the owner cancelled it.
    func cancel(id: String, name: String) {
        guard GateFiles.isValidID(id) else { return }
        send(cancels.ask(.init(id: id, name: name)))
    }

    private func send(_ jobs: [GateCancels.Job]) {
        guard !jobs.isEmpty else { return }
        let files = self.files, ids = cancels.ids
        // No look has run yet (the page shows no waiting row then): the newest state on disk is the base.
        let base = state ?? GateState(time: Date(), availableRAM: nil, pressure: .unknown, gpuBusy: nil, waiting: [], running: [])
        Task {
            let outcomes = await Task.detached(priority: .userInitiated) {
                jobs.map { GateDesk.cancel($0.id, files: files, state: base, cancelled: ids) }
            }.value
            for (job, outcome) in zip(jobs, outcomes) {
                switch outcome {
                case .cancelled, .gone:
                    Self.log.notice("gate: a waiting job was cancelled by the owner")
                    WorkControl.shared.say(tf(.gateCancelled, ["job": job.name]))
                case .alreadyStarted:
                    cancels.undo(job.id)
                    WorkControl.shared.say(tf(.gateCancelTooLate, ["job": job.name]))
                case .notStopped:
                    cancels.undo(job.id)
                    WorkControl.shared.say(tf(.bgNotDone, ["label": job.name, "reason": tf(.refusalNotPermitted, ["app": ThisApp.name])]))
                }
            }
        }
    }
}

/// The part of the gate's state a page shows: its running and waiting jobs (a waiting row's reason carries its numbers).
struct GateShown: Equatable {
    var running: [GateState.Job] = []
    var waiting: [GateState.Waiting] = []
}
