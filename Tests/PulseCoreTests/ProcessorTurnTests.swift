import Foundation
import Testing
@testable import PulseCore

/// T269 (owner, 2026-12-24: the agents take no turns, all of them use it at once): while the processor is full a job waits for one of the gate's that works
/// on it, and a command of the owner's run order for the one that runs.
@Suite struct ProcessorTurnTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let gb: UInt64 = 1 << 30

    static func request(_ id: String, at offset: TimeInterval = 0, gpu: Bool = false, inside: String? = nil, need: UInt64 = 2) -> GateRequest {
        GateRequest(id: id, name: "job-" + id, folder: "/tmp", command: ["true"], needRAM: need * gb, gpu: gpu,
                    client: JobKey(pid: 1000, started: t0), askedAt: t0 + offset, via: "cli", inside: inside)
    }
    static func running(_ id: String, gpu: Bool = false, inside: String? = nil, paused: Bool = false) -> Gate.Running {
        Gate.Running(request: request(id, at: -900, gpu: gpu, inside: inside), grantedAt: t0 - 900, paused: paused)
    }
    static func reading(_ cpu: Double?, freeGB: UInt64 = 24, gpu: Double? = 5) -> GateReading {
        GateReading(availableRAM: freeGB * gb, pressure: .normal, gpuBusy: gpu, totalRAM: 32 * gb, cpuBusy: cpu)
    }
    static func why(_ waiting: [GateRequest], _ running: [Gate.Running], cpu: Double? = 97, working: Set<String> = ["suite"], short: Set<String> = [],
                    after: TimeInterval = 100, owners: Gate.First = Gate.First()) -> [String: GateWait] {
        Gate.reasons(waiting: waiting, running: running, reading: reading(cpu), now: t0 + after, owners: owners, turns: Gate.Turns(working: working, short: short))
    }

    @Test func aJobWaitsWhileTheProcessorIsFullAndAnotherWorksOnIt() {
        let build = Self.request("build"), suite = Self.running("suite")
        #expect(Self.why([build], [suite]) == ["build": .cpuBusy(percent: 97, behind: "job-suite")])
        #expect(Self.why([build], [suite], cpu: Gate.cpuFull) == ["build": .cpuBusy(percent: 85, behind: "job-suite")])
        #expect(Self.why([build], [suite], cpu: 84.9).isEmpty, "there is room")
        #expect(Self.why([build], [suite], cpu: nil).isEmpty, "unread, it holds nobody")
        #expect(Self.why([build], []).isEmpty, "full of work the gate knows nothing of: its end would come for no job here")
        #expect(Self.why([build], [suite], working: []).isEmpty, "it waits for a lock: its end makes no room")
        #expect(Self.why([build], [Self.running("suite", paused: true)]).isEmpty, "a paused job uses nothing")
    }

    @Test func oneAfterAnotherOnAFullProcessor() {
        let a = Self.request("a"), b = Self.request("b", at: 1)
        #expect(Gate.next(waiting: [b, a], running: [], reading: Self.reading(97), now: Self.t0 + 2) == .grant("a"), "one always runs")
        let runs = Gate.Running(request: a, grantedAt: Self.t0 + 2), turns = Gate.Turns(working: ["a"])
        #expect(Gate.next(waiting: [b], running: [runs], reading: Self.reading(97), now: Self.t0 + 100, turns: turns)
                == .wait("b", .cpuBusy(percent: 97, behind: "job-a")))
        #expect(Gate.next(waiting: [b], running: [runs], reading: Self.reading(60), now: Self.t0 + 100, turns: turns) == .grant("b"))
        #expect(Gate.next(waiting: [b], running: [], reading: Self.reading(97), now: Self.t0 + 100, turns: turns) == .grant("b"), "its turn")
    }

    /// The GPU has its own line, and a render held for builds would leave it idle; a render that keeps the cores busy counts for the others like any job.
    @Test func aGPUJobIsNotHeldForTheProcessor() {
        #expect(Self.why([Self.request("render", gpu: true)], [Self.running("suite")]).isEmpty)
        #expect(Self.why([Self.request("build")], [Self.running("suite", gpu: true)]) == ["build": .cpuBusy(percent: 97, behind: "job-suite")])
    }

    /// A suite whose steps ask for themselves: held for it, the two would wait for each other. Its steps take turns among themselves and with the others.
    @Test func aStepIsNeverHeldForItsOwnSuite() {
        let suite = Self.running("suite"), part = Self.running("part", inside: "suite")
        #expect(Self.why([Self.request("step", inside: "suite")], [suite]).isEmpty)
        #expect(Self.why([Self.request("step", inside: "part")], [suite, part], working: ["suite", "part"]).isEmpty, "nor for what that was asked in")
        #expect(Self.why([Self.request("two", inside: "suite")], [suite, Self.running("one", inside: "suite")], working: ["suite", "one"])
                == ["two": .cpuBusy(percent: 97, behind: "job-one")])
        #expect(Self.why([Self.request("step", inside: "gone")], [suite]) == ["step": .cpuBusy(percent: 97, behind: "job-suite")], "another's suite")
        // Two files that name each other: any program can write one.
        let x = Self.running("x", inside: "y"), y = Self.running("y", inside: "x")
        #expect(Self.why([Self.request("step", inside: "x")], [x, y], working: ["x", "y"]).isEmpty)
    }

    /// A build of a minute behind a suite of forty would cost its agent most.
    @Test func aShortJobWaitsForShortOnesAlone() {
        let suite = Self.running("suite"), quick = Self.running("quick")
        #expect(Self.why([Self.request("build")], [suite], short: ["build"]).isEmpty)
        #expect(Self.why([Self.request("build")], [suite, quick], working: ["suite", "quick"], short: ["build", "quick"])
                == ["build": .cpuBusy(percent: 97, behind: "job-quick")])
        #expect(Self.why([Self.request("other")], [quick], working: ["quick"], short: ["quick"]).isEmpty, "a long one does not wait for it either")
    }

    @Test func noJobIsHeldForGood() {
        let build = Self.request("build"), suite = Self.running("suite")
        #expect(Self.why([build], [suite], after: Gate.cpuHold - 1)["build"] != nil)
        #expect(Self.why([build], [suite], after: Gate.cpuHold).isEmpty, "a job that never ends keeps nobody for good")
    }

    /// The project the owner put first (T209): the others run slowed for it, so it waits for its own alone.
    @Test func theProjectPutFirstWaitsForItsOwnAlone() {
        let build = Self.request("build"), suite = Self.running("suite"), own = Self.running("own")
        #expect(Self.why([build], [suite], owners: Gate.First(ids: ["build"], since: Self.t0)).isEmpty)
        #expect(Self.why([build], [suite, own], working: ["suite", "own"], owners: Gate.First(ids: ["build", "own"], since: Self.t0))
                == ["build": .cpuBusy(percent: 97, behind: "job-own")])
    }

    @Test func aJobShortOfMemoryIsToldOfThatFirst() {
        let why = Gate.reasons(waiting: [Self.request("build")], running: [Self.running("suite")], reading: Self.reading(97, freeGB: 3), now: Self.t0 + 100,
                               turns: Gate.Turns(working: ["suite"]))
        guard case .memory = why["build"] else { Issue.record("the memory it needs, not the processor: \(why)"); return }
    }

    /// T133's first in line: a job held for the processor fits as little as one short of memory, so no approach begins for it.
    @Test func aJobHeldForTheProcessorHoldsNoOther() {
        let first = Self.request("first", need: 18), build = Self.request("build", at: 1), suite = Self.running("suite")
        let reading = Self.reading(97, freeGB: 18), now = Self.t0 + 100
        #expect(Gate.nearLine(previous: nil, waiting: [first, build], running: [suite], reading: reading, now: now, turns: Gate.Turns(working: ["suite"])) == nil)
        #expect(Gate.nearLine(previous: nil, waiting: [first, Self.request("build", at: 1, need: 6)], running: [suite], reading: reading, now: now) != nil, "one that fits begins it")
    }

    // MARK: - What a job used of the processor

    /// Between two of its steps a suite uses nothing for a moment, and each such moment let one more job in.
    @Test func aJobCountsByTheMostItUsedInTheLastMinute() {
        var use = Gate.RecentUse()
        #expect(use.most(7) == nil, "nobody has read it")
        use.take([7: 320], at: Self.t0)
        use.take([7: 4], at: Self.t0 + 5)
        #expect(use.most(7) == 320 && use.most(8) == nil)
        use.take([7: 6], at: Self.t0 + 59)
        #expect(use.most(7) == 320)
        use.take([7: 5], at: Self.t0 + 61)
        #expect(use.most(7) == 6, "that was more than a minute ago")
        use.take([:], at: Self.t0 + 180)
        #expect(use.most(7) == nil, "and an old word is none")
        use.take([7: 9], at: Self.t0 + 180)
        #expect(use.most(7) == nil, "the same list read again is no second look")
    }

    // MARK: - The owner's run order

    static func key(_ pid: Int32, _ started: Double = 100) -> JobKey { JobKey(pid: pid, started: Date(timeIntervalSince1970: started)) }
    let one = key(10), two = key(20), later = key(40, t0.timeIntervalSince1970 + 1)
    func work(_ keys: JobKey...) -> [(key: JobKey, name: String, gpu: Bool)] { keys.map { ($0, "job \($0.pid)", false) } }

    /// With memory to spare the order let all of its jobs run at once beside a processor at 100 %.
    @Test func theOrderGoesOneByOneOnAFullProcessor() {
        var o = RunOrder()
        o.add(one, name: "xcodebuild", gpu: false, present: [one, two])
        o.add(two, name: "gradle", gpu: false, present: [one, two])
        var s = o.step(living: [one, two], work: work(one, two), now: Self.t0, reading: Self.reading(97))
        #expect(s.run == one && s.wait == [two] && o.waitReason == .cpuBusy(percent: 97, behind: "xcodebuild"))
        s = o.step(living: [one, two], work: work(one, two), now: Self.t0 + 4000, reading: Self.reading(97))
        #expect(s.wait == [two], "he put it there himself: it waits as long as he wants")
        s = o.step(living: [one, two], work: work(one, two), now: Self.t0 + 4005, reading: Self.reading(60))
        #expect(s.alsoRun == [two] && o.waitReason == nil)
        s = o.step(living: [one, two], work: work(one, two), now: Self.t0 + 4010, reading: Self.reading(97))
        #expect(s.alsoRun == [two], "one let run is not paused again")
    }

    @Test func theNextOfTheOrderStartsWhenTheFirstEnds() {
        var o = RunOrder()
        for (k, n) in [(one, "a"), (two, "b"), (later, "c")] { o.add(k, name: n, gpu: false, present: [one, two, later]) }
        _ = o.step(living: [one, two, later], work: work(one, two, later), now: Self.t0, reading: Self.reading(97))
        let s = o.step(living: [two, later], work: work(two, later), now: Self.t0 + 5, reading: Self.reading(97))
        #expect(s.run == two && s.wait == [later])
    }

    @Test func aRenderOfTheOrderWaitsForTheGPUAlone() {
        var o = RunOrder()
        o.add(one, name: "xcodebuild", gpu: false, present: [one, two])
        o.add(two, name: "Blender", gpu: true, present: [one, two])
        let s = o.step(living: [one, two], work: work(one, two), now: Self.t0, reading: Self.reading(97))
        #expect(s.alsoRun == [two])
    }

    /// One that joined by itself is an agent's, and its agent's own deadline runs on while it stands paused.
    @Test func oneThatJoinedByItselfIsHeldTenMinutesAtMost() {
        var o = RunOrder()
        o.add(one, name: "xcodebuild", gpu: false, present: [one])
        func step(_ after: TimeInterval, _ cpu: Double = 97) -> RunOrder.Step { o.step(living: [one, later], work: work(one, later), now: Self.t0 + after, reading: Self.reading(cpu)) }
        _ = step(0)
        #expect(step(10).wait == [later], "joined, and held")
        #expect(step(10 + Gate.nearLineHold - 1).wait == [later])
        #expect(step(10 + Gate.nearLineHold).alsoRun == [later])
    }

    // MARK: - An agent's command that joined by itself (T313)

    /// T313 (fault report of 2026-12-25): with an order on, a chat's 45 s test was stopped at its tenth second for four minutes beside a full processor, and its
    /// agent took it for hung. What a Claude Code session started and the order took in by itself runs on, whatever room there is; the same job from his own
    /// terminal waits for room and for its turn as before.
    @Test func anAgentsCommandThatJoinedByItselfIsNotStopped() {
        for (cpu, pressure) in [(97.0, PressureLevel.normal), (40, .warning), (97, .warning), (97, .critical)] {
            var reading = Self.reading(cpu)
            reading.pressure = pressure
            var o = RunOrder()
            o.add(one, name: "xcodebuild", gpu: false, present: [one])
            _ = o.step(living: [one, later], work: work(one, later), now: Self.t0, reading: reading, agents: [later])
            let s = o.step(living: [one, later], work: work(one, later), now: Self.t0 + 10, reading: reading, agents: [later])
            #expect(s.joined == [later] && s.alsoRun == [later] && s.wait.isEmpty, "\(cpu) \(pressure): it runs on from the look that took it in")
            #expect(o.isRunning(later) && o.waitReason == nil, "\(cpu) \(pressure)")
            var his = RunOrder()
            his.add(one, name: "xcodebuild", gpu: false, present: [one])
            _ = his.step(living: [one, later], work: work(one, later), now: Self.t0, reading: reading)
            #expect(his.step(living: [one, later], work: work(one, later), now: Self.t0 + 10, reading: reading).wait == [later], "\(cpu) \(pressure): no agent's")
        }
    }

    /// While he plays nothing new takes the Mac (T101): an agent's command waits like any.
    @Test func inGamerModeAnAgentsCommandWaitsLikeAny() {
        var o = RunOrder()
        o.add(one, name: "xcodebuild", gpu: false, present: [one])
        _ = o.step(living: [one, later], work: work(one, later), now: Self.t0, reading: Self.reading(20), agents: [later])
        let s = o.step(living: [one, later], work: work(one, later), now: Self.t0 + 10, reading: Self.reading(20), gamerMode: true, agents: [later])
        #expect(s.joined == [later] && s.wait == [later] && o.waitReason == .gamerMode)
    }

    /// A render keeps the GPU's rule whoever started it: two at once slow both.
    @Test func anAgentsRenderStillWaitsForTheGPU() {
        let renders: [(key: JobKey, name: String, gpu: Bool)] = [(one, "Blender", true), (later, "ffmpeg", true)]
        let busy = Self.reading(20, gpu: 99)
        var o = RunOrder()
        o.add(one, name: "Blender", gpu: true, present: [one])
        _ = o.step(living: [one, later], work: renders, now: Self.t0, reading: busy, agents: [later])
        #expect(o.step(living: [one, later], work: renders, now: Self.t0 + 10, reading: busy, agents: [later]).wait == [later])
    }

    /// His word makes it his, an agent's too: one he added himself waits for its turn as long as he wants.
    @Test func anAgentsCommandHeAddedHimselfWaitsForItsTurn() {
        var o = RunOrder()
        o.add(one, name: "xcodebuild", gpu: false, present: [one, two])
        o.add(two, name: "gradle", gpu: false, present: [one, two])
        let s = o.step(living: [one, two], work: work(one, two), now: Self.t0, reading: Self.reading(97), agents: [two])
        #expect(s.wait == [two] && o.waitReason == .cpuBusy(percent: 97, behind: "xcodebuild"))
    }

    /// And one that had joined by itself stands still from the moment he puts it behind another (T290).
    @Test func anAgentsCommandHePutsBehindAnotherStandsStill() {
        var o = RunOrder()
        o.add(one, name: "xcodebuild", gpu: false, present: [one])
        _ = o.step(living: [one, later], work: work(one, later), now: Self.t0, reading: Self.reading(97), agents: [later])
        #expect(o.step(living: [one, later], work: work(one, later), now: Self.t0 + 10, reading: Self.reading(97), agents: [later]).alsoRun == [later])
        o.place(RunOrder.Entry(key: later, name: "job 40", gpu: false), at: 1, present: [one, later])
        let s = o.step(living: [one, later], work: work(one, later), now: Self.t0 + 12, reading: Self.reading(97), agents: [later])
        #expect(s.wait == [later] && o.waitsFor[later] == "xcodebuild")
    }
}
