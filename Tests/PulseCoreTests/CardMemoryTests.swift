import Foundation
import Testing
@testable import PulseCore

/// T357: on 2026-12-28 two jobs that the gate had let stand side by side wanted more of the graphics card's own memory than there is, and Windows ended in a blue screen.
@Suite struct CardMemoryTests {
    typealias F = GateForecastTests
    static let mb: UInt64 = 1 << 20, total: UInt64 = 3_962

    /// The laptop's card. - free: in MB; nil for a machine without one.
    static func reading(free: UInt64?, ram: UInt64 = 24, gpu: Double = 24, cpu: Double = 20) -> GateReading {
        var r = F.reading(free: ram, cpu: cpu, gpu: gpu)
        r.card = free.map { CardMemory(total: total * mb, free: $0 * mb) }
        return r
    }
    static func ask(_ id: String, card: UInt64?, gpu: Bool = true, at offset: TimeInterval = 0, inside: String? = nil) -> GateRequest {
        var r = F.request(id, need: 4, at: offset, gpu: gpu, inside: inside)
        r.needCard = card.map { $0 * mb }
        return r
    }
    static func runs(_ id: String, now: UInt64, most: UInt64? = nil, expected: UInt64? = nil, gpu: Bool = true, for age: TimeInterval = 900, paused: Bool = false) -> Gate.Running {
        var r = F.running(id, need: 4, for: age, gpu: gpu, paused: paused)
        r.card = CardMemory.Use(now: now * mb, most: (most ?? now) * mb, expected: expected.map { $0 * mb })
        return r
    }
    static func why(_ waiting: GateRequest, _ running: [Gate.Running], _ reading: GateReading) -> GateWait? {
        Gate.reasons(waiting: [waiting], running: running, reading: reading, now: F.t0)[waiting.id]
    }
    static func short(_ need: UInt64, _ free: UInt64) -> GateWait { .card(need: need * mb, free: free * mb) }

    /// The morning itself: 5.1 GB of memory free, the GPU at 24 %, and of the card's 3,962 MB two windows and the desktop had left 1,802 to a game that takes 3,463.
    @Test func twoJobsTheCardHasNotRoomForStartOneAfterTheOther() {
        let windows = [Self.runs("gnomando-first", now: 1_800)]
        #expect(Self.why(Self.ask("cvar-ab", card: 3_463), windows, Self.reading(free: 1_802)) == Self.short(3_463, 1_802))
        #expect(Self.why(Self.ask("cvar-ab", card: 3_463), windows, Self.reading(free: nil)) == nil, "what let it in: nobody looked at the card, as on a Mac to this day")
        #expect(Self.why(Self.ask("clip", card: 1_443), windows, Self.reading(free: 1_802)) == nil, "a film's picture fits beside the windows, and did that night")
        #expect(Self.why(Self.ask("fits", card: 1_802), windows, Self.reading(free: 1_802)) == nil && Self.why(Self.ask("over", card: 1_803), windows, Self.reading(free: 1_802)) != nil)
        // The other way round: the game was there first.
        #expect(Self.why(Self.ask("gnomando-first", card: 1_800), [Self.runs("cvar-ab", now: 3_463)], Self.reading(free: 400)) == Self.short(1_800, 400))
    }

    /// The owner's own programs leave little of a small card: a job held for them would wait for good.
    @Test func nobodyWaitsWhereNoJobsEndMakesRoom() {
        let game = Self.ask("game", card: 3_463)
        #expect(Self.why(game, [], Self.reading(free: 500)) == nil)
        #expect(Self.why(game, [Self.runs("suite", now: 0, gpu: false)], Self.reading(free: 500)) == nil, "a compile is not on the card")
        #expect(Self.why(game, [Self.runs("console", now: 60, gpu: false)], Self.reading(free: 500)) == nil, "nor is a plain window")
        #expect(Self.why(game, [Self.runs("film", now: 1_443, paused: true)], Self.reading(free: 500)) == Self.short(3_463, 500), "a paused one gives nothing back")
        #expect(Self.why(Self.ask("tool", card: 60), [Self.runs("film", now: 3_800)], Self.reading(free: 10)) == nil && Self.why(Self.ask("suite", card: nil), [Self.runs("film", now: 3_800)], Self.reading(free: 10)) == nil,
                "and who takes nothing of it waits for nobody there")
    }

    /// The game of that morning opened its second window after minutes: the first one's memory is not all it takes.
    @Test func whatOneOnTheCardStillTakesIsKeptForIt() {
        let one = [Self.runs("gnomando-first", now: 900, expected: 1_800)], free = Self.reading(free: 2_700)
        #expect(Self.why(Self.ask("a", card: 1_900), one, free) == Self.short(1_900, 1_800) && Self.why(Self.ask("b", card: 1_700), one, free) == nil)
        #expect(Self.why(Self.ask("a", card: 1_900), [Self.runs("gnomando-first", now: 900, most: 1_800)], free) == Self.short(1_900, 1_800), "what it held a moment ago it may hold again")
        #expect(Self.why(Self.ask("a", card: 1_900), [Self.runs("gnomando-first", now: 1_900, expected: 1_800)], Self.reading(free: 1_900)) == nil, "one that passed it is still to take nothing")
        #expect(Self.why(Self.ask("a", card: 200), [Self.runs("new", now: 0, expected: 3_900)], Self.reading(free: 3_600)) == Self.short(200, 0), "just let run, it holds nothing yet")
        // Numbers no card has, out of a file that says nonsense.
        var wild = [Self.runs("x", now: 0), Self.runs("y", now: 0)]
        for i in wild.indices { wild[i].card = .init(now: 0, most: .max, expected: .max) }
        #expect(Self.why(Self.ask("a", card: 200), wild, Self.reading(free: 3_600)) == Self.short(200, 0))
    }

    /// Its suite is on the card already: held for it, the two would wait for each other.
    @Test func aStepStandsBesideItsOwnSuite() {
        let suite = Self.runs("suite", now: 2_000), step = Self.ask("shot", card: 2_500, inside: "suite")
        #expect(Self.why(step, [suite], Self.reading(free: 1_800)) == nil)
        #expect(Self.why(step, [suite, Self.runs("film", now: 1_443)], Self.reading(free: 400)) == Self.short(2_500, 400))
    }

    @Test func whatIsShortBeforeTheCardIsSaidFirst() {
        let film = [Self.runs("film", now: 1_443)], game = Self.ask("game", card: 3_463)
        guard case .memory? = Self.why(game, film, Self.reading(free: 1_802, ram: 3)) else { Issue.record("memory comes first"); return }
        #expect(Self.why(game, film, Self.reading(free: 1_802, gpu: 60)) == .gpuBusy(percent: 60, limit: Gate.gpuLimitBesideRender))
        #expect(Self.why(game, [Self.runs("film", now: 1_443, for: 20)], Self.reading(free: 1_802)) == .gpuJobStarting)
        // One that never said it would draw, and was seen to: the card's memory is asked of it too.
        #expect(Self.why(Self.ask("quiet", card: 3_463, gpu: false), film, Self.reading(free: 1_802, gpu: 90)) == Self.short(3_463, 1_802))
    }

    /// What a job is counted with before anybody has seen it.
    @Test func aStrangerGoesByItsProjectAndElseTakesTheWholeCard() {
        let card = CardMemory(total: 4_000, free: 0)
        #expect(CardMemory.need(.init(own: 300, project: 3_400), asked: true, card: card) == 300 && CardMemory.need(.init(own: 300), asked: false, card: card) == 300)
        #expect(CardMemory.need(.init(project: 3_400), asked: true, card: card) == 3_400 && CardMemory.need(.init(), asked: true, card: card) == 4_000)
        #expect(CardMemory.need(.init(project: 3_400), asked: false, card: card) == nil, "a compile of a game's project is no game")
    }

    static func run(_ name: String, _ mb: UInt64?, at folder: String = "C:\\p\\game", exit: Int32 = 0) -> JobRun {
        JobRun(name: name, folder: folder, seconds: 60, exit: exit, ended: F.t0, card: mb.map { $0 * Self.mb })
    }
    static func held(_ runs: [JobRun], _ name: String, in folder: String = "C:\\p\\game") -> [UInt64?] {
        let c = PastRuns(runs).card(name, in: folder)
        return [c.own.map { $0 / mb }, c.project.map { $0 / mb }]
    }

    @Test func theMostOfTheLatestRunsCounts() {
        #expect(Self.held([Self.run("ab", 2_770), Self.run("ab", 3_740), Self.run("ab", 3_100)], "ab") == [3_740, 3_740], "not the middle one, unlike memory")
        #expect(Self.held([Self.run("ab", 3_740)] + (0..<5).map { _ in Self.run("ab", 2_000) }, "ab") == [2_000, 2_000], "what it held in its youth is forgotten")
        #expect(Self.held([Self.run("ab", 2_000), Self.run("ab", 3_463, exit: 3)], "ab").first == 3_463, "the run that ended with the card hung is the one to know")
        #expect(Self.held([Self.run("ab", 3_000)] + (0..<5).map { _ in Self.run("ab", 0, exit: 1) }, "ab").first == 3_000, "five that broke off at once say nothing")
        #expect(Self.held([Self.run("ab", 0), Self.run("ab", 0)], "ab") == [0, nil], "seen, and not on the card: that is known too")
        #expect(Self.held([Self.run("ab", nil)], "ab") == [nil, nil], "a line of an older Steinra")
        #expect(PastRuns([Self.run("ab", nil)]).memory("ab", in: "C:\\p\\game") == nil)
    }

    @Test func aNewNameIsKnownByItsNumberElseByItsProject() {
        let runs = [Self.run("shot-3", 3_400), Self.run("build", 0), Self.run("clip", 1_443, at: "D:\\p\\films"), Self.run("look", 900, at: "C:\\Windows\\Temp")]
        #expect(Self.held(runs, "shot-4") == [3_400, 3_400] && Self.held(runs, "fault") == [nil, 3_400] && Self.held(runs, "build") == [0, 3_400])
        #expect(Self.held(runs, "clip") == [nil, 3_400], "another project's clip is another job")
        #expect(Self.held(runs, "fault", in: "D:\\p\\films") == [nil, 1_443] && Self.held(runs, "fault", in: "C:\\Windows\\Temp") == [nil, nil], "a temporary folder is no project")
        #expect(Self.held(runs, "fault", in: "C:/p/game/.claude/worktrees/x") == [nil, 3_400], "a chat's own copy is its repository's work")
    }

    /// An older `steinra` that waits beside a new Steinra knows no word for the card: it reads a GPU that is busy.
    @Test func anOlderClientReadsAWordItKnows() throws {
        var w = GateState.Waiting(id: "a", name: "game", place: 1, wait: Self.short(3_463, 1_802))
        let file = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(w)) as? [String: Any])
        #expect((file["wait"] as? [String: Any]).map { Array($0.keys) } == ["gpuBusy"])
        #expect(try JSONDecoder().decode(GateState.Waiting.self, from: JSONEncoder().encode(w)) == w && w.wait == Self.short(3_463, 1_802))
        w.wait = .gpuJobStarting
        #expect(w.wait == .gpuJobStarting && w == GateState.Waiting(id: "a", name: "game", place: 1, wait: .gpuJobStarting), "and the reason after it is itself again")
    }

    /// Its agent is told whose end it waits for.
    @Test func theStartIsForetoldByTheEndThatEmptiesTheCard() {
        let run = [Self.runs("console", now: 0, gpu: false), Self.runs("windows", now: 1_800)]
        #expect(F.starts([Self.ask("game", card: 3_463)], run, Self.reading(free: 1_802), takes: ["console": 20, "windows": 25]) == ["game": F.at(10, "windows")])
        // One that asked without --gpu waits for the card's memory alone, and the end of a job that is not on it brings it no nearer.
        #expect(F.starts([Self.ask("quiet", card: 3_463, gpu: false)], run, Self.reading(free: 1_802), takes: ["console": 20, "windows": 25]) == ["quiet": F.at(10, "windows")])
        let line = [Self.ask("game", card: 3_463, gpu: false), Self.ask("next", card: 3_000, gpu: false, at: 1)]
        #expect(F.starts(line, run, Self.reading(free: 1_802), takes: ["windows": 25, "game": 4]) == ["game": F.at(10, "windows"), "next": F.at(14, "game")], "and what the one before it takes there is gone")
    }
}
