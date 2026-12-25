import Foundation
import Testing
@testable import PulseCore

/// T226 (owner, 2026-12-23): My jobs has one card for each chat. The rules of which card a job stands on, which rows are one job, and in which order.
@Suite struct JobCardsTests {
    static let now = Date(timeIntervalSince1970: 1_798_000_000), root = "/Users/o/Desktop/Projects"
    static func ago(_ s: Double) -> Date { now.addingTimeInterval(-s) }

    static func chat(_ pid: Int32, _ name: String, _ folder: String, cpu: Double = 1, mb: UInt64 = 300) -> WorkItem {
        WorkItem(kind: .claudeSession, name: "Claude Code", detail: name, cpuPercent: cpu, bytes: mb << 20, started: ago(9_000), pid: pid, folder: root + "/" + folder)
    }
    static func job(_ pid: Int32, _ name: String, _ owner: JobOwner?, kind: WorkItem.Kind = .command, from: String = "", cpu: Double? = 100, gb: UInt64 = 1,
                    ran: Double = 60, gate: Bool = false, wrapper: Int32? = nil) -> WorkItem {
        WorkItem(kind: kind, name: name, detail: from, cpuPercent: cpu, bytes: gb << 30, started: ago(ran), pid: pid, owner: owner, viaGate: gate, wrapper: wrapper)
    }
    static func render(_ pid: Int32, _ name: String, frames: String = "frames=325\n", started: Double = 1_200, done: Int? = 66, gated: String = "") -> RenderRun {
        RenderRun(state: RenderState(text: "name=\(name)\nengine=blender\npreset=final\n\(frames)pid=\(pid)\nstart=\(now.timeIntervalSince1970 - started)\n\(gated)")!, framesDone: done)
    }
    static func wait(_ id: String, _ client: Int32?, folder: String? = nil) -> GateState.Waiting {
        .init(id: id, name: id, place: 9, wait: .memory(need: 5 << 30, available: 6 << 30, startsAt: 9 << 30), folder: folder.map { root + "/" + $0 }, client: client)
    }
    static func owners(_ all: [(pid: Int32, name: String, owner: JobOwner?)]) -> JobOwners {
        var owners = JobOwners()
        owners.take(all.map { .init(key: JobKey(pid: $0.pid, started: ago(100)), name: $0.name, isAbove: true, owner: $0.owner) })
        return owners
    }
    static func cards(_ work: [WorkItem], states: [Int32: SessionActivity.State] = [:], waiting: [GateState.Waiting] = [], granted: [GateState.Job] = [], renders: [RenderRun] = [],
                      runs: RenderRuns = RenderRuns(), uses: [Int32: ActiveWork.Use] = [:], reservations: [Reservation] = [], lock: HeavyLock? = nil, owners: JobOwners = JobOwners(),
                      agents: AgentNames = AgentNames(), projects: [String] = [], first: String? = nil, paused: Set<Int32> = [], queued: Set<Int32> = [],
                      stopping: Set<Int32> = []) -> JobCards {
        JobCards(work: work, states: states, waiting: waiting, granted: granted, renders: renders, runs: runs, uses: uses, reservations: reservations, lock: lock,
                 owners: owners, agents: agents, projects: projects.map { root + "/" + $0 }, first: first.map { FirstProject(folder: root + "/" + $0, now: now) }, now: now,
                 isPaused: { paused.contains($0.pid) }, isQueued: { queued.contains($0.pid) }, isStopping: { stopping.contains($0.pid) })
    }
    static func names(_ c: JobCards) -> [String] { c.cards.map { $0.id == .other ? "Other" : $0.name } }
    static func rows(_ card: JobCards.Card) -> [String] {
        card.rows.map { row in
            switch row.job {
            case .work(let w): w.name
            case .render(let r, let step): r.state.name + (step.map { "+" + $0.name } ?? "")
            case .waiting(let w, let place): "#\(place) \(w.name)"
            case .starting(let j): "starting \(j.name)"
            case .reserved(let r): "reserved \(r.name)"
            case .heavy(let l): "heavy \(l.name)"
            }
        }
    }

    static let gatherfall = JobOwner(name: "Gatherfall-games", chat: 10), history = JobOwner(name: "dogancanyucelhistory", chat: 11), cairn = JobOwner(name: "Cairn", chat: 12)

    /// The page he was shown and said yes to: four chats, one of them put first, a job of no chat, and the idle ones in a line.
    @Test func thePageHeWasShown() throws {
        let c = Self.cards([Self.chat(11, "dogancanyucelhistory", "youtube-history"), Self.chat(10, "Gatherfall-games", "Steam-games"), Self.chat(12, "Cairn", "cairn"),
                            Self.chat(13, "Noodlewhy", "noodlewhy"), Self.chat(14, "Gnomando", "ios"),
                            Self.job(21, "sinew-suite-2", Self.gatherfall, cpu: 106, gb: 5, ran: 60, gate: true), Self.job(20, "sinew-suite-1", Self.gatherfall, cpu: 108, gb: 5, ran: 120, gate: true),
                            Self.job(30, "test-all", Self.cairn, cpu: 5), Self.job(40, "rsync", nil, from: "Terminal", cpu: 3)],
                           states: [10: .working, 11: .idle(since: Self.ago(9_000)), 12: .working, 13: .idle(since: Self.ago(60)), 14: .idle(since: Self.ago(60))],
                           waiting: [Self.wait("sinew-stills", 50)], renders: [Self.render(60, "ep10_finals4")], uses: [60: .init(cpuPercent: 343, bytes: 8 << 30)],
                           owners: Self.owners([(50, "Claude Code · Gatherfall-games", Self.gatherfall), (60, "dogancanyucelhistory", Self.history)]),
                           projects: ["Steam-games", "cairn", "ios", "noodlewhy", "youtube-history"], first: "Steam-games")
        #expect(Self.names(c) == ["Gatherfall-games", "Cairn", "dogancanyucelhistory", "Other"])
        #expect(c.cards.map(Self.rows) == [["sinew-suite-1", "sinew-suite-2", "#1 sinew-stills"], ["test-all"], ["ep10_finals4"], ["rsync"]])
        #expect(c.idle == ["Gnomando", "Noodlewhy"])
        #expect((c.running, c.waiting, c.paused) == (5, 1, 0))
        #expect(c.cards.map(\.isFirst) == [true, false, false, false])
        #expect(c.cards.map(\.project) == [Self.root + "/Steam-games", Self.root + "/cairn", Self.root + "/youtube-history", nil])
        #expect(c.cards[0].cpuPercent == 215 && c.cards[0].bytes == 10 << 30 + 300 << 20, "the chat's own and its jobs'")
        #expect(c.cards[2].cpuPercent == 344 && c.cards[2].state == .idle(since: Self.ago(9_000)), "its render works, the chat waits for him")
        #expect(c.cards[3].rows.first?.from == "Terminal" && c.cards[0].rows.allSatisfy { $0.from == nil })
    }

    /// T221's fault in a new place: by its name alone a job of the project "noodlewhy" would stand on the card of a chat of that name that works elsewhere.
    @Test func aJobStandsOnItsOwnChatsCardNotOnOneOfTheSameName() {
        let c = Self.cards([Self.chat(10, "noodlewhy", "other"), Self.job(20, "left", JobOwner(name: "noodlewhy")), Self.job(21, "own", JobOwner(name: "noodlewhy", chat: 10))])
        #expect(c.cards.map(\.id) == [.project("noodlewhy"), .chat(JobKey(pid: 10, started: Self.ago(9_000)))])
        #expect(c.cards.map(Self.rows) == [["left"], ["own"]])
    }

    /// Its chat closed: the job keeps a card with that name, and the button of the project it lies in while there is one.
    @Test func aJobWhoseChatIsGoneHasItsProjectsCard() throws {
        let agents = AgentNames(sessions: [], folders: [Self.root + "/youtube-history"], root: Self.root, home: "/Users/o")
        let c = Self.cards([Self.job(20, "eye_final", JobOwner(name: "youtube-history"), kind: .render), Self.job(21, "x", JobOwner(name: "Noodlewhy", chat: 77))],
                           agents: agents, projects: ["youtube-history"], first: "youtube-history")
        #expect(Self.names(c) == ["youtube-history", "Noodlewhy"])
        #expect(c.cards.map(\.project) == [Self.root + "/youtube-history", nil] && c.cards.map(\.isFirst) == [true, false] && c.cards.allSatisfy { $0.chat == nil && $0.state == nil })
    }

    /// 2026-12-22: a render-run card and the gate job it waits for stood on the page as two jobs.
    @Test func aRenderAndItsStepAtTheGateAreOneRow() {
        let step = Self.job(31, "eye_final", Self.history, kind: .render, cpu: 500, gb: 6, gate: true, wrapper: 60), chat = Self.chat(11, "dogancanyucelhistory", "youtube-history")
        let owners = Self.owners([(60, "dogancanyucelhistory", Self.history), (50, "dogancanyucelhistory", Self.history)])
        let one = Self.cards([chat, step], renders: [Self.render(60, "ep10")], runs: RenderRuns(inGateJob: [60]), owners: owners)
        #expect(one.cards.map(Self.rows) == [["ep10+eye_final"]] && one.running == 1 && one.cards[0].cpuPercent == 501)
        #expect(Self.cards([chat, step], renders: [Self.render(60, "ep10")], runs: RenderRuns(inGateJob: [60]), owners: owners, paused: [31]).paused == 1, "paused where its Pause is")
        // Two steps side by side, or one beside a render of the script's own: each has its buttons.
        let two = Self.cards([chat, step, Self.job(32, "b", Self.history, gate: true, wrapper: 60)], renders: [Self.render(60, "ep10")], runs: RenderRuns(inGateJob: [60]), owners: owners)
        #expect(Self.rows(two.cards[0]).count == 3)
        let beside = Self.cards([chat, step], renders: [Self.render(60, "ep10")], owners: owners)
        #expect(Self.rows(beside.cards[0]).count == 2)
        // It waits in the gate's line: that row says why and where. One that waits for another render has its own.
        let waits = Self.cards([chat], waiting: [Self.wait("eye_final", 50)], renders: [Self.render(60, "ep10")], runs: RenderRuns(waiting: [60], clients: [50: 60]), owners: owners)
        #expect(waits.cards.map(Self.rows) == [["#1 eye_final"]] && waits.waiting == 1 && waits.running == 0)
        // T224: Cancel takes this step out, and the script asks for its next: its Stop is on the same row.
        #expect(waits.cards[0].rows[0].script?.state.name == "ep10")
        #expect(Self.cards([chat], waiting: [Self.wait("other", 51)], renders: [Self.render(60, "ep10")], runs: RenderRuns(clients: [51: 60]), owners: owners).cards[0].rows.allSatisfy { $0.script == nil },
                "it renders beside its step: its own row has the Stop")
        let other = Self.cards([chat], renders: [Self.render(60, "ep10")], runs: RenderRuns(waiting: [60]), owners: owners)
        #expect(other.cards.map(Self.rows) == [["ep10"]] && other.waiting == 1)
    }

    /// T28, T143, T148: what one job is seen as - a reservation, a gate job, a command - is one row, and the tiles count the rows.
    @Test func whatIsSeenTwiceIsOneRow() {
        var tree = Self.job(302, "nw-export", Self.cairn, gate: true)
        tree.treePIDs = [302, 303, 304]
        var pipe = Self.job(320, "train", Self.cairn)
        pipe.pipeline = [321]
        func reserved(_ pid: Int32) -> Reservation { Reservation(json: ["pid": Int(pid), "name": "r\(pid)", "need_gb": 8, "used_gb": 2])! }
        func gate(_ pid: Int32?, ago: Double = 2) -> GateState.Job { .init(id: "g\(pid ?? 0)", name: "g", pid: pid, gpu: false, needRAM: 1, grantedAt: Self.ago(ago), paused: false, client: 12_000) }
        let lock = HeavyLock(json: ["pid": 303, "name": "nw-export", "need_gb": 24, "phase": "running"])
        let owners = Self.owners([(12_000, "x", Self.cairn), (500, "x", Self.cairn), (501, "x", Self.cairn)])
        let c = Self.cards([Self.chat(12, "Cairn", "cairn"), tree, pipe], granted: [gate(302)], reservations: [reserved(303), reserved(321)], lock: lock, owners: owners)
        #expect(c.cards.map(Self.rows) == [["nw-export", "train"]] && c.running == 2)
        // One with no process in the list yet: heavy-run's own, and the heavy job that waits for memory.
        let waiting = HeavyLock(json: ["pid": 501, "name": "trellis", "need_gb": 24, "phase": "waiting", "since": "03:10"])
        let alone = Self.cards([Self.chat(12, "Cairn", "cairn")], reservations: [reserved(500)], lock: waiting, owners: owners)
        #expect(alone.cards.map(Self.rows) == [["heavy trellis", "reserved r500"]])
        #expect((alone.running, alone.waiting) == (1, 1) && alone.cards[0].bytes == 2 << 30 + 300 << 20)
        // Just let run: it has left the line and the list has not seen it. Without a row its card went and came back.
        #expect(Self.cards([], granted: [gate(nil)], owners: owners).cards.map(Self.rows) == [["starting g"]])
        #expect(Self.cards([], granted: [gate(700, ago: 30)], owners: owners).cards.isEmpty, "one that has ended since is no row")
        #expect(Self.cards([tree], granted: [gate(nil)], owners: owners).cards.map(Self.rows) == [["nw-export"]], "its row is there before the gate has its process")
    }

    /// T145b: nothing jumps while numbers move; a card's place is its name's, a row's the time it began.
    @Test func neitherCardsNorRowsMoveWithTheirNumbers() {
        func page(_ a: Double, _ b: Double) -> JobCards {
            Self.cards([Self.chat(10, "b", "b", cpu: a), Self.chat(11, "A", "a", cpu: b), Self.chat(12, "c", "c"), Self.job(20, "old", JobOwner(name: "b", chat: 10), cpu: a, ran: 500),
                        Self.job(21, "new", JobOwner(name: "b", chat: 10), cpu: b, ran: 50), Self.job(22, "x", JobOwner(name: "A", chat: 11), cpu: b)], states: [12: .working])
        }
        let c = page(5, 700)
        #expect(Self.names(c) == ["A", "b", "c"] && Self.rows(c.cards[1]) == ["old", "new"])
        #expect(Self.names(page(700, 5)) == Self.names(c) && page(700, 5).cards.map(Self.rows) == c.cards.map(Self.rows))
        #expect(page(5, 700) == c, "read again with nothing changed, it is equal: no card is drawn")
    }

    @Test func aChatWithNoJobHasACardWhileItWorksOrStandsPausedOrNobodyKnows() {
        let chats = [Self.chat(10, "works", "a"), Self.chat(11, "idle", "b"), Self.chat(12, "unknown", "c"), Self.chat(13, "paused", "d")]
        let c = Self.cards(chats, states: [10: .working, 11: .idle(since: Self.now), 13: .idle(since: Self.now)], paused: [13])
        #expect(Self.names(c) == ["paused", "unknown", "works"] && c.idle == ["idle"] && c.paused == 1 && c.running == 0)
    }

    /// T224: asked to stop and quiet by then, a chat lost its card, and Force quit with it, while the sentence above still offered it.
    @Test func aChatHeAskedToStopKeepsItsCard() {
        let chat = Self.chat(11, "Cairn", "cairn"), idle: [Int32: SessionActivity.State] = [11: .idle(since: Self.now)]
        #expect(Self.names(Self.cards([chat], states: idle, stopping: [11])) == ["Cairn"] && Self.cards([chat], states: idle).cards.isEmpty)
    }

    /// T224: somebody with jobs in a Terminal tab alone could put no project first, nor could anyone the project of a chat that waits.
    @Test func everyProjectCanBePutFirst() {
        let c = Self.cards([Self.chat(11, "Cairn", "cairn"), Self.chat(12, "Film", "film"), Self.job(20, "x", JobOwner(name: "Cairn", chat: 11)), Self.job(21, "y", nil, from: "Terminal")],
                           states: [11: .working, 12: .idle(since: Self.now)], projects: ["cairn", "film", "site"])
        #expect(c.cards.compactMap(\.project) == [Self.root + "/cairn"] && c.rest == [Self.root + "/film", Self.root + "/site"])
        #expect(Self.cards([], projects: ["film", "site"], first: "film").rest == [Self.root + "/site"], "the one that is first has its band")
    }

    /// The Claude app has its buttons on the last card and is no job; a waiting job nobody can name by its process is told by its folder.
    @Test func whatBelongsToNoChatStandsLast() {
        let app = WorkItem(kind: .claudeApp, name: "Claude", detail: "", cpuPercent: 4, bytes: 1 << 30, started: Self.ago(9), pid: 90)
        let agents = AgentNames(sessions: [.init(folder: Self.root + "/noodlewhy", name: "Noodlewhy", pid: 13)], root: Self.root, home: "/Users/o")
        let c = Self.cards([app, Self.chat(13, "Noodlewhy", "noodlewhy")], states: [13: .idle(since: Self.now)], waiting: [Self.wait("a", nil, folder: "noodlewhy/tools"), Self.wait("b", 50), Self.wait("c", nil)],
                           owners: Self.owners([(50, "Terminal", nil)]), agents: agents)
        #expect(Self.names(c) == ["Noodlewhy", "Other"] && c.cards.map(Self.rows) == [["#1 a"], ["Claude", "#2 b", "#3 c"]])
        #expect((c.running, c.waiting) == (0, 3) && c.cards[1].rows.map(\.from) == [nil, "Terminal", nil])
        #expect(Self.cards([app]).cards.count == 1 && Self.cards([]).cards.isEmpty)
    }

    @Test func aJobInHisOrderWaitsItsTurnAndAPausedOneStands() {
        let work = [Self.chat(12, "Cairn", "cairn"), Self.job(20, "a", Self.cairn), Self.job(21, "b", Self.cairn), Self.job(22, "c", Self.cairn)]
        let c = Self.cards(work, paused: [21, 22], queued: [22])
        #expect(c.cards[0].rows.map(\.standing) == [.running, .paused, .waiting] && (c.running, c.waiting, c.paused) == (1, 1, 1))
    }

    /// T229: "Nothing is running" stands beside the Claude app's own row, and beside no other.
    /// T299: what a paused job keeps taken, the programs of its script with it. A running one says its size as before.
    @Test func aPausedRowKnowsWhatItHolds() throws {
        func row(_ paused: Set<Int32>) throws -> JobCards.Row {
            try #require(Self.cards([Self.chat(11, "history", "youtube-history"), Self.job(61, "ffmpeg", Self.history, kind: .render, gb: 3, gate: true, wrapper: 60)],
                                    renders: [Self.render(60, "ep10")], runs: RenderRuns(inGateJob: [60]), uses: [60: .init(cpuPercent: 3, bytes: 2 << 30)],
                                    owners: Self.owners([(60, "history", Self.history)]), paused: paused).cards.flatMap(\.rows).first)
        }
        #expect(try row([61]).standing == .paused && row([61]).holds == 5 << 30)
        #expect(try row([]).standing == .running && row([]).holds == 0)
        let alone = Self.cards([Self.chat(10, "g", "g"), Self.job(20, "suite", Self.gatherfall, gb: 5)], paused: [20]).cards.flatMap(\.rows)
        #expect(alone.map(\.holds) == [5 << 30])
    }

    @Test func theClaudeAppAloneIsNoWork() {
        let app = Self.job(9, "Claude", nil, kind: .claudeApp)
        #expect(!Self.cards([]).hasWork && !Self.cards([app]).hasWork)
        #expect(Self.cards([app, Self.job(20, "rsync", nil)]).hasWork)
        #expect(Self.cards([app, Self.chat(1, "a", "a")]).hasWork)
    }
}
