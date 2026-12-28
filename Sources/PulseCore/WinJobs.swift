import Foundation

/// A process the conductor put in Windows' efficiency mode, with the priority class it had, so calm, the owner, quit and
/// the next launch after a crash give back exactly that.
public struct SlowedProcess: Codable, Sendable, Equatable {
    public var key: JobKey
    /// The process's own priority class before it was slowed (NORMAL_PRIORITY_CLASS is 0x20).
    public var priority: UInt32
    public init(key: JobKey, priority: UInt32) { self.key = key; self.priority = priority }
}

/// A job the owner paused himself and the processes Steinra suspended for it: what a back-soon close leaves paused
/// for the next Steinra (`kept.json`, T174).
public struct KeptPause: Codable, Sendable, Equatable {
    public var job: JobKey
    public var processes: [JobKey]
    /// The Mac's Terminal tab shells stopped with it, outermost first; nil on Windows and for a job outside a tab.
    public var shells: [JobKey]?
    public init(job: JobKey, processes: [JobKey], shells: [JobKey]? = nil) { self.job = job; self.processes = processes; self.shells = shells }

    /// The jobs the owner paused himself (Pause, gamer mode's Pause all): held, yet neither waiting in the run order nor
    /// eased off by the conductor - both let go of a job the owner pauses. One rule for both platforms.
    public static func owners(held: [JobKey: [JobKey]], shells: [JobKey: [JobKey]] = [:], order: RunOrder, conductor: Conductor) -> [KeptPause] {
        held.filter { order.position(of: $0.key) == nil && conductor.levels[$0.key] == nil }
            .map { KeptPause(job: $0.key, processes: $0.value, shells: shells[$0.key]) }
            .sorted { $0.job.pid < $1.job.pid }
    }

    /// The start after the last Steinra went: what to wake and which of the owner's pauses to take up again. Only a
    /// back-soon close writes `kept`, and a pause is taken up only while held.json still lists every process of it, so
    /// whatever a crash, End task or half-written close left is woken, as before T174: what only kept.json names too.
    /// - alive: whether the job itself still runs; what an ended job left paused under it is woken. No default: the
    ///   Windows start once took up an ended job's pause by leaving it out (W3, T192 scan).
    public static func recovery(held: [JobKey], kept: [KeptPause],
                                alive: (JobKey) -> Bool) -> (wake: [JobKey], adopt: [KeptPause]) {
        let listed = Set(held)
        let adopt = kept.filter { !$0.processes.isEmpty && ($0.processes + ($0.shells ?? [])).allSatisfy(listed.contains) && alive($0.job) }
        var seen = Set(adopt.flatMap { $0.processes + ($0.shells ?? []) })
        return ((held + kept.flatMap { $0.processes + ($0.shells ?? []).reversed() }).filter { seen.insert($0).inserted }, adopt)
    }
}

/// What My jobs on Windows does to processes: Windows' own calls in the app (`WorkProbe`), fakes in the tests. Every
/// call checks each key's start time first, so a pid Windows gave to another program is never reached.
public struct JobHands: @unchecked Sendable {
    /// Suspends each process; returns the ones suspended.
    public var pause: ([JobKey]) -> [JobKey]
    public var resume: ([JobKey]) -> Void
    /// Efficiency mode on; returns the ones reached, with what to give back.
    public var slow: ([JobKey]) -> [SlowedProcess]
    public var unslow: ([SlowedProcess]) -> Void
    /// Every change to what Steinra paused or slowed: a crash leaves a list the next launch undoes.
    /// False when it could not be written: nothing is paused or slowed on Steinra's own account then, and it is tried again.
    public var save: (_ held: [JobKey], _ slowed: [SlowedProcess]) -> Bool
    /// Gives these their class back where they run idle now: what a slowed job started and no row of its own reaches.
    public var free: ([SlowedProcess]) -> Void
    /// The processes now; nil when Windows gave none.
    public var look: () -> [WinProcess]?
    /// The ones of these that run at idle priority now.
    public var idle: ([JobKey]) -> [JobKey]
    /// A process's own working folder; nil when Windows does not say.
    public var folder: (Int32) -> String?

    public init(pause: @escaping ([JobKey]) -> [JobKey], resume: @escaping ([JobKey]) -> Void,
                slow: @escaping ([JobKey]) -> [SlowedProcess], unslow: @escaping ([SlowedProcess]) -> Void,
                save: @escaping ([JobKey], [SlowedProcess]) -> Bool, free: @escaping ([SlowedProcess]) -> Void = { _ in },
                look: @escaping () -> [WinProcess]? = { nil }, idle: @escaping ([JobKey]) -> [JobKey] = { _ in [] },
                folder: @escaping (Int32) -> String? = { _ in nil }) {
        self.pause = pause; self.resume = resume; self.slow = slow; self.unslow = unslow; self.save = save; self.free = free; self.look = look
        self.idle = idle; self.folder = folder
    }
    /// A measuring copy's: it shows his jobs and touches none, nor his Steinra's lists (T205: a Pause pressed on a copy froze the job for
    /// good once the copy was ended).
    public static let none = JobHands(pause: { _ in [] }, resume: { _ in }, slow: { _ in [] }, unslow: { _ in }, save: { _, _ in true })
}

/// My jobs on Windows, part 3 (T51; owner 2026-11-28: all four parts of the Mac's My jobs, in order): the Mac's
/// `WorkControl` on Windows' rows - the owner's run order (`RunOrder`: #1 runs, the others run while the laptop has room
/// and wait paused when it has none, new work joins after 10 s) and the conductor (`Conductor`: while memory is red, the
/// least needed render or command is slowed, then paused, one step per 30 s, undone on calm). Pure: it decides, the
/// hands act; the app owns one for its whole life, so the order goes on with the window closed.
public struct WinJobs {
    /// A pause this young is not judged by a reading: NtSuspendProcess returns before every thread has stopped, and a
    /// busy thread on another core can read as running for a moment (SIGSTOP on the Mac is immediate).
    public static let pauseSettles: TimeInterval = 4

    public private(set) var work: [WorkItem] = []
    public private(set) var processes: [WinProcess] = [] { didSet { (last, table) = (table, Table(processes, ownPID: ownPID)) } }
    /// The list as the walks below need it, made once for each read: a slowed job's list asks it for every process on it (T218).
    private struct Table {
        var living: Set<JobKey> = []
        var index = WinWork.TreeIndex([])
        /// A gate client waiting for its grant is never paused with the session above it: it would freeze when the grant
        /// came, and the gate would keep its memory for nothing (the Mac's `ActiveWork.isRelay`). Nor is Steinra.
        var never: Set<Int32> = []
        init() {}
        init(_ processes: [WinProcess], ownPID: Int32) {
            living = Set(processes.map { JobKey(pid: $0.pid, started: $0.started) })
            index = WinWork.TreeIndex(processes)
            never = Set(processes.filter { WinWork.isRelay($0.path) }.map(\.pid) + [ownPID])
        }
        /// Windows' number of the start of this very process.
        func order(of key: JobKey) -> UInt64? { index.byPID[key.pid].flatMap { JobKey(pid: $0.pid, started: $0.started) == key ? $0.order : nil } }
    }
    private var table = Table()
    /// The read before it: what ended since is known there alone.
    private var last = Table()
    public private(set) var order = RunOrder()
    public private(set) var conductor = Conductor()
    /// Jobs Steinra paused (the owner's Pause, the order's wait, the conductor) -> the processes it suspended.
    public private(set) var held: [JobKey: [JobKey]] = [:]
    /// Jobs Steinra slowed -> the living processes it put in efficiency mode, or that were born in it. A process is on one list only: on a
    /// second one stood the slow class as its own, and a quit left it slow in one case of two (T218).
    public private(set) var slowed: [JobKey: [SlowedProcess]] = [:]
    /// Jobs given back since the last read -> their priority class: what they started after the read before is given
    /// back by the next one.
    private var unslowed: [JobKey: [SlowedProcess]] = [:]
    /// Everything that ran under a job when it was slowed, other rows' and clients' included: what comes later was born slow.
    private var under: [JobKey: Set<JobKey>] = [:]
    /// A slowed job's own class and folder: its first process may be gone from the list when they are asked for.
    private var terms: [JobKey: (priority: UInt32, home: [String])] = [:]
    /// Processes that were there when a slowing began, or were looked at since: the others may have been born slow without a parent (`strays`).
    private var judged: Set<JobKey> = []
    /// The ones that were there when it began: an idle class one of these has is its own.
    private var there: Set<JobKey> = []
    /// The lists could not be written: tried once at a read, less and less often (`AskAgain`), and nothing is paused or slowed by itself until it went
    /// through. Each step tried it anew: with the disk full the window stood for half a second for each job of each look (T223).
    private var unsaved = false
    private var again = AskAgain()
    private var heldAt: [JobKey: Date] = [:]
    /// Seconds each living job has stood paused by Steinra, as of the last read (`pausedSeconds`).
    private var pausedFor: [JobKey: TimeInterval] = [:]
    private var lastRead: Date?
    /// The project the owner put first (T218), until he ends it or its time is up.
    public private(set) var first: FirstProject?
    /// Which of the others run slowed for it, look by look: the rule both systems share (T222).
    private var yields = FirstYield()
    /// Other projects' jobs slowed for it, given back when it has no work or is first no more.
    public var behindFirst: Set<JobKey> { yields.behind }
    /// A check's own jobs (`--jobs-only`): new work joins and the conductor acts only on these, so a check never
    /// pauses or slows another session's job (the Mac's `arrivalFilter`). nil = all.
    public var only: ((JobKey) -> Bool)?
    /// The gate's jobs still loading (granted under `Gate.warmup` ago): the order counts their memory as taken, so the
    /// two lines never hand out the same room twice (the Mac's `RunOrder.step(others:)`). Set on every gate look.
    public var gateLoading: [Gate.Loading] = []
    /// The owner's gamer mode itself: known while the laptop's room is not. Set on every read, before `observe`.
    public var gamerMode = false
    /// The gate's running jobs by their process's pid -> the pids in their job objects (T123), so Pause and the
    /// conductor reach a job's process whose parent chain broke. Set on every read, before `observe`.
    public var gateMembers: [Int32: Set<Int32>] = [:] { didSet { gateRoots = GateJobObject.roots(gateMembers) } }
    /// Each member's own gate job: of nested ones the innermost, as `WinWork.find` has it.
    private var gateRoots: [Int32: Int32] = [:]
    /// The gate's requests by their processes: the `steinra run` that asked and, once it runs, its job. Set on every read, before `observe`.
    public var gateAsked: [(client: Int32, job: Int32?)] = []
    /// The gate as its last look left it, and its waiting jobs that cannot use the laptop now (`GateDesk.Look.stuck`): some have a place in his order (T299). Set on every look.
    public var gate: GateState?
    public var gateStuck: Set<String> = []
    /// When he last gave a job a place: at the gate what goes first by his word holds the others from then on, ten minutes of their own waiting at most (`Gate.First.since`).
    public private(set) var orderPressed = Date.distantPast
    /// Whose each job is by the chat that asked for it, kept from the first read that saw it (T223, G3-1).
    private var chats = ChatFolders()
    /// His Desktop, Documents and Downloads wherever they lie (`FirstProject.choices`), none a project. Set once, before the first read.
    public var personal: [String] = []
    /// Set by the quit's `wakeAll`: nothing may pause or slow a job after it, since nobody is left to undo it. A question
    /// open while Steinra closes (Stop... in the game frame, quit.ps1's WM_CLOSE meanwhile) returns after WM_DESTROY,
    /// and its caller's read under red memory slowed and paused jobs for good (T192 W6).
    public private(set) var closed = false
    private let ownPID: Int32
    private let hands: JobHands

    public init(ownPID: Int32, hands: JobHands) {
        self.ownPID = ownPID
        self.hands = hands
    }

    // MARK: - Reading

    public var living: Set<JobKey> { table.living }

    /// The jobs on the list that have ended and only hang on their way out (`WinProcess.hasEnded`): one whose child works on is not over. The order goes on to the next and the bell
    /// rings, as if Windows had let go of them (T341).
    public var over: Set<JobKey> {
        let ended = Set(processes.filter(\.hasEnded).map { JobKey(pid: $0.pid, started: $0.started) })
        return ended.isEmpty ? [] : ended.subtracting(work.filter { !$0.hasEnded }.map(\.key))
    }

    /// Whether something here waits on a reading, so that Steinra may not close for an update now.
    /// A paused job counts (W3, T192 scan): only a reading sees its root end and wakes what it left suspended.
    /// So does one just given back: what it started since the last read is still slow (T205).
    public var isActing: Bool { !closed && (order.isOn || conductor.isActing || !slowed.isEmpty || !held.isEmpty || !unslowed.isEmpty) }

    /// Whether the app's 2 s timer must read the processes with the window closed. A list that cannot be read or written is no reason to put an update off: the
    /// next Steinra reads it at its start as this one did, and one whose rights are broken held every update back for good (T223).
    public func needsReading(at now: Date) -> Bool { isActing || !closed && unsaved && again.isDue(now) }

    /// A list the Steinra before this one left could not be read: it is asked again at each read until it could be written, which reads it first
    /// (`UnreadLists`). Nothing else need ever write one, and the job a dead Steinra had paused stood still for good (T223, F2-1).
    public mutating func listsUnread() { unsaved = true }

    /// One reading of the processes and the rows `WinWork.find` made of it. Returns how many new jobs joined the
    /// order by themselves on this look.
    /// - reading: the laptop's room now (`Gate.room`); nil lets nothing past #1 run (unknown is never room).
    @discardableResult
    public mutating func observe(processes: [WinProcess], work: [WorkItem], readAt: Date, reading: GateReading?) -> Int {
        guard !closed else { return 0 }
        self.processes = processes
        self.work = work
        countPauses(until: readAt)
        followChats()
        if unsaved, again.isDue(readAt) {
            again.tried(readAt)
            save()
        }
        followSlowed()
        followGate()
        let joined = restep(now: readAt, reading: reading)
        forgetGone(readAt: readAt)
        return joined
    }

    /// How long a job has stood paused by Steinra: no work, and no part of "2m so far" (T229, the Mac's T226). Counted from read to read, for every pause and
    /// every wake is read within seconds.
    public func pausedSeconds(_ key: JobKey) -> TimeInterval { pausedFor[key] ?? 0 }

    private mutating func countPauses(until now: Date) {
        if let lastRead {
            for (key, at) in heldAt {
                let stood = max(0, now.timeIntervalSince(max(at, lastRead)))
                pausedFor[key, default: 0] += stood
                // The gate's jobs inside it that stand still with it.
                for step in work where step.key != key && held[key]?.contains(step.key) == true { pausedFor[step.key, default: 0] += stood }
            }
        }
        lastRead = now
        if !pausedFor.isEmpty { pausedFor = pausedFor.filter { living.contains($0.key) } }
    }

    /// The order's look on the last reading (also after a button changed it).
    @discardableResult
    public mutating func restep(now: Date, reading: GateReading?) -> Int {
        guard !closed else { return 0 }
        letTalksGo()
        let work = arrivals
        // One the conductor paused is its own business: it keeps its ten seconds, and calm wakes it.
        let paused = Set(work.map(\.key).filter { conductor.levels[$0] != .paused && isPaused($0) })
        // What a Claude Code session started: its command that joined by itself is not held (`RunOrder.letRun`, T313).
        let sessionJobs = Set(self.work.filter { $0.session != nil }.map(\.key))
        let step = order.step(living: living.subtracting(over), work: work, now: now, reading: reading, others: gateLoading, paused: paused,
                              gamerMode: gamerMode || reading?.gamerMode == true, stuck: gateOrder?.stuck(gateStuck) ?? [], agents: sessionJobs)
        for key in step.ended { release(key) }
        // A job the conductor paused for red stays paused until calm: the order's room rule is not the one to wake it.
        for key in [step.run].compactMap({ $0 }) + step.alsoRun where conductor.levels[key] != .paused { release(key) }
        for key in step.wait {
            guard let own = held[key] else { hold(key, at: now, steps: steps(of: key)); continue }
            // One the gate let run inside it in the very moment it was held.
            let late = steps(of: key).filter { !own.contains($0) }
            if !late.isEmpty { hold(key, at: heldAt[key] ?? now, steps: late) }
        }
        return step.joined.count
    }

    // MARK: - A place in the order for every job (T299, the Mac's T290)

    /// What the gate's jobs are in the order; nil without an order or before the gate's first look.
    private var gateOrder: WinGateOrder? { order.isOn ? gate.map { WinGateOrder(order: order, gate: $0, inside: { inside($0) }) } : nil }

    /// Every process under a job, whatever row it belongs to, the gate's clients too, and what its job object holds.
    private func inside(_ key: JobKey) -> Set<Int32> {
        living.contains(key) ? Set(WinWork.tree(of: key.pid, in: table.index)).union(gateMembers[key.pid] ?? []) : []
    }

    /// The outermost job of the page that this process runs in, or that it is.
    private func around(_ pid: Int32) -> WorkItem? {
        work.filter(\.canBePlaced).map { (row: $0, inside: inside($0.key)) }.filter { $0.row.pid == pid || $0.inside.contains(pid) }.max { $0.inside.count < $1.inside.count }?.row
    }

    /// The gate's jobs that run inside this one: each has a row and buttons of its own, but in his order they stand still with it. One he paused himself keeps his pause.
    private func steps(of key: JobKey) -> [JobKey] {
        let inside = inside(key)
        return work.filter { $0.viaGate && $0.key != key && inside.contains($0.pid) && held[$0.key] == nil && order.position(of: $0.key) == nil }.map(\.key)
    }

    /// The entry of the order a job goes by: itself, or the one it runs inside.
    private func placed(_ key: JobKey) -> JobKey? {
        if order.position(of: key) != nil { return key }
        return order.entries.first { $0.request == nil && inside($0.key).contains(key.pid) }?.key
    }

    /// It stands still in the order until its turn.
    public func isQueued(_ key: JobKey) -> Bool { placed(key).map { !order.isRunning($0) } ?? false }
    /// The job it stands behind in his order and waits for, by name.
    public func waitsFor(_ key: JobKey) -> String? { placed(key).flatMap { order.waitsFor[$0] } }

    /// What Steinra makes stand still or run slowed now, for `steinra status` (T314, the Mac's `WorkControl.holds`); the longest held first.
    public func holds() -> [GateState.Hold] {
        let names = Dictionary(work.map { ($0.key, $0.called) } + order.entries.map { ($0.key, $0.name) }, uniquingKeysWith: { a, _ in a })
        let atGate = Dictionary((gate?.running ?? []).compactMap { j in j.pid.map { ($0, j.name) } }, uniquingKeysWith: { a, _ in a })
        return Set(held.keys).union(slowed.keys).compactMap { key in
            let behind = order.waitsFor[key], stands = held[key] != nil
            return GateState.Hold.why(isPaused: stands, level: conductor.levels[key], forHeat: conductor.isForHeat(key), behind: behind, inOrder: order.position(of: key) != nil,
                                      yields: behindFirst.contains(key)).map {
                GateState.Hold(name: atGate[key.pid] ?? names[key] ?? "a job", pid: key.pid, isPaused: stands, why: $0, since: heldAt[key], behind: behind)  // not words: for the agents
            }
        }.sorted { ($0.since ?? .distantFuture, $0.pid) < ($1.since ?? .distantFuture, $1.pid) }
    }

    /// What holds memory and never asked at the gate, for a job that waits for some (T338, the Mac's `WorkControl.outside`): an emulator, a build or a render started beside the line. A job of the
    /// gate's is known by its job object too, for Git Bash leaves programs without a parent, and the script around one by its `steinra run`. render-run's jobs have their programs' own rows here.
    public func outside() -> [GateState.Outside] {
        let running = gate?.running ?? []
        return GateState.Outside.list(work: work, renders: [], atGate: Set(running.compactMap(\.pid) + running.compactMap(\.client))) { pid in
            Set(WinWork.tree(of: pid, in: table.index)).union(gateMembers[pid] ?? [])
        }
    }

    /// An agent gives up on a job that says nothing for half an hour (bg-guard's limit); its row says so ten minutes before, as on the Mac.
    public static let standsLong: TimeInterval = 1_200
    public func hasStoodLong(_ key: JobKey, now: Date) -> Bool {
        guard isQueued(key), let entry = placed(key), entry == key || held[entry]?.contains(key) == true else { return false }
        return heldAt[entry].map { now.timeIntervalSince($0) >= Self.standsLong } ?? false
    }

    /// What a row of My jobs is in the order; nil for one that gets no place: a chat, the Claude app, an editor he opened. A job inside another one is that one's: it has the place, and
    /// with it what it asks for next.
    public func entry(_ row: JobCards.Row) -> RunOrder.Entry? {
        func entry(of w: WorkItem) -> RunOrder.Entry { RunOrder.Entry(key: w.key, name: w.called, gpu: w.kind == .render && !w.isBetweenRenders) }
        switch row.job {
        case .work(let w): return w.canBePlaced ? entry(of: around(w.pid) ?? w) : nil
        case .waiting(let w, _):
            guard let client = w.client, let p = table.index.byPID[client] else { return nil }
            return around(client).map(entry) ?? RunOrder.Entry(key: JobKey(pid: p.pid, started: p.started), name: w.name, gpu: false, request: w.id)
        // render-run's: the job it is (T306).
        case .render(let r, let step):
            guard let step, step.canBePlaced else { return nil }
            var e = entry(of: around(step.pid) ?? step)
            // By the name its row has.
            if e.key == step.key { e.name = r.state.name }
            return e
        case .starting, .reserved, .heavy: return nil
        }
    }

    /// His press on a job's Order button.
    /// - index: 0 is the first. - before: what the button named before it that the order does not hold yet.
    /// Returns its place, 0 the first; nil when it was not taken (its start is unread, or Steinra closes).
    @discardableResult
    public mutating func place(_ job: RunOrder.Entry, at index: Int, before: [RunOrder.Entry] = [], now: Date, reading: GateReading?) -> Int? {
        guard !closed else { return nil }
        // First by his word: neither slowed for the project he put first nor eased off by the conductor any more.
        if index == 0 { spare(job.key) }
        // As in `add`: one somebody else stopped is on no list the order wakes.
        if job.request == nil, held[job.key] == nil, isPaused(job.key) { wakeForeign(job.key) }
        order.place(job, at: index, before: before, present: orderable.map(\.key))
        guard order.position(of: job.key) != nil else { return nil }
        orderPressed = now
        restep(now: now, reading: reading)
        return order.position(of: job.key)
    }

    /// The gate's jobs with a place in his order, whom each waits for, and when he last changed it, for the gate's look.
    public var gatePlaces: (placed: [String], behind: [String: String], pressed: Date) {
        guard let places = gateOrder?.places else { return ([], [:], .distantPast) }
        return (places.placed, places.behind, orderPressed)
    }

    /// The places, from 1, of the gate's waiting jobs that have one.
    public var linePlaces: [String: Int] { gateOrder?.linePlaces ?? [:] }

    /// A job of the order that waited at the gate and was let run: the order holds its own process from now on.
    private mutating func followGate() {
        for e in order.entries where e.request != nil {
            guard let pid = gate?.running.first(where: { $0.id == e.request })?.pid, let p = table.index.byPID[pid] else { continue }
            let job = JobKey(pid: p.pid, started: p.started)
            order.follow(e.key, as: job)
            if order.position(of: job) == 0 { spare(job) }
        }
    }

    /// An agent he talks to that had joined the order by itself, or that the conductor had eased off, before anybody could tell: awake and at its own speed at once,
    /// and nobody's to hold (the Mac's `letTalksGo`). One he put in the order himself stays managed.
    private mutating func letTalksGo() {
        let talks = Set(work.filter(\.isTalk).map(\.key))
        guard !talks.isEmpty else { return }
        let gone = order.letGo(talks)
        for key in Set(gone).union(talks.intersection(ownerOnly).filter { conductor.levels[$0] != nil }) {
            // Not `spare`, his own word on a job.
            if conductor.giveBack(key) != nil, !behindFirst.contains(key) { unslow(key) }
            release(key)
        }
    }

    /// Every row's job that can join an order, in page order, with its name and whether it is a render.
    var orderable: [(key: JobKey, name: String, gpu: Bool)] {
        work.filter(\.joinsOrder).map { ($0.key, $0.name + ($0.detail.isEmpty ? "" : " · " + $0.detail), $0.kind == .render) }
    }

    /// A command another app or agent started joins and is eased off only once the owner put it in the order (the
    /// Mac's T28 rule, `ActiveWork.autoManaged`).
    var ownerOnly: Set<JobKey> {
        let auto = Set(ActiveWork.autoManaged(work) { order.position(of: $0) != nil }.map(\.key))
        return Set(work.filter(\.joinsOrder).map(\.key)).subtracting(auto)
    }

    var arrivals: [(key: JobKey, name: String, gpu: Bool)] {
        orderable.filter { !ownerOnly.contains($0.key) && (only?($0.key) ?? true) }
    }

    public func isPaused(_ key: JobKey) -> Bool {
        held[key] != nil || processes.contains { $0.pid == key.pid && JobKey(pid: $0.pid, started: $0.started) == key && $0.isHeld }
    }

    public func isSlowed(_ key: JobKey) -> Bool { slowed[key] != nil }

    /// The job's processes: its own and what runs under it, never another row's subtree nor Steinra.
    public func members(of key: JobKey) -> [JobKey] {
        guard living.contains(key) else { return [] }  // a pid a newer process took is not this job
        let byPID = table.index.byPID, never = table.never
        let otherRoots = Set(work.map(\.pid)).subtracting([key.pid])
        var pids = WinWork.tree(of: key.pid, in: table.index, otherRoots: otherRoots, never: never)
        // A gate job's job object holds what its broken chains hide (T123), but not another job inside it: a nested
        // `steinra run` puts its own job in both objects, and that job has its own row. Its broken chains are its own by the same rule: struck
        // out of both jobs, a Blender rendered on under a row that said Paused (T223, F2-2).
        if let inJob = gateMembers[key.pid] {
            let others = otherRoots.reduce(into: Set<Int32>()) { $0.formUnion(WinWork.tree(of: $1, in: table.index, never: never)) }
            let known = Set(pids)
            pids += inJob.filter { gateRoots[$0] == key.pid && !known.contains($0) && !others.contains($0) && !never.contains($0) && byPID[$0] != nil }.sorted()
        }
        return pids.compactMap { byPID[$0].map { JobKey(pid: $0.pid, started: $0.started) } }
    }

    /// What Stop… ends, on the read taken after its questions were answered: the job's tree now, what is left of the tree
    /// read before them (`before`), and what those started meanwhile. Stop's two questions can stay open for minutes; the
    /// tree read before them missed a child started meanwhile, which ran on while the page said the job ended (T192 W2).
    /// A root that ended meanwhile still leaves its living children and theirs here. Parents before children, so ending
    /// the list reversed ends leaves first.
    /// What got a row of its own while the questions stood (a command does after ten seconds) is another job by now: a chat's Stop ended
    /// it with the chat (T229). It is still what is left of a job that has ended itself, never of a chat, whose question says so.
    public func stopMembers(of key: JobKey, before: [JobKey], ofChat: Bool = false) -> [JobKey] {
        var out = members(of: key)
        var seen = Set(out)
        let byPID = table.index.byPID, never = table.never
        let rows = Set(work.map(\.pid)), otherRoots = rows.subtracting([key.pid])
        let others = ofChat || living.contains(key)
            ? otherRoots.reduce(into: Set<Int32>()) { $0.formUnion(WinWork.tree(of: $1, in: table.index, otherRoots: rows.subtracting([$1]), never: never)) } : []
        for old in before where !seen.contains(old) && living.contains(old) && !others.contains(old.pid) {
            for pid in WinWork.tree(of: old.pid, in: table.index, otherRoots: otherRoots, never: never) {
                guard let p = byPID[pid] else { continue }
                let k = JobKey(pid: p.pid, started: p.started)
                if seen.insert(k).inserted { out.append(k) }
            }
        }
        return out
    }

    // MARK: - The owner's buttons

    /// The owner's Pause takes the job out of the order as his Resume does: left in, the order's next look let it run
    /// again (#1 always runs), so the row said "Paused" while it ran (seen on the laptop, 2026-11-28).
    /// Whether the job is held now: false when no process of it was reached (it ended, or Windows refused), so the page
    /// never says "Paused" over a job that runs on (T167).
    @discardableResult
    public mutating func pause(_ key: JobKey, now: Date) -> Bool {
        spare(key)
        order.remove(key)
        if held[key] == nil { hold(key, at: now, pressed: true) }
        return held[key] != nil
    }

    public mutating func resume(_ key: JobKey) {
        spare(key)
        order.remove(key)
        let mine = held[key] != nil
        release(key)
        // Someone else's pause (Resource Monitor, a debugger) is not in `held`: wake the processes themselves.
        if !mine { wakeForeign(key) }
    }

    /// Gamer mode's "Pause all heavy jobs" (T115, the Mac's `WorkControl.pauseAll`): every render and command not paused
    /// already, the gate's jobs included; Claude Code sessions and the Claude app never. Returns how many it paused.
    @discardableResult
    public mutating func pauseAll(now: Date) -> Int {
        var paused = 0
        for item in work where item.kind.joinsOrder {
            if held[item.key] != nil {
                // Waiting in the order or eased off by the conductor: the owner's pause now (the Mac's `pauseAll`, T148).
                spare(item.key)
                order.remove(item.key)
            } else if !isPaused(item.key) {
                pause(item.key, now: now)
                if isPaused(item.key) { paused += 1 }
            }
        }
        return paused
    }

    /// Before Stop… or Force Quit…: out of the order and the conductor's hands, and awake, so a window can answer the
    /// close it is asked.
    public mutating func letGo(_ key: JobKey) {
        spare(key)
        order.remove(key)
        let mine = held[key] != nil
        release(key)
        // Paused by someone else (Resource Monitor, a debugger): woken too, as Resume does, or its window never answers
        // the close (T169).
        if !mine, isPaused(key) { wakeForeign(key) }
    }

    /// Returns the job's place (1 = first), or nil when it cannot join (a session, the Claude app, not listed).
    @discardableResult
    public mutating func add(_ key: JobKey, now: Date, reading: GateReading?) -> Int? {
        guard !closed, let item = work.first(where: { $0.key == key }), item.joinsOrder else { return nil }
        // Stopped by somebody else (Resource Monitor, a debugger): woken first. Windows counts suspensions, so the order's own on top
        // of a foreign one took two wakes and got one: the row said it ran over a job that stood still for good (T205).
        if held[key] == nil, isPaused(key) { wakeForeign(key) }
        order.add(key, name: item.name + (item.detail.isEmpty ? "" : " · " + item.detail), gpu: item.kind == .render,
                  present: orderable.map(\.key))
        restep(now: now, reading: reading)
        return order.position(of: key).map { $0 + 1 }
    }

    public mutating func remove(_ key: JobKey) {
        spare(key)
        order.remove(key)
        release(key)
    }

    public mutating func move(_ key: JobKey, by offset: Int, now: Date, reading: GateReading?) {
        order.move(key, by: offset)
        orderPressed = now
        restep(now: now, reading: reading)
    }

    public mutating func leaveRunning(_ key: JobKey) { order.leaveRunning(key) }

    /// Ends the order and wakes everything Steinra paused or slowed.
    public mutating func resumeAll() {
        order.reset()
        for key in Array(held.keys) { release(key) }
        undoConductor()
    }

    // MARK: - The conductor (the Mac's T30)

    /// One look by the conductor. - on: the owner's switch; off undoes whatever it did. - heat: the hottest sensor in °C,
    /// nil when unread; at `Heat.hotAt` it eases jobs off as red memory does (T116, the Mac's T94). - gameMode: game mode is
    /// on (T115, the Mac's T101): red still eases jobs off, calm undoes nothing until it is off. - isFull: memory is full without strain
    /// (`WinWarnings.isFull`, T286): a job paused last stays so, since its memory asked back is what would strain it again; one only slowed gets its speed back.
    public mutating func conduct(pressure: PressureLevel?, heat: Double? = nil, on: Bool, gameMode: Bool = false, isFull: Bool = false, now: Date) {
        guard !closed else { return }
        guard on else {
            undoConductor()
            return
        }
        let jobs = Conductor.jobs(managed(), work: work, weighs: only == nil, place: { order.position(of: $0) }, isFirst: { yields.own.contains($0) }, isSlowed: { behindFirst.contains($0) })
        let before = conductor
        // Yellow, neither red nor calm: the conductor leaves everything as it is.
        let waits = isFull && pressure == .normal && conductor.steps.last?.to == .paused
        let change = conductor.step(jobs: jobs, pressure: waits ? .warning : pressure, heat: heat, hold: gameMode, now: now)
        // A job the conductor let go of - ended, paused by someone else, spared - does not stay slowed, unless the first project has it so.
        for key in Array(slowed.keys) where conductor.levels[key] == nil && !behindFirst.contains(key) { unslow(key) }
        // One it had paused whose row went away while it still runs is woken, not left frozen.
        for key in conductor.letGo where living.contains(key) { wake(key) }
        switch change {
        // Not written down is no refusal of Windows': the step was never taken, and is asked again at the next look. Taken for one it spared the job from
        // the conductor for its whole life, the next one two seconds later (T223, F2-3).
        case .slow(let key)?:
            if !slow(key) { if unsaved { conductor = before } else { conductor.unreached(key) } }
        case .pause(let key)?:
            if !hold(key, at: now) {
                if unsaved { conductor = before; break }
                conductor.unreached(key)
                if !behindFirst.contains(key) { unslow(key) }
            }
        case .resume(let key)?, .free(let key)?: wake(key)  // a freed job's slowing is undone above: it has no level
        case .unslow(let key)?: if !behindFirst.contains(key) { unslow(key) }
        case nil: break
        }
    }

    /// The jobs Steinra may ease off by itself: renders and commands a terminal or an agent started, and the gate's, which never join the order
    /// (T30). Paused by someone else (the owner, the order's wait, Resource Monitor), a job is not its to touch.
    private func managed() -> [JobKey] {
        let ownerOnly = self.ownerOnly
        var seen = Set<JobKey>()
        return (orderable.map(\.key) + work.filter(\.viaGate).map(\.key)).filter { key in
            (!ownerOnly.contains(key) || conductor.levels[key] != nil) && (only?(key) ?? true) && seen.insert(key).inserted
                && (conductor.levels[key] == .paused || !isPaused(key))
        }
    }

    // MARK: - The project the owner put first (T218, the Mac's T209)

    /// He put a project first, or ended it (nil): the others are given back at once.
    public mutating func putFirst(_ project: FirstProject?) {
        guard !closed, project != first else { return }
        first = project
        // A new press is a new word: what he had resumed, and what Windows had refused, is asked again.
        giveBack(yields.end())
    }

    /// One look, after the gate's: while the first project has work, every other job Steinra may ease off runs slowed, all at once. The
    /// conductor's steps, one in 30 s, are for heat and memory nobody asked for; this he did, so its switch does not end it.
    /// - gateWork: it has a job at the gate that runs, or waits for anything but memory. - gateFolders: the folder each running gate job was asked from, by its process.
    /// Returns whether a job was slowed or given back.
    @discardableResult
    public mutating func yieldToFirst(gateWork: Bool, gateFolders: [Int32: String], now: Date) -> Bool {
        guard !closed, let project = first else { return false }
        guard project.isOn(at: now) else {
            let gave = !behindFirst.isEmpty
            putFirst(nil)
            return gave
        }
        let jobs = managed(), before = behindFirst
        let cpu = Dictionary(work.map { ($0.key, $0.cpuPercent) }, uniquingKeysWith: { a, _ in a })
        // The rule asks about the jobs as they stand now, while it is changed itself.
        var rule = yields
        let step = rule.look(for: project, jobs: jobs, known: orderable.map(\.key), alive: living, gateWork: gateWork, now: now,
                             isOwn: { project.holds(place(of: $0, asked: gateFolders, for: project)) }, cpu: { cpu[$0] ?? nil },
                             isPaused: { isPaused($0) }, isHeld: { conductor.levels[$0] == .paused })
        yields = rule
        giveBack(step.giveBack)
        // One the conductor has eased off already stays so for this too.
        for key in step.slow where !slow(key) {
            // Not written down is no refusal of Windows': asked again at the next look.
            if unsaved { _ = yields.leave(key, stands: false) } else { yields.refuse(key) }
        }
        return behindFirst != before
    }

    /// One the conductor has eased off for heat or memory stays so until its own calm.
    private mutating func giveBack(_ keys: Set<JobKey>) {
        for key in keys where conductor.levels[key] == nil { unslow(key) }
    }

    /// Where a job works (`FirstProject.place`, one rule with the Mac): of a chat in the home folder only the jobs below it counted by their own
    /// folder here, so the first project's own render on another drive ran slowed (T223).
    private func place(of key: JobKey, asked: [Int32: String], for project: FirstProject) -> String? {
        project.place(asked: asked[key.pid], session: chats[key], own: { hands.folder(key.pid) }, personal: personal)
    }

    /// The folder the gate counts a job in: where it was asked from, or of one asked from a temporary folder its chat's (the Mac's T221). A request newer
    /// than the last read is asked of the processes as they are known.
    public mutating func place(of request: GateRequest) -> String {
        guard FirstProject.isNobodys(request.folder) else { return request.folder }
        if let told = chats[request.client] ?? request.child.flatMap({ chats[$0] }) { return told }
        guard let folder = chatFolder(above: request.client.pid, chatFolders()) else { return request.folder }
        chats.note(request.client, folder)
        return folder
    }

    private func chatFolders() -> [Int32: String] {
        Dictionary(work.filter { $0.kind == .claudeSession }.compactMap { s in s.folder.map { (s.pid, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// The folder of the chat a process runs under; nil when none stands above it.
    private func chatFolder(above pid: Int32, _ chats: [Int32: String]) -> String? {
        WinWork.session(above: pid, among: Set(chats.keys), in: processes).flatMap { chats[$0] }
    }

    private mutating func followChats() {
        let folders = chatFolders(), byPID = table.index.byPID
        func key(_ pid: Int32) -> JobKey? { byPID[pid].map { JobKey(pid: $0.pid, started: $0.started) } }
        var found: [JobKey: String] = [:], askers: [JobKey: Int32] = [:]
        for job in work { found[job.key] = job.session.flatMap { folders[$0] } }
        for asked in gateAsked {
            if let client = key(asked.client) { found[client] = chatFolder(above: asked.client, folders) }
            if let job = asked.job.flatMap(key) { askers[job] = asked.client }
        }
        chats.take(found, askers: askers, alive: living)
    }

    // MARK: - Steinra's own life

    /// At quit: nothing Steinra paused or slowed stays so with nobody left to undo it - except, on a back-soon close
    /// (`keepingOwnerPauses`: quit.ps1's install or test copy, back in a moment), the jobs the owner paused himself
    /// (T174, owner 2026-12-19): they stay paused and on held.json, and are returned for the next Steinra to take up.
    @discardableResult
    public mutating func wakeAll(keepingOwnerPauses: Bool = false) -> [KeptPause] {
        let kept = keepingOwnerPauses ? ownerPauses : []
        let keep = Set(kept.map(\.job))
        hands.resume(held.filter { !keep.contains($0.key) }.values.flatMap { $0 })
        hands.unslow(slowed.values.flatMap { $0 })
        // What these started since the last read, up to 2 s ago: nobody is left to give it back later (T205).
        let slow = slowed.merging(unslowed) { a, _ in a }
        if !slow.isEmpty, let now = hands.look() {
            processes = now
            for (key, known) in slow { freeHeirs(of: key, known) }
            hands.unslow(strays(after: ended()).map(\.process))
        }
        held = held.filter { keep.contains($0.key) }
        heldAt = [:]
        (slowed, unslowed, under, terms) = ([:], [:], [:], [:])
        (first, yields) = (nil, FirstYield())
        order.reset()
        _ = conductor.reset()
        save()
        closed = true
        return kept
    }

    public var ownerPauses: [KeptPause] { KeptPause.owners(held: held, order: order, conductor: conductor) }

    /// The owner's pauses a back-soon close left (T174): Steinra's to wake again (his Resume, his Quit, a crash
    /// restart), out of the order as his own Pause leaves them. `now` starts the settling time, so a job something else
    /// woke meanwhile leaves the list at the next read but one.
    public mutating func adopt(_ pauses: [KeptPause], at now: Date) {
        guard !pauses.isEmpty else { return }
        for pause in pauses {
            held[pause.job] = pause.processes
            heldAt[pause.job] = now
        }
        save()
    }

    /// Game mode's end (W1, T192 scan): a process started under one game mode lowered took its below-normal class
    /// (CreateProcess's rule), and the conductor, slowing it meanwhile, recorded that class as its own; game mode's
    /// `raise` skips it while it runs idle, so its give-back left it below-normal for good. A recorded below-normal is
    /// normal again for each process game mode lowered (it lowers only normal ones) or that started while it was on;
    /// one recorded below-normal from before keeps its class.
    public mutating func gameModeEnded(lowered: Set<JobKey>, since: Date) {
        let from = since.timeIntervalSince1970
        func normal(_ list: [SlowedProcess]) -> [SlowedProcess] {
            list.map { slowed in
                guard slowed.priority == WinGameMode.belowNormalPriority,
                      lowered.contains(slowed.key) || slowed.key.started >= from else { return slowed }
                return SlowedProcess(key: slowed.key, priority: WinGameMode.normalPriority)
            }
        }
        let before = slowed
        slowed = slowed.mapValues(normal)
        unslowed = unslowed.mapValues(normal)
        for (key, own) in terms { terms[key]?.priority = normal([SlowedProcess(key: key, priority: own.priority)])[0].priority }
        if slowed != before { save() }
    }

    // MARK: - Inside

    /// The owner acted on the job: the conductor lets go of it, and a slowing it did is undone.
    private mutating func spare(_ key: JobKey) {
        let eased = conductor.spare(key) != nil, behind = yields.leave(key, stands: first != nil)
        if eased || behind { unslow(key) }
    }

    /// The conductor gives a job back. One the run order keeps waiting stays paused, now for the order: woken, it ran
    /// until the order's next look paused it again (T148).
    private mutating func wake(_ key: JobKey) {
        if order.position(of: key) != nil, !order.isRunning(key) { return }
        release(key)
    }

    private mutating func undoConductor() {
        for (key, level) in conductor.reset() where level == .paused { wake(key) }
        // One slowed for the first project is not the conductor's: its switch, off, gave it back at every read and the look slowed it again.
        for key in Array(slowed.keys) where !behindFirst.contains(key) { unslow(key) }
    }

    private mutating func unslow(_ key: JobKey) {
        guard let members = slowed.removeValue(forKey: key) else { return }
        hands.unslow(members)
        unslowed[key] = members
        save()
    }

    /// These and everything under them now: asked of each, since the job's own process may have ended before its helpers.
    private func started(by known: [SlowedProcess]) -> [JobKey] {
        var seen = Set<JobKey>(), out: [JobKey] = []
        // One met under another brings nothing new.
        for one in known where !seen.contains(one.key) {
            for key in members(of: one.key) where seen.insert(key).inserted { out.append(key) }
        }
        return out
    }

    /// A process started by a slowed one is born slow and stays so when its parent is given back (T148, measured on the
    /// Mac): each read adds it to what calm, the owner, quit and a crash give back, with the job's own priority. One that ended leaves the
    /// list, which a build filled with thousands in an evening (T218).
    private mutating func followSlowed() {
        guard !slowed.isEmpty || !unslowed.isEmpty else { return }
        // Before what the slowed processes started is looked for: it is not born slowed, and stood on the list at full speed.
        lendDaemons()
        let alive = living, left = ended()
        var found = false
        for (key, known) in slowed {
            let here = known.filter { alive.contains($0.key) }, listed = self.listed
            // On another job's list already, it stays there.
            let born = started(by: here).filter { !listed.contains($0) }
            slowed[key] = here + born.map { SlowedProcess(key: $0, priority: terms[key]?.priority ?? WinGameMode.normalPriority) }
            if !born.isEmpty { found = true }
        }
        var late: [SlowedProcess] = []
        for stray in strays(after: left) {
            if slowed[stray.job] == nil { late.append(stray.process) } else { slowed[stray.job]?.append(stray.process); found = true }
        }
        // Given back since the last read, and what they started before that; one that is slowed anew meanwhile stays so.
        for (key, known) in unslowed where slowed[key] == nil {
            let own = terms[key]?.priority ?? WinGameMode.normalPriority, listed = self.listed
            let after = started(by: known).filter { !listed.contains($0) }.map { SlowedProcess(key: $0, priority: own) }
            late += after
            freeHeirs(of: key, known + after)
            under[key] = nil
        }
        if !late.isEmpty { hands.unslow(late) }
        unslowed = [:]
        for (key, known) in slowed { freeHeirs(of: key, known) }
        terms = terms.filter { slowed[$0.key] != nil }
        under = under.mapValues { $0.intersection(alive) }
        judged = slowed.isEmpty ? [] : alive
        if found { save() }
    }

    /// A build tool's daemon goes slowed with the job it builds for, and back when that build is over, for the next to ask for it may be the project he put first (T303, the Mac's T286).
    private mutating func lendDaemons() {
        let turns = BuildDaemons.turns(processes, slowed: slowed.mapValues { $0.map(\.key) }) { members(of: $0) }
        guard !turns.back.isEmpty || !turns.slow.isEmpty else { return }
        hands.unslow(slowed.values.flatMap { $0 }.filter { turns.back.contains($0.key) })
        slowed = slowed.mapValues { $0.filter { !turns.back.contains($0.key) } }
        for (key, new) in turns.slow {
            // Written down before it is done, as in `slow`.
            let before = slowed[key] ?? []
            slowed[key] = before + new.map { SlowedProcess(key: $0, priority: WinGameMode.normalPriority) }
            slowed[key] = before + (save() ? hands.slow(new) : [])
        }
        save()
    }

    private var listed: Set<JobKey> { Set(slowed.values.flatMap { $0.map(\.key) }) }

    /// What the slowed processes started that is no member of the job, a gate client's job or a session: born slow, on no list, and not the
    /// conductor's to slow. A `steinra run` from a slowed script rendered at idle priority for its whole life (T205). What another slowed job
    /// started is that one's: given back here, its workers took the processor under a row that said slowed (T218).
    private mutating func freeHeirs(of key: JobKey, _ known: [SlowedProcess]) {
        let listed = self.listed
        let heirs = Self.heirs(of: known, in: table.index, ownPID: ownPID).filter { under[key]?.contains($0.key) != true && !listed.contains($0.key) }
        guard !heirs.isEmpty else { return }
        hands.free(heirs)
        under[key, default: []].formUnion(heirs.map(\.key))
    }

    /// Born slow and without a parent: a program Git Bash starts loses the shell between them at once, so no walk from the slowed job finds it,
    /// and it stayed slow for good (T218). Told by what it is: new since the slowing, idle, its parent gone, at work in the job's folder.
    /// - left: what ended since the last read, with the job it was slowed in: a program it had started by then is that job's wherever it works (T223, F2-5).
    private func strays(after left: [(job: JobKey, parent: JobKey)]) -> [(job: JobKey, process: SlowedProcess)] {
        let listed = self.listed
        let fresh = processes.filter { p in
            let key = JobKey(pid: p.pid, started: p.started)
            return p.pid != ownPID && !judged.contains(key) && Self.isAlone(p, in: table.index) && !listed.contains(key)
        }
        let order = { [table, last] (key: JobKey) in table.order(of: key) ?? last.order(of: key) }
        return Self.strays(fresh, homes: terms.map { ($0.key, $0.value.home) }, parents: left, order: order, hands: hands).map { job, process in
            (job, SlowedProcess(key: process.key, priority: terms[job]?.priority ?? process.priority))
        }
    }

    /// The slowed processes, and those just given back, that ended since the last read, each with its job.
    private func ended() -> [(job: JobKey, parent: JobKey)] {
        slowed.merging(unslowed) { a, _ in a }.flatMap { job, list in list.filter { !living.contains($0.key) }.map { (job: job, parent: $0.key) } }
    }

    /// Where the programs of a slowed job may work that no walk finds: in its chat's project when it runs in there itself, else below its own folder. One
    /// that runs from `b\\tools` builds in `b` too, and those programs stayed slow (T223, F2-5).
    private func home(of key: JobKey) -> [String] {
        let own = hands.folder(key.pid).map(FolderParts.of) ?? []
        guard let chat = chats[key], !own.isEmpty, own.starts(with: FolderParts.of(chat)), !FirstProject.choices([chat], personal: personal).isEmpty else { return own }
        return FolderParts.of(chat)
    }

    private static func isAlone(_ p: WinProcess, in index: WinWork.TreeIndex) -> Bool { index.byPID[p.ppid].map { $0.isYounger(than: p) } ?? true }

    /// - order: Windows' number of a process's start, as `WinProcess.order`; nil where it is not known.
    private static func strays(_ fresh: [WinProcess], homes: [(job: JobKey, home: [String])], parents: [(job: JobKey, parent: JobKey)], order: (JobKey) -> UInt64?,
                               hands: JobHands) -> [(job: JobKey, process: SlowedProcess)] {
        guard !fresh.isEmpty, !homes.isEmpty || !parents.isEmpty else { return [] }
        let known = Dictionary(fresh.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        /// By Windows' numbers where both are known, as `isYounger`: with the clock set back an hour a program is older than the job that started it, was left out
        /// once and stood as looked at from then on (T223).
        func began(_ key: JobKey, after job: JobKey) -> Bool {
            if let mine = known[key.pid]?.order, let its = order(job) { return mine >= its }
            return job.started <= key.started
        }
        return hands.idle(fresh.map { JobKey(pid: $0.pid, started: $0.started) }).compactMap { key in
            if let job = parents.first(where: { $0.parent.pid == known[key.pid]?.ppid && began(key, after: $0.parent) })?.job {
                return (job, SlowedProcess(key: key, priority: WinGameMode.normalPriority))
            }
            guard let folder = hands.folder(key.pid).map(FolderParts.of) else { return nil }
            let job = homes.filter { $0.home.count > 1 && began(key, after: $0.job) && folder.starts(with: $0.home) }.max { $0.home.count < $1.home.count }?.job
            return job.map { ($0, SlowedProcess(key: key, priority: WinGameMode.normalPriority)) }
        }
    }

    /// The same after a crash, whose list does not say when the slowing began: the ones that began after a slowed process, in its folder, and those one had
    /// started before it ended, wherever they work: the way a living Steinra finds them was not this one's too, and they stayed slow for good (T223). Each with
    /// the class of the one it is known by.
    public static func strays(of slowed: [SlowedProcess], in processes: [WinProcess], ownPID: Int32, hands: JobHands) -> [SlowedProcess] {
        let now = Table(processes, ownPID: ownPID), listed = Set(slowed.map(\.key))
        // A list from before he signed in, or before Windows started, names numbers that are strangers' by now.
        let signedIn = processes.compactMap { $0.started?.timeIntervalSince1970 }.min() ?? .infinity
        let homes = slowed.filter { now.living.contains($0.key) }.compactMap { one in hands.folder(one.key.pid).map { (job: one.key, home: FolderParts.of($0)) } }
        let ended = slowed.filter { !now.living.contains($0.key) && $0.key.started >= signedIn }.map { (job: $0.key, parent: $0.key) }
        let own = Dictionary(slowed.map { ($0.key, $0.priority) }, uniquingKeysWith: { a, _ in a })
        return strays(processes.filter { $0.pid != ownPID && isAlone($0, in: now.index) && !listed.contains(JobKey(pid: $0.pid, started: $0.started)) },
                      homes: homes, parents: ended, order: now.order, hands: hands).map { SlowedProcess(key: $1.key, priority: own[$0] ?? $1.priority) }
    }

    /// Everything under these processes but themselves, with the class of the one it descends from.
    public static func heirs(of slowed: [SlowedProcess], in processes: [WinProcess], ownPID: Int32) -> [SlowedProcess] {
        heirs(of: slowed, in: WinWork.TreeIndex(processes), ownPID: ownPID)
    }

    private static func heirs(of slowed: [SlowedProcess], in index: WinWork.TreeIndex, ownPID: Int32) -> [SlowedProcess] {
        var seen = Set(slowed.map(\.key)), out: [SlowedProcess] = []
        for one in slowed {
            guard let p = index.byPID[one.key.pid], JobKey(pid: p.pid, started: p.started) == one.key else { continue }
            for pid in WinWork.tree(of: p.pid, in: index, never: [ownPID]) {
                guard let q = index.byPID[pid] else { continue }
                let key = JobKey(pid: q.pid, started: q.started)
                if seen.insert(key).inserted { out.append(SlowedProcess(key: key, priority: one.priority)) }
            }
        }
        return out
    }

    /// Written down before it is done, as `hold` does. False when no process was reached.
    private mutating func slow(_ key: JobKey) -> Bool {
        // Slowed already: asked again, Windows would name the slow class as the one to give back.
        guard slowed[key] == nil else { return true }
        // A dead Steinra's list may be what cannot be read: it is handed over (`observe`) before a job is on this one. Named by both, the job was not given back,
        // and the slow class the dead one had set stood as its own (T223).
        guard !unsaved else { return false }
        let all = members(of: key), before = (slowed, under, terms, yields)
        // Asked of the lists as they stand before this job joins them: every helper in it had a slowed parent then, one idle by its own choice too (T223, F2-8).
        let bornSlow = listed.union(unslowed.values.flatMap { $0.map(\.key) })
        guard !all.isEmpty else { return false }
        if slowed.isEmpty, unslowed.isEmpty { (judged, there) = (living, living) }
        // On another job's list, a render whose script has a row of its own by now: it moves here with the class it had.
        let taken = takeSlowed(Set(all)), fresh = all.filter { k in !taken.contains { $0.key == k } }
        slowed[key] = taken + fresh.map { SlowedProcess(key: $0, priority: WinGameMode.normalPriority) }
        guard save() else {
            (slowed, under, terms, yields) = before
            return false
        }
        let reached = taken + hands.slow(fresh).map { ownClass($0, bornSlow) }
        slowed[key] = reached.isEmpty ? nil : reached
        if let one = reached.first(where: { $0.key == key }) ?? reached.first {
            terms[key] = (one.priority, home(of: key))
            under[key] = Set(Self.heirs(of: reached, in: table.index, ownPID: ownPID).map(\.key))
        }
        save()
        return slowed[key] != nil
    }

    /// Takes these off every other job's list, as `takeOut` does for a pause; a job with nothing left on its own is slowed no more.
    private mutating func takeSlowed(_ keys: Set<JobKey>) -> [SlowedProcess] {
        var taken: [SlowedProcess] = []
        for (other, list) in slowed where list.contains(where: { keys.contains($0.key) }) {
            taken += list.filter { keys.contains($0.key) }
            let rest = list.filter { !keys.contains($0.key) }
            slowed[other] = rest.isEmpty ? nil : rest
            if rest.isEmpty {
                _ = yields.leave(other, stands: false)
                (under[other], terms[other]) = (nil, nil)
            }
        }
        return taken
    }

    /// Idle and without a parent, or under a job just given back: it has its class from a slowing of Steinra's, not of its own.
    /// - bornSlow: the processes whose children are.
    private func ownClass(_ one: SlowedProcess, _ bornSlow: Set<JobKey>) -> SlowedProcess {
        guard one.priority == WinGameMode.idlePriority, let p = table.index.byPID[one.key.pid], !there.contains(one.key) else { return one }
        let parent = table.index.byPID[p.ppid].map { JobKey(pid: $0.pid, started: $0.started) }
        let fromSlowed = parent.map(bornSlow.contains) ?? false
        return Self.isAlone(p, in: table.index) || fromSlowed ? SlowedProcess(key: one.key, priority: WinGameMode.normalPriority) : one
    }

    /// Someone else's pause, or another row's (a session's, from before this job had a row of its own): these run again, so no list keeps them.
    private mutating func wakeForeign(_ key: JobKey) {
        let all = members(of: key)
        takeOut(Set(all), except: key)
        hands.resume(all)
        save()
    }

    /// Takes these out of every other job's pause; the ones that were in one. A process is on one list only: Resume on a session woke the
    /// build the owner had paused by itself meanwhile (T205).
    @discardableResult
    private mutating func takeOut(_ keys: Set<JobKey>, except key: JobKey) -> [JobKey] {
        var taken: [JobKey] = []
        for (other, list) in held where other != key && list.contains(where: keys.contains) {
            taken += list.filter(keys.contains)
            let rest = list.filter { !keys.contains($0) }
            held[other] = rest.isEmpty ? nil : rest
        }
        return taken
    }

    /// false when no process was reached. Written down first: a Steinra that ended between the pause and the file left the job frozen with
    /// nobody who knew (T205); waking one that was never paused does nothing.
    /// - pressed: the owner's own Pause, done though the list cannot be written. - steps: the gate's jobs inside it that stand still with it.
    @discardableResult
    private mutating func hold(_ key: JobKey, at now: Date, pressed: Bool = false, steps: [JobKey] = []) -> Bool {
        guard !closed else { return false }
        // As in `slow`; his own press tries once, for what the dead one had paused, and goes on.
        if unsaved {
            guard pressed else { return false }
            save()
        }
        let own = held[key] ?? [], before = held
        let all = own + (own.isEmpty ? members(of: key) : []) + steps.flatMap { members(of: $0) }.filter { !own.contains($0) }
        guard !all.isEmpty else { return false }  // gone meanwhile: nothing to wake later
        // Already suspended by Steinra, for this row or another: Windows counts, and one wake must do.
        let taken = own + takeOut(Set(all), except: key), fresh = all.filter { !taken.contains($0) }
        held[key] = all
        guard save() || pressed else {
            held = before
            return false
        }
        let reached = taken + hands.pause(fresh)
        held[key] = reached.isEmpty ? nil : reached
        heldAt[key] = reached.isEmpty ? nil : now
        if reached.count != all.count { save() }
        return !reached.isEmpty
    }

    private mutating func release(_ key: JobKey) {
        heldAt[key] = nil
        guard let members = held.removeValue(forKey: key) else { return }
        hands.resume(members)
        save()
    }

    /// Jobs that ended: nothing left to wake. A job Steinra paused that something else woke (Resource Monitor's Resume,
    /// a debugger) is no longer Steinra's: it leaves the paused list, the conductor and the order, so its row does not say
    /// "paused" while it runs - and its other processes are woken too, or they would stay frozen.
    private mutating func forgetGone(readAt: Date) {
        let alive = living
        for key in Array(held.keys) where !alive.contains(key) { release(key) }
        // A slowed root that ended may leave members running (a `bash -c` root, Blender under it): back to full speed,
        // or they stay in efficiency mode for good and off the saved list a crash restart reads (T164).
        for key in Array(slowed.keys) where !alive.contains(key) { unslow(key) }
        // Woken means no suspension is left on it, not merely "some thread is not waiting Suspended" (T124).
        let running = Set(processes.filter { !$0.isHeld }.map { JobKey(pid: $0.pid, started: $0.started) })
        for key in Array(held.keys) where running.contains(key)
            && (heldAt[key].map { !$0.isWithin(Self.pauseSettles, of: readAt) } ?? false) {
            release(key)
            spare(key)
            if order.position(of: key) != nil { order.remove(key) }
        }
    }

    @discardableResult
    private mutating func save() -> Bool {
        unsaved = !hands.save(held.values.flatMap { $0 }, slowed.values.flatMap { $0 })
        if !unsaved { again = AskAgain() }
        return !unsaved
    }
}
