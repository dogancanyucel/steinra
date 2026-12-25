import Foundation

/// My jobs as cards (T226; owner, 2026-12-23): one for each chat that has work - what it runs, what waits, what it uses in all - then one for a
/// project whose chat is closed, and one for what no chat started. The chats that wait for him are names in one line.
/// Pure: the page hands in what it read, and draws a row again only when that row says something else.
public struct JobCards: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public enum Job: Sendable, Equatable {
            /// A render or a command found in the process list; in the last card the Claude app too.
            case work(WorkItem)
            /// render-run's render, with the gate job inside it when that is the render: one job, one row.
            case render(RenderRun, step: WorkItem?)
            /// In the gate's line.
            case waiting(GateState.Waiting, place: Int)
            /// The gate has just let it run and the process list has not seen it: without a row the job, and often its card, was gone for a read.
            case starting(GateState.Job)
            /// Under heavy-run, with no process of its own in the list.
            case reserved(Reservation)
            /// The heavy job while no row holds it: it waits for memory.
            case heavy(HeavyLock)
        }
        public enum Standing: Sendable, Equatable { case running, waiting, paused }

        public var job: Job
        public var standing: Standing
        /// Who started it, on the card of no chat: "Terminal", "Cursor". nil elsewhere, where the card says it.
        public var from: String?
        /// The render-run script that asked for a job in the line: its Stop is on this row, for Cancel takes one step out and the script asks for its
        /// next (T224).
        public var script: RenderRun?
        /// The job it stands behind in his order and waits for (T290).
        public var after: String?
        /// It has stood still in the order for so long that its agent may give up on it (`WorkControl.standsLong`).
        public var isLong = false
        /// The memory a paused one holds, a render's script with it (T299); 0 while nobody can say, and while it is not paused.
        public var holds: UInt64 = 0

        public var id: String {
            switch job {
            case .work(let w): w.id
            case .render(let r, _): "render \(r.id)"
            case .waiting(let w, _): w.id
            case .starting(let j): j.id
            case .reserved(let r): "reserved \(r.pid)"
            case .heavy(let l): "heavy \(l.pid)"
            }
        }
        /// Oldest first, so a row keeps its place while the numbers move; the line's rows after them, in its order.
        fileprivate var order: (Int, Double, String) {
            switch job {
            case .work(let w): (0, w.started?.timeIntervalSince1970 ?? .infinity, id)
            case .render(let r, _): (0, r.state.start.timeIntervalSince1970, id)
            case .starting(let j): (0, j.grantedAt.timeIntervalSince1970, id)
            case .reserved: (0, .infinity, id)
            case .heavy(let l): (0, l.started?.timeIntervalSince1970 ?? .infinity, id)
            case .waiting(_, let place): (1, Double(place), id)
            }
        }
        /// The Claude app stands on the last card for its buttons; it is no job.
        public var isJob: Bool { if case .work(let w) = job { w.kind != .claudeApp } else { true } }
    }

    public struct Card: Sendable, Equatable, Identifiable {
        public enum ID: Hashable, Sendable { case chat(JobKey), project(String), other }
        public let id: ID
        /// The chat's name, or its project's; "" on the card of no chat.
        public var name: String
        /// The chat itself, for its state and its buttons.
        public var chat: WorkItem?
        /// nil while nobody can say (`SessionActivity.states`), and without a chat.
        public var state: SessionActivity.State?
        public var rows: [Row]
        /// The project "Put first" names; nil where there is none.
        public var project: String?
        public var isFirst: Bool
        /// The chat's own and its jobs' in all; nil while none is known.
        public var cpuPercent: Double?
        public var bytes: UInt64
    }

    public private(set) var cards: [Card] = []
    /// Chats that run nothing and wait for him.
    public private(set) var idle: [String] = []
    /// The projects he can put first that no card offers: an idle chat's, and one he works in from a terminal alone (T224).
    public private(set) var rest: [String] = []
    public private(set) var running = 0, waiting = 0, paused = 0
    /// A chat's or a project's card stands, or a job no chat started: the Claude app alone is no work.
    public var hasWork: Bool { !cards.allSatisfy { $0.id == .other && !$0.rows.contains(where: \.isJob) } }

    /// A job just let run is shown without its process for this long: one that has ended since is gone from the list the same way.
    static let startsWithin: TimeInterval = 10

    /// - waiting: the gate's line, as it is shown. - granted: the jobs it let run.
    /// - uses: what the renders without a row of their own use, by render-run's pid.
    /// - projects: the ones he can put first (`FirstProject.choices`).
    /// - isPaused: stopped now, by anybody. - isQueued: it waits its turn in his run order. - isStopping: he asked it to stop, and it still runs.
    /// - waitsFor: the job it stands behind in that order. - stoodLong: whether it has stood there for long. - places: the place there of a job in the gate's line, by its request.
    /// - inOrder: how many jobs that order holds: the line's others are counted on after them, so no two rows say "#2 waiting".
    public init(work: [WorkItem], states: [Int32: SessionActivity.State] = [:], waiting line: [GateState.Waiting] = [], granted: [GateState.Job] = [],
                renders: [RenderRun] = [], runs: RenderRuns = RenderRuns(), uses: [Int32: ActiveWork.Use] = [:], reservations: [Reservation] = [],
                lock: HeavyLock? = nil, owners: JobOwners = JobOwners(), agents: AgentNames = AgentNames(), projects: [String] = [],
                first: FirstProject? = nil, now: Date, isPaused: (JobKey) -> Bool, isQueued: (JobKey) -> Bool = { _ in false },
                isStopping: (JobKey) -> Bool = { _ in false }, waitsFor: (JobKey) -> String? = { _ in nil }, stoodLong: (JobKey) -> Bool = { _ in false },
                places: [String: Int] = [:], inOrder: Int = 0) {
        let chats = Dictionary(work.filter { $0.kind == .claudeSession }.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var rows: [Card.ID: [Row]] = [:]
        /// - owner: whose it is; nil: no chat's. - from: who started it then.
        /// - key: by which his order knows it.
        func add(_ job: Row.Job, _ standing: Row.Standing, owner: JobOwner?, from: String?, script: RenderRun? = nil, key: JobKey? = nil) {
            let id: Card.ID = owner.map { o in o.chat.flatMap { chats[$0] }.map { .chat($0.key) } ?? .project(o.name) } ?? .other
            let waits = standing == .waiting ? key : nil
            rows[id, default: []].append(Row(job: job, standing: standing, from: id == .other ? from : nil, script: script, after: waits.flatMap(waitsFor), isLong: waits.map(stoodLong) ?? false))
        }
        func standing(_ key: JobKey) -> Row.Standing { isQueued(key) ? .waiting : isPaused(key) ? .paused : .running }

        let atGate = Set(line.compactMap { $0.client.flatMap { runs.clients[$0] } })
        var shown = Set<Int32>(), inLine: [Int32: RenderRun] = [:]
        for r in renders {
            let steps = work.filter { $0.wrapper == r.id }, waits = r.state.atGate || runs.waiting.contains(r.id)
            let step = steps.count == 1 && !runs.isOwn(r.id) ? steps[0] : nil
            shown.insert(r.id)
            if let step { shown.insert(step.pid) }
            // It waits in the gate's line, whose row says why and where.
            if step == nil, waits, atGate.contains(r.id) { inLine[r.id] = r; continue }
            let found = owners.found(r.id)
            add(.render(r, step: step), step.map { standing($0.key) } ?? (waits ? .waiting : found.map { standing($0.key) } ?? .running),
                owner: found?.owner ?? step?.owner, from: found?.name ?? step.flatMap { $0.detail.isEmpty ? nil : $0.detail }, key: step?.key ?? found?.key)
        }
        for w in work where w.kind != .claudeSession && !shown.contains(w.pid) {
            add(.work(w), standing(w.key), owner: w.owner, from: w.detail.isEmpty ? nil : w.detail, key: w.key)
        }
        // Places counted on the rows shown: after a Cancel the next one is #1 at once.
        var last = inOrder
        for w in line {
            let found = w.client.flatMap(owners.found), place = places[w.id] ?? last + 1
            if places[w.id] == nil { last += 1 }
            add(.waiting(w, place: place), .waiting, owner: found.map(\.owner) ?? agents.owner(of: w.folder), from: found?.name,
                script: w.client.flatMap { runs.clients[$0] }.flatMap { inLine[$0] })
        }
        let listed = Set(work.flatMap { [$0.pid] + $0.treePIDs + $0.pipeline }).union(shown)
        var unwritten = work.filter { w in w.viaGate && !granted.contains { $0.pid == w.pid } }.count
        for j in granted where j.grantedAt.isWithin(Self.startsWithin, of: now) && !(j.pid.map(listed.contains) ?? false) {
            // Its row may be there before the gate has its process.
            if j.pid == nil, unwritten > 0 { unwritten -= 1; continue }
            let found = j.client.flatMap(owners.found)
            add(.starting(j), .running, owner: found.map(\.owner) ?? agents.owner(of: j.folder), from: found?.name)
        }
        let alone = ActiveWork.unlisted(reservations, work: work).filter { !shown.contains($0.pid) }
        for r in alone {
            let found = owners.found(r.pid)
            add(.reserved(r), .running, owner: found?.owner, from: found?.name)
        }
        if let lock, !listed.contains(lock.pid), !alone.contains(where: { $0.pid == lock.pid }) {
            let found = owners.found(lock.pid)
            add(.heavy(lock), lock.running ? .running : .waiting, owner: found?.owner, from: found?.name)
        }

        func use(_ row: Row) -> [(cpu: Double?, bytes: UInt64)] {
            switch row.job {
            case .work(let w): [(w.cpuPercent, w.bytes)]
            case .render(let r, let step): (uses[r.id].map { [($0.cpuPercent, $0.bytes)] } ?? []) + (step.map { [($0.cpuPercent, $0.bytes)] } ?? [])
            case .reserved(let r): [(nil, UInt64(max(0, r.usedGB) * Double(1 << 30)))]
            case .waiting, .starting, .heavy: []
            }
        }
        func card(_ id: Card.ID, _ name: String, chat: WorkItem? = nil, project: String?, isFirst: Bool) -> Card {
            var mine = (rows[id] ?? []).sorted { $0.order < $1.order }
            for i in mine.indices where mine[i].standing == .paused { mine[i].holds = use(mine[i]).reduce(0) { $0 + $1.bytes } }
            let used = mine.flatMap(use) + (chat.map { [($0.cpuPercent, $0.bytes)] } ?? [])
            let cpu = used.compactMap(\.cpu)
            return Card(id: id, name: name, chat: chat, state: chat.flatMap { states[$0.pid] }, rows: mine, project: project, isFirst: isFirst,
                        cpuPercent: cpu.isEmpty ? nil : cpu.reduce(0, +), bytes: used.reduce(0) { $0 + $1.bytes })
        }
        for chat in chats.values {
            let id = Card.ID.chat(chat.key), name = chat.detail.isEmpty ? chat.name : chat.detail
            // One he paused stays: its Resume is on its card. One he asked to stop too: its Force quit is.
            if rows[id] == nil, !isPaused(chat.key), !isStopping(chat.key), case .idle? = states[chat.pid] { idle.append(name); continue }
            let project = chat.folder.flatMap { folder in projects.first { FirstProject.holds($0, folder) } }
            cards.append(card(id, name, chat: chat, project: project, isFirst: first?.holds(chat.folder) ?? false))
        }
        for case .project(let name) in rows.keys {
            let project = projects.first { agents.name(of: $0) == name || FolderParts.name($0) == name }
            cards.append(card(.project(name), name, project: project, isFirst: first?.holds(project) ?? false))
        }
        // First the project he put first, then who has jobs, then by name: a card moves when a job begins or ends, never with a number.
        cards.sort { a, b in
            func rank(_ c: Card) -> Int { c.isFirst ? 0 : c.rows.isEmpty ? 2 : 1 }
            let x = (rank(a), a.name.lowercased(), a.chat?.pid ?? 0), y = (rank(b), b.name.lowercased(), b.chat?.pid ?? 0)
            return x < y
        }
        if rows[.other] != nil { cards.append(card(.other, "", project: nil, isFirst: false)) }
        idle.sort { ($0.lowercased(), $0) < ($1.lowercased(), $1) }
        rest = projects.filter { p in first?.folder != p && !cards.contains { $0.project == p } }
        for row in cards.flatMap(\.rows) {
            switch row.standing {
            case .running: running += row.isJob ? 1 : 0
            case .waiting: waiting += 1
            case .paused: paused += 1
            }
        }
        paused += chats.values.filter { isPaused($0.key) }.count
    }

    /// The rows that may stand before a job he gives a place, the first to go first (T290): those of the project he put first, then what runs, the oldest first, then the line. Not one that
    /// stands paused: named there it would run on.
    public var ranked: [Row] {
        cards.flatMap { c in c.rows.filter { $0.standing != .paused }.map { (rank: c.isFirst ? 0 : 1, row: $0) } }
            .sorted { a, b in (a.rank, a.row.order.0, a.row.order.1, a.row.order.2) < (b.rank, b.row.order.0, b.row.order.1, b.row.order.2) }.map(\.row)
    }
}
