import Foundation
import Testing
@testable import PulseCore

/// T290 (owner, 2026-12-24): a button takes a job to the first, second or third place; one that runs stands still behind another and goes on by itself at its turn.
@Suite struct OrderPlaceTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000), gb: UInt64 = 1 << 30
    static func key(_ pid: Int32) -> JobKey { JobKey(pid: pid, started: Date(timeIntervalSince1970: 100)) }
    static func job(_ pid: Int32, _ name: String, request: String? = nil) -> RunOrder.Entry { .init(key: key(pid), name: name, gpu: false, request: request) }
    static let film = job(1, "film"), suite = job(2, "suite"), zip = job(3, "zip"), asked = job(9, "stills", request: "r1")
    /// Room for everything.
    static let room = GateReading(availableRAM: 20 * gb, pressure: .normal, gpuBusy: 5, totalRAM: 32 * gb)

    static func step(_ o: inout RunOrder, _ living: [RunOrder.Entry], at: TimeInterval = 0, reading: GateReading? = room, gamer: Bool = false, stuck: [RunOrder.Entry] = []) -> RunOrder.Step {
        o.step(living: Set(living.map(\.key)), work: [], now: t0 + at, reading: reading, gamerMode: gamer, stuck: Set(stuck.map(\.key)))
    }

    @Test func whatHePutsBehindAnotherStandsStillUntilThatOneHasEnded() {
        var o = RunOrder()
        o.place(Self.suite, at: 1, before: [Self.film], present: [Self.film, Self.suite, Self.zip].map(\.key))
        var s = Self.step(&o, [Self.film, Self.suite, Self.zip])
        #expect(s.run == Self.film.key && s.wait == [Self.suite.key] && s.alsoRun.isEmpty, "whatever room the Mac has")
        #expect(o.waitsFor == [Self.suite.key: "film"] && o.waitReason == .behind(job: "film") && !o.isRunning(Self.suite.key))
        o.place(Self.zip, at: 2, present: [])
        s = Self.step(&o, [Self.film, Self.suite, Self.zip], at: 2)
        #expect(o.entries.map(\.name) == ["film", "suite", "zip"] && s.wait == [Self.suite.key, Self.zip.key] && o.waitsFor[Self.zip.key] == "film")
        s = Self.step(&o, [Self.suite, Self.zip], at: 4)
        #expect(s.ended == [Self.film.key] && s.run == Self.suite.key && s.wait == [Self.zip.key] && o.waitsFor == [Self.zip.key: "suite"])
        s = Self.step(&o, [Self.zip], at: 6)
        #expect(s.run == Self.zip.key && s.wait.isEmpty && o.waitsFor.isEmpty)
    }

    /// A state that depended on which arrow he had pressed would be read off no list: the lower one waits, whichever of the two he moved.
    @Test func firstByHisPressRunsAtOnceAndWhatItDisplacedWaits() {
        func ordered() -> RunOrder {
            var o = RunOrder()
            o.place(Self.suite, at: 1, before: [Self.film], present: [])
            _ = Self.step(&o, [Self.film, Self.suite])
            return o
        }
        for press in [{ (o: inout RunOrder) in o.place(Self.suite, at: 0, present: []) }, { $0.move(Self.suite.key, by: -1) }, { $0.move(Self.film.key, by: 1) }] {
            var o = ordered()
            press(&o)
            let s = Self.step(&o, [Self.film, Self.suite], at: 2, reading: nil)
            #expect(s.run == Self.suite.key && s.wait == [Self.film.key] && o.waitsFor == [Self.film.key: "suite"])
        }
        var o = ordered()
        o.remove(Self.film.key)
        #expect(Self.step(&o, [Self.film, Self.suite], at: 2).run == Self.suite.key, "taken out, it holds nobody")
    }

    /// He named two jobs only by saying "third": they were not his press's to stop.
    @Test func theJobsNamedBeforeItGoOnAsTheyWere() {
        var o = RunOrder()
        o.place(Self.zip, at: 2, before: [Self.film, Self.suite], present: [])
        var s = Self.step(&o, [Self.film, Self.suite, Self.zip], reading: nil)
        #expect(o.entries.map(\.name) == ["film", "suite", "zip"] && s.run == Self.film.key && s.alsoRun == [Self.suite.key] && s.wait == [Self.zip.key])
        s = Self.step(&o, [Self.suite, Self.zip], at: 2, reading: nil)
        #expect(s.run == Self.suite.key && o.waitsFor == [Self.zip.key: "suite"], "it waits for each of them")
        // Until he gives one of them a place of its own.
        var later = RunOrder()
        later.place(Self.zip, at: 2, before: [Self.film, Self.suite], present: [])
        _ = Self.step(&later, [Self.film, Self.suite, Self.zip])
        later.place(Self.suite, at: 1, present: [])
        #expect(Self.step(&later, [Self.film, Self.suite, Self.zip], at: 2).wait == [Self.suite.key, Self.zip.key] && later.waitsFor[Self.suite.key] == "film")
        // No more of them than there are: "third" behind one job is the second.
        var short = RunOrder()
        short.place(Self.zip, at: 2, before: [Self.film], present: [])
        #expect(short.position(of: Self.zip.key) == 1)
        short.place(RunOrder.Entry(key: JobKey(pid: 5, started: nil), name: "x", gpu: false), at: 0, present: [])
        #expect(short.entries.count == 2, "a start nobody has read is no job to signal")
    }

    /// What joined by itself was not put there by him: it keeps the room's rule (T30).
    @Test func whatJoinedByItselfRunsWhileThereIsRoom() {
        var o = RunOrder()
        o.place(Self.film, at: 0, present: [])
        let joiner = (key: JobKey(pid: 7, started: Self.t0 + 1), name: "npm", gpu: false), living: Set<JobKey> = [Self.film.key, joiner.key]
        _ = o.step(living: living, work: [joiner], now: Self.t0 + 1, reading: Self.room)
        let s = o.step(living: living, work: [joiner], now: Self.t0 + 1 + RunOrder.joinDelay, reading: Self.room)
        #expect(s.joined == [joiner.key] && s.alsoRun == [joiner.key] && o.waitsFor.isEmpty)
        o.place(Self.suite, at: 0, present: [])
        let after = o.step(living: living.union([Self.suite.key]), work: [joiner], now: Self.t0 + 20, reading: Self.room)
        #expect(after.run == Self.suite.key && after.wait == [Self.film.key] && after.alsoRun == [joiner.key])
        var top = RunOrder()
        top.place(Self.film, at: 0, present: [])
        for at in [1, 1 + RunOrder.joinDelay] { _ = top.step(living: living, work: [joiner], now: Self.t0 + at, reading: Self.room) }
        let both: Set<JobKey> = [Self.suite.key, joiner.key]
        #expect(top.step(living: both, work: [joiner], now: Self.t0 + 15, reading: Self.room).run == joiner.key)
        top.place(Self.suite, at: 0, present: [])
        #expect(top.step(living: both, work: [joiner], now: Self.t0 + 16, reading: nil).alsoRun == [joiner.key], "come to the top by itself, it runs on below the one he puts there, room or not")
    }

    /// The film may hold the very memory the job at the gate waits for: stopped for it, both would stand for good.
    @Test func nobodyStandsStillForAJobThatCannotStart() {
        var o = RunOrder()
        o.place(Self.film, at: 1, before: [Self.asked], present: [])
        var s = Self.step(&o, [Self.asked, Self.film], stuck: [Self.asked])
        #expect(s.run == nil && s.alsoRun == [Self.film.key] && s.wait.isEmpty && o.isRunning(Self.film.key) && !o.isRunning(Self.asked.key))
        s = Self.step(&o, [Self.asked, Self.film], at: 5)
        #expect(s.wait == [Self.film.key] && o.waitsFor == [Self.film.key: "stills"], "it has its memory: it starts, and the film stands still")
        // Let run: from now on it is its own process, not its `steinra run`.
        let own = Self.job(10, "stills")
        o.follow(Self.asked.key, as: own.key)
        s = Self.step(&o, [Self.asked, own, Self.film], at: 7)
        #expect(o.entries.map(\.key) == [own.key, Self.film.key] && s.run == own.key && s.wait == [Self.film.key])
        s = Self.step(&o, [Self.asked, Self.film], at: 9)
        #expect(s.ended == [own.key] && s.run == Self.film.key)
        // One he only named before another is not his press's to stop once the gate has let it run, room or not.
        var named = RunOrder()
        named.place(Self.zip, at: 2, before: [Self.film, Self.asked], present: [])
        _ = Self.step(&named, [Self.film, Self.asked, Self.zip])
        named.follow(Self.asked.key, as: own.key)
        s = Self.step(&named, [Self.film, own, Self.zip], at: 2, reading: nil)
        #expect(s.alsoRun == [own.key] && s.wait == [Self.zip.key])
    }

    /// One at the gate has no process of its own: its `steinra run` stopped would never see it start.
    @Test func whatWaitsAtTheGateIsNeverPaused() {
        var o = RunOrder()
        o.place(Self.asked, at: 1, before: [Self.film], present: [])
        let s = Self.step(&o, [Self.asked, Self.film])
        #expect(s.wait.isEmpty && s.alsoRun.isEmpty && o.waitsFor == [Self.asked.key: "film"], "the gate holds it")
        #expect(Self.step(&o, [Self.film], at: 2).ended == [Self.asked.key], "cancelled: its client is gone")
    }

    /// Nothing new starts while he plays (T101): one whose turn comes meanwhile stands still until gamer mode is off.
    @Test func atItsTurnDuringAGameItWaitsOn() {
        var o = RunOrder()
        o.place(Self.suite, at: 1, before: [Self.film], present: [])
        _ = Self.step(&o, [Self.film, Self.suite])
        let s = Self.step(&o, [Self.suite], at: 2, gamer: true)
        #expect(s.run == nil && s.wait == [Self.suite.key] && o.waitReason == .gamerMode)
        #expect(Self.step(&o, [Self.suite], at: 4).run == Self.suite.key)
        var below = RunOrder()
        below.place(Self.film, at: 1, before: [Self.asked], present: [])
        _ = Self.step(&below, [Self.asked, Self.film])
        let held = Self.step(&below, [Self.asked, Self.film], at: 2, gamer: true, stuck: [Self.asked])
        #expect(held.wait == [Self.film.key] && below.waitReason == .gamerMode, "below a job that cannot start too")
    }

    // MARK: what the button offers

    @Test func theButtonNamesWhomItWouldStandBehind() {
        let others = [Self.film, Self.suite, Self.zip, Self.job(4, "npm")]
        var p = OrderPlaces(Self.zip, order: RunOrder(), others: others)
        #expect(p.place == nil && p.choices.map(\.place) == [1, 2, 3] && p.choices.map(\.after) == [nil, "film", "suite"])
        #expect(p.choices.map { $0.before.map(\.name) } == [[], ["film"], ["film", "suite"]])
        var o = RunOrder()
        o.place(Self.zip, at: 1, before: [Self.film], present: [])
        p = OrderPlaces(Self.zip, order: o, others: others)
        #expect(p.place == 2 && p.choices.map(\.after) == [nil, "film", "suite"] && p.choices.map { $0.before.map(\.name) } == [[], [], ["suite"]])
        p = OrderPlaces(Self.suite, order: o, others: others)
        #expect(p.place == nil && p.choices.map(\.after) == [nil, "film", "zip"] && p.choices.allSatisfy { $0.before.isEmpty }, "behind what the order holds already")
        #expect(OrderPlaces(Self.film, order: RunOrder(), others: [Self.film]).choices.map(\.place) == [1], "alone on the page")
        for n in 11...16 { o.place(Self.job(Int32(n), "j\(n)"), at: 99, present: []) }
        #expect(OrderPlaces(Self.job(16, "j16"), order: o, others: []).choices.count == 8, "its own place is always among them")
    }

    // MARK: the page

    @Test func theLinesNumbersGoOnAfterTheOrders() {
        let line = ["a", "b", "c"].map { JobCardsTests.wait($0, nil) }
        func shown(_ places: [String: Int], _ count: Int) -> [String] {
            JobCards(work: [], waiting: line, now: JobCardsTests.now, isPaused: { _ in false }, places: places, inOrder: count).cards.flatMap(JobCardsTests.rows)
        }
        #expect(shown([:], 0) == ["#1 a", "#2 b", "#3 c"])
        #expect(shown(["b": 2], 2) == ["#2 b", "#3 a", "#4 c"], "no two rows say #2")
    }

    @Test func thePageRanksWhatMayStandBeforeAJob() {
        let c = JobCards(work: [JobCardsTests.job(20, "young", JobCardsTests.cairn, ran: 60), JobCardsTests.job(21, "old", nil, ran: 600), JobCardsTests.job(22, "paused", nil, ran: 900),
                                JobCardsTests.job(23, "mine", JobCardsTests.gatherfall, ran: 5), JobCardsTests.chat(10, "Gatherfall-games", "Steam-games")],
                         waiting: [JobCardsTests.wait("w", nil)], first: FirstProject(folder: JobCardsTests.root + "/Steam-games", now: JobCardsTests.now), now: JobCardsTests.now,
                         isPaused: { $0.pid == 22 })
        let names = c.ranked.map { row -> String in
            switch row.job {
            case .work(let w): w.name
            case .waiting(let w, _): w.name
            default: "?"
            }
        }
        #expect(names == ["mine", "old", "young", "w"], "the first project's, then the oldest, then the line; not one he paused: named there it would run on")
    }

    @Test func aRowThatWaitsSaysForWhomAndWhetherForLong() throws {
        func row(_ queued: Bool, long: Bool = false) throws -> JobCards.Row {
            let c = JobCards(work: [JobCardsTests.job(20, "suite", nil)], now: JobCardsTests.now, isPaused: { _ in queued }, isQueued: { _ in queued },
                             waitsFor: { _ in "film" }, stoodLong: { _ in long })
            return try #require(c.cards.first?.rows.first)
        }
        #expect(try row(true).after == "film" && row(true).standing == .waiting && !row(true).isLong && row(true, long: true).isLong)
        #expect(try row(false).after == nil && !row(false, long: true).isLong)
    }
}

/// The gate's half: a job that waits in its line has its place too.
@Suite struct OrderAtTheGateTests {
    static func why(_ line: [GateRequest], running: [Gate.Running] = [], free: UInt64 = 24, cpu: Double? = nil, at: TimeInterval = 100, _ owners: Gate.First, _ turns: Gate.Turns = Gate.Turns()) -> [String: GateWait] {
        var reading = FirstProjectTests.reading(free: free)
        reading.cpuBusy = cpu
        return Gate.reasons(waiting: line, running: running, reading: reading, now: FirstProjectTests.t0 + at, owners: owners, turns: turns)
    }

    @Test func aPlaceGoesBeforeTheProjectAndTheTimeOfAsking() {
        let line = ["a", "b", "mine", "c"].enumerated().map { FirstProjectTests.ask($1, at: Double($0)) }
        #expect(Gate.places(waiting: line, owners: Gate.First(ids: ["mine"], placed: ["c", "a"])) == ["c": 1, "a": 2, "mine": 3, "b": 4])
    }

    /// Room or not: it waits for the end of the job before it, and says so to its agent.
    @Test func oneBehindAnotherIsNotLetRun() {
        let line = [FirstProjectTests.ask("a", at: 0), FirstProjectTests.ask("b", at: 1)], owners = Gate.First(placed: ["a"], behind: ["a": "film"])
        #expect(Self.why(line, owners) == ["a": .behind(job: "film")], "and it holds nobody meanwhile")
        #expect(Gate.next(waiting: line, running: [], reading: FirstProjectTests.reading(), now: FirstProjectTests.t0 + 2, owners: owners) == .grant("b"))
        #expect(Gate.next(waiting: line, running: [], reading: FirstProjectTests.reading(), now: FirstProjectTests.t0 + 2, owners: Gate.First(placed: ["a"])) == .grant("a"))
    }

    /// First by his word, it is let run on a full processor, and the others leave it the memory for ten minutes from his press.
    @Test func oneHePutFirstWaitsForNoTurnAndHoldsTheOthers() {
        let line = [FirstProjectTests.ask("small", at: 0, need: 2), FirstProjectTests.ask("big", at: 1, need: 20)]
        let running = [Gate.Running(request: FirstProjectTests.ask("suite", at: -500), grantedAt: FirstProjectTests.t0 - 400)], turns = Gate.Turns(working: ["suite"])
        #expect(Self.why(line, running: running, cpu: 99, Gate.First(placed: ["small"]), turns)["small"] == nil)
        #expect(Self.why(line, running: running, cpu: 99, Gate.First(), turns)["small"] == .cpuBusy(percent: 99, behind: "job-suite"))
        guard case .nearLine("job-big", _)? = Self.why(line, free: 12, Gate.First(since: FirstProjectTests.t0, placed: ["big"]))["small"] else { Issue.record("held for it"); return }
        #expect(Self.why(line, free: 12, at: Gate.nearLineHold + 5, Gate.First(since: FirstProjectTests.t0, placed: ["big"]))["small"] == nil)
    }

    /// Its suite stands still, and a step let run would work on without it.
    @Test func theStepsOfAJobThatStandsStillWaitWithIt() {
        func ask(_ id: String, inside: String?) -> GateRequest { var r = FirstProjectTests.ask(id, at: 0); r.inside = inside; return r }
        let all = [ask("suite", inside: nil), ask("step", inside: "suite"), ask("deep", inside: "step"), ask("other", inside: nil), ask("loop", inside: "loop")]
        #expect(Gate.withSteps(["suite": "film"], of: all) == ["suite": "film", "step": "film", "deep": "film"])
        #expect(Gate.withSteps([:], of: all).isEmpty)
    }

    /// An older `steinra` reads the file too: a word it does not know would make Steinra look gone.
    @Test func theStateSaysItInAWordAnOlderOneKnows() throws {
        for wait in [GateWait.behind(job: "film"), .cpuBusy(percent: 97, behind: "film"), .nearLine(first: "film", gap: 5), .gamerMode, nil] {
            let row = GateState.Waiting(id: "a", name: "a", place: 1, wait: wait), data = try JSONEncoder().encode(row)
            #expect(try JSONDecoder().decode(GateState.Waiting.self, from: data) == row && row.wait == wait)
            #expect(!String(decoding: data, as: UTF8.self).contains("\"behind\":{"), "\(String(describing: wait))")
        }
        for before in [GateWait.behind(job: "film"), .cpuBusy(percent: 97, behind: "film")] {
            for next in [GateWait.gamerMode, .nearLine(first: "suite", gap: 5)] {
                var row = GateState.Waiting(id: "a", name: "a", place: 1, wait: before)
                row.wait = next
                #expect(row.wait == next, "the next reason is told whole")
            }
        }
        var state = GateState(time: FirstProjectTests.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        state.waiting = [.init(id: "a", name: "a", place: 1, wait: .behind(job: "film\nrunning: 0"))]
        #expect(state.tidied.waiting[0].wait == .behind(job: "film running: 0"))
    }
}
