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
    /// - alive: whether the job itself still runs; what an ended job left paused under it is woken.
    public static func recovery(held: [JobKey], kept: [KeptPause],
                                alive: (JobKey) -> Bool = { _ in true }) -> (wake: [JobKey], adopt: [KeptPause]) {
        let listed = Set(held)
        let adopt = kept.filter { !$0.processes.isEmpty && ($0.processes + ($0.shells ?? [])).allSatisfy(listed.contains) && alive($0.job) }
        var seen = Set(adopt.flatMap { $0.processes + ($0.shells ?? []) })
        return ((held + kept.flatMap { $0.processes + ($0.shells ?? []).reversed() }).filter { seen.insert($0).inserted }, adopt)
    }
}

/// What My jobs on Windows does to processes: Windows' own calls in the app (`WorkProbe`), fakes in the tests. Every
/// call checks each key's start time first, so a pid Windows gave to another program is never reached.
public struct JobHands {
    /// Suspends each process; returns the ones suspended.
    public var pause: ([JobKey]) -> [JobKey]
    public var resume: ([JobKey]) -> Void
    /// Efficiency mode on; returns the ones reached, with what to give back.
    public var slow: ([JobKey]) -> [SlowedProcess]
    public var unslow: ([SlowedProcess]) -> Void
    /// Every change to what Steinra paused or slowed: a crash leaves a list the next launch undoes.
    public var save: (_ held: [JobKey], _ slowed: [SlowedProcess]) -> Void

    public init(pause: @escaping ([JobKey]) -> [JobKey], resume: @escaping ([JobKey]) -> Void,
                slow: @escaping ([JobKey]) -> [SlowedProcess], unslow: @escaping ([SlowedProcess]) -> Void,
                save: @escaping ([JobKey], [SlowedProcess]) -> Void) {
        self.pause = pause; self.resume = resume; self.slow = slow; self.unslow = unslow; self.save = save
    }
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
    public private(set) var processes: [WinProcess] = []
    public private(set) var order = RunOrder()
    public private(set) var conductor = Conductor()
    /// Jobs Steinra paused (the owner's Pause, the order's wait, the conductor) -> the processes it suspended.
    public private(set) var held: [JobKey: [JobKey]] = [:]
    /// Jobs the conductor slowed -> the processes it put in efficiency mode.
    public private(set) var slowed: [JobKey: [SlowedProcess]] = [:]
    /// Jobs given back since the last read -> their priority class: what they started after the read before is given
    /// back by the next one.
    private var unslowed: [JobKey: [SlowedProcess]] = [:]
    private var heldAt: [JobKey: Date] = [:]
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
    public var gateMembers: [Int32: Set<Int32>] = [:]
    private let ownPID: Int32
    private let hands: JobHands

    public init(ownPID: Int32, hands: JobHands) {
        self.ownPID = ownPID
        self.hands = hands
    }

    // MARK: - Reading

    public var living: Set<JobKey> { Set(processes.map { JobKey(pid: $0.pid, started: $0.started) }) }

    /// One reading of the processes and the rows `WinWork.find` made of it. Returns how many new jobs joined the
    /// order by themselves on this look.
    /// - reading: the laptop's room now (`Gate.room`); nil lets nothing past #1 run (unknown is never room).
    @discardableResult
    public mutating func observe(processes: [WinProcess], work: [WorkItem], readAt: Date, reading: GateReading?) -> Int {
        self.processes = processes
        self.work = work
        followSlowed()
        let joined = restep(now: readAt, reading: reading)
        forgetGone(readAt: readAt)
        return joined
    }

    /// The order's look on the last reading (also after a button changed it).
    @discardableResult
    public mutating func restep(now: Date, reading: GateReading?) -> Int {
        let work = arrivals
        // One the conductor paused is its own business: it keeps its ten seconds, and calm wakes it.
        let paused = Set(work.map(\.key).filter { conductor.levels[$0] != .paused && isPaused($0) })
        let step = order.step(living: living, work: work, now: now, reading: reading, others: gateLoading, paused: paused,
                              gamerMode: gamerMode || reading?.gamerMode == true)
        for key in step.ended { release(key) }
        // A job the conductor paused for red stays paused until calm: the order's room rule is not the one to wake it.
        for key in [step.run].compactMap({ $0 }) + step.alsoRun where conductor.levels[key] != .paused { release(key) }
        for key in step.wait where held[key] == nil { hold(key, at: now) }
        return step.joined.count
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
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let otherRoots = Set(work.map(\.pid)).subtracting([key.pid])
        // A gate client waiting for its grant is never paused with the session above it: it would freeze when the grant
        // came, and the gate would keep its memory for nothing (the Mac's `ActiveWork.isRelay`).
        let relays = processes.filter { WinWork.isRelay($0.path) }.map(\.pid)
        let never = Set(relays + [ownPID])
        var pids = WinWork.tree(of: key.pid, in: processes, otherRoots: otherRoots, never: never)
        // A gate job's job object holds what its broken chains hide (T123), but not another job inside it: a nested
        // `steinra run` puts its own job in both objects, and that job has its own row.
        if let inJob = gateMembers[key.pid] {
            let others = otherRoots.reduce(into: Set<Int32>()) { set, root in
                set.formUnion(gateMembers[root] ?? [])
                set.formUnion(WinWork.tree(of: root, in: processes, never: never))
            }
            let known = Set(pids)
            pids += inJob.filter { !known.contains($0) && !others.contains($0) && !never.contains($0) && byPID[$0] != nil }.sorted()
        }
        return pids.compactMap { byPID[$0].map { JobKey(pid: $0.pid, started: $0.started) } }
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
        if held[key] == nil { hold(key, at: now) }
        return held[key] != nil
    }

    public mutating func resume(_ key: JobKey) {
        spare(key)
        order.remove(key)
        let mine = held[key] != nil
        release(key)
        // Someone else's pause (Resource Monitor, a debugger) is not in `held`: wake the processes themselves.
        if !mine { hands.resume(members(of: key)) }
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
        if !mine, isPaused(key) { hands.resume(members(of: key)) }
    }

    /// Returns the job's place (1 = first), or nil when it cannot join (a session, the Claude app, not listed).
    @discardableResult
    public mutating func add(_ key: JobKey, now: Date, reading: GateReading?) -> Int? {
        guard let item = work.first(where: { $0.key == key }), item.joinsOrder else { return nil }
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
    /// on (T115, the Mac's T101): red still eases jobs off, calm undoes nothing until it is off.
    public mutating func conduct(pressure: PressureLevel?, heat: Double? = nil, on: Bool, gameMode: Bool = false, now: Date) {
        guard on else {
            undoConductor()
            return
        }
        let ownerOnly = self.ownerOnly
        var seen = Set<JobKey>()
        // The gate's jobs too: they never join the order, but under red memory they are eased off like any other (T30).
        let gateJobs = work.filter(\.viaGate).map(\.key)
        let candidates = (orderable.map(\.key) + gateJobs).filter { key in
            // Paused by someone else (the owner, the order's wait, Resource Monitor) is not the conductor's to touch.
            (!ownerOnly.contains(key) || conductor.levels[key] != nil) && (only?(key) ?? true) && seen.insert(key).inserted
                && (conductor.levels[key] == .paused || !isPaused(key))
        }
        let cpu = Dictionary(work.map { ($0.key, $0.cpuPercent) }, uniquingKeysWith: { a, _ in a })
        let change = conductor.step(jobs: candidates.map { Conductor.Job(key: $0, place: order.position(of: $0), cpu: cpu[$0] ?? nil) },
                                    pressure: pressure, heat: heat, hold: gameMode, now: now)
        // A job the conductor let go of - ended, paused by someone else, spared - does not stay slowed.
        for key in Array(slowed.keys) where conductor.levels[key] == nil { unslow(key) }
        // One it had paused whose row went away while it still runs is woken, not left frozen.
        for key in conductor.letGo where living.contains(key) { wake(key) }
        switch change {
        case .slow(let key)?:
            let reached = hands.slow(members(of: key))
            if reached.isEmpty { conductor.unreached(key) } else { slowed[key] = reached; save() }
        case .pause(let key)?:
            if !hold(key, at: now) { conductor.unreached(key); unslow(key) }
        case .resume(let key)?, .free(let key)?: wake(key)  // a freed job's slowing is undone above: it has no level
        case .unslow(let key)?: unslow(key)
        case nil: break
        }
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
        held = held.filter { keep.contains($0.key) }
        heldAt = [:]
        slowed = [:]
        order.reset()
        _ = conductor.reset()
        save()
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

    // MARK: - Inside

    /// The owner acted on the job: the conductor lets go of it, and a slowing it did is undone.
    private mutating func spare(_ key: JobKey) {
        if conductor.spare(key) != nil { unslow(key) }
    }

    /// The conductor gives a job back. One the run order keeps waiting stays paused, now for the order: woken, it ran
    /// until the order's next look paused it again (T148).
    private mutating func wake(_ key: JobKey) {
        if order.position(of: key) != nil, !order.isRunning(key) { return }
        release(key)
    }

    private mutating func undoConductor() {
        for (key, level) in conductor.reset() where level == .paused { wake(key) }
        for key in Array(slowed.keys) { unslow(key) }
    }

    private mutating func unslow(_ key: JobKey) {
        guard let members = slowed.removeValue(forKey: key) else { return }
        hands.unslow(members)
        unslowed[key] = members
        save()
    }

    /// These and everything under them now: asked of each, since the job's own process may have ended before its helpers.
    private func started(by known: [SlowedProcess]) -> [JobKey] {
        var seen = Set<JobKey>()
        return known.flatMap { members(of: $0.key) }.filter { seen.insert($0).inserted }
    }

    /// A process started by a slowed one is born slow and stays so when its parent is given back (T148, measured on the
    /// Mac): each read adds it to what calm, the owner, quit and a crash give back, with the job's own priority.
    private mutating func followSlowed() {
        for (key, known) in unslowed where slowed[key] == nil {
            guard let priority = known.first?.priority else { continue }
            let late = started(by: known).map { SlowedProcess(key: $0, priority: priority) }
            if !late.isEmpty { hands.unslow(late) }
        }
        unslowed = [:]
        var found = false
        for (key, known) in slowed {
            let seen = Set(known.map(\.key)), born = started(by: known).filter { !seen.contains($0) }
            guard !born.isEmpty, let priority = known.first?.priority else { continue }
            slowed[key] = known + born.map { SlowedProcess(key: $0, priority: priority) }
            found = true
        }
        if found { save() }
    }

    /// false when no process was reached.
    @discardableResult
    private mutating func hold(_ key: JobKey, at now: Date) -> Bool {
        let paused = hands.pause(members(of: key))
        guard !paused.isEmpty else { return false }  // gone meanwhile: nothing to wake later
        held[key] = paused
        heldAt[key] = now
        save()
        return true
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

    private func save() { hands.save(held.values.flatMap { $0 }, slowed.values.flatMap { $0 }) }
}
