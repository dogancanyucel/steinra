import Foundation
import Testing
@testable import PulseCore

/// T315, T316 (owner, 2026-12-26): the agents are told in how many minutes their job starts, and no job is given memory that another is still to take or that lies on the SSD.
@Suite struct GateForecastTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let gb: UInt64 = 1 << 30

    static func request(_ id: String, need: UInt64, at offset: TimeInterval = 0, gpu: Bool = false, inside: String? = nil) -> GateRequest {
        GateRequest(id: id, name: id, folder: "/tmp", command: ["true"], needRAM: need * gb, gpu: gpu, client: JobKey(pid: 1000, started: t0), askedAt: t0 + offset, via: "cli", inside: inside)
    }
    static func running(_ id: String, need: UInt64, for age: TimeInterval, held: UInt64? = nil, expected: UInt64? = nil, gpu: Bool = false, paused: Bool = false) -> Gate.Running {
        Gate.Running(request: request(id, need: need, at: -age, gpu: gpu), grantedAt: t0 - age, paused: paused, held: held.map { $0 * gb }, expected: expected.map { $0 * gb })
    }
    static func reading(free: UInt64, cpu: Double? = 20, gpu: Double = 5) -> GateReading {
        GateReading(availableRAM: free * gb, pressure: .normal, gpuBusy: gpu, totalRAM: 32 * gb, cpuBusy: cpu)
    }
    /// In minutes from now.
    static func starts(_ waiting: [GateRequest], _ running: [Gate.Running], _ reading: GateReading, takes: [String: Double], owners: Gate.First = Gate.First(),
                       turns: Gate.Turns = Gate.Turns()) -> [String: GateForecast.Start] {
        let why = Gate.reasons(waiting: waiting, running: running, reading: reading, now: t0, owners: owners, turns: turns)
        return GateForecast.starts(waiting: waiting, running: running, reading: reading, why: why, now: t0, owners: owners, turns: turns, runs: { takes[$0.name].map { [$0 * 60] } ?? [] })
    }
    static func at(_ minutes: Double, _ after: String?) -> GateForecast.Start { .init(at: t0 + minutes * 60, after: after) }

    @Test func aJobShortOfMemoryStartsWhenEnoughOfItIsGivenBack() {
        // 3 GB free; it needs 6 + 4. The first end gives 2 back, the second 7.
        let run = [Self.running("small", need: 2, for: 120, held: 2, expected: 2), Self.running("film", need: 7, for: 240, held: 7, expected: 7)]
        #expect(Self.starts([Self.request("suite", need: 6)], run, Self.reading(free: 3), takes: ["small": 5, "film": 14]) == ["suite": Self.at(10, "film")])
    }

    @Test func theNextInLineCountsWhatTheOneBeforeItTakes() {
        // The film's end gives room for one of the two; the second starts at the first one's own end.
        let run = [Self.running("film", need: 7, for: 240, held: 7, expected: 7)], line = [Self.request("a", need: 6), Self.request("b", need: 6, at: 1)]
        #expect(Self.starts(line, run, Self.reading(free: 3), takes: ["film": 14, "a": 20]) == ["a": Self.at(10, "film"), "b": Self.at(30, "a")])
        #expect(Self.starts(line, run, Self.reading(free: 3), takes: ["film": 14]) == ["a": Self.at(10, "film"), "b": .init(at: nil, after: "a")], "nobody knows how long a takes")
    }

    @Test func nobodySaysATimeThatNobodyKnows() {
        let line = [Self.request("suite", need: 6)]
        #expect(Self.starts(line, [Self.running("new", need: 7, for: 240, held: 7)], Self.reading(free: 3), takes: [:]) == ["suite": .init(at: nil, after: "new")])
        #expect(Self.starts(line, [Self.running("small", need: 1, for: 240, held: 1)], Self.reading(free: 3), takes: ["small": 9]) == ["suite": .init(at: nil, after: nil)], "his own programs hold it")
        #expect(Self.starts(line, [Self.running("film", need: 7, for: 240, held: 7, paused: true)], Self.reading(free: 3), takes: ["film": 9]) == ["suite": .init(at: nil, after: "film")], "a paused one has no end")
        #expect(Self.starts(line, [Self.running("film", need: 7, for: 660, held: 7)], Self.reading(free: 3), takes: ["film": 10]) == ["suite": .init(at: nil, after: "film")], "past its ten minutes")
        #expect(Self.starts(line, [], Self.reading(free: 24), takes: [:]).isEmpty, "it starts now")
    }

    /// T347: one rule for when a job ends, My jobs' own. Past its usual time the gate took it to end at one and a half of it, near 19 times of 100, while its row there said another time.
    @Test func aRunningJobEndsWhenMyJobsSaysSo() {
        let runs = [300.0, 600, 1_800], line = [Self.request("suite", need: 6)]
        func told(_ age: TimeInterval, worked: TimeInterval? = nil) -> GateForecast.Start? {
            let film = [Self.running("film", need: 7, for: age, held: 7, expected: 7)], reading = Self.reading(free: 3)
            return GateForecast.starts(waiting: line, running: film, reading: reading, why: Gate.reasons(waiting: line, running: film, reading: reading, now: Self.t0), now: Self.t0,
                                       runs: { $0.name == "film" ? runs : [] }, worked: { $0.name == "film" ? worked : nil })["suite"]
        }
        for age in [120.0, 299, 301, 599, 601, 1_799, 1_801] {
            #expect(told(age) == GateForecast.Start(at: TimeLeft.of(runs, worked: age).seconds.map { Self.t0 + $0 }, after: "film"), "\(age)")
        }
        #expect(told(700) == GateForecast.Start(at: Self.t0 + 1_100, after: "film"), "by the one run that lasted longer")
        #expect(told(1_801) == GateForecast.Start(at: nil, after: "film"), "longer than each of them")
        #expect(told(28_800, worked: 120) == Self.at(8, "film"), "let run eight hours ago, and the laptop slept through nearly all of them")
    }

    /// T332: the first in line was told that nobody knows how long gc_s still takes, while gc_s stood in the line for it.
    @Test func nobodyIsToldToWaitForAJobThatWaitsForIt() {
        let line = [Self.request("stills", need: 10), Self.request("gc_s", need: 5, at: 1), Self.request("gc_g", need: 5, at: 2)]
        // A GB short with the smaller reserve the first gets once it has waited, too (T336).
        let reading = Self.reading(free: 9 + Gate.lateMargin / Self.gb)
        let near = Gate.NearLine(first: "stills", since: Self.t0, alone: Self.t0)
        let why = Gate.reasons(waiting: line, running: [], reading: reading, now: Self.t0, nearLine: near)
        let told = GateForecast.starts(waiting: line, running: [], reading: reading, why: why, now: Self.t0, nearLine: near, runs: { _ in [] })
        #expect(told == ["stills": .init(at: nil, after: nil), "gc_s": Self.at(1, nil), "gc_g": .init(at: nil, after: "gc_s")])
    }

    @Test func onAFullProcessorItWaitsForItsTurnThirtyMinutesAtMost() {
        let run = [Self.running("suite", need: 4, for: 120, held: 4)], turns = Gate.Turns(working: ["suite"])
        let line = [Self.request("build", need: 2, at: -300)]
        #expect(Self.starts(line, run, Self.reading(free: 24, cpu: 97), takes: ["suite": 12], turns: turns) == ["build": Self.at(10, "suite")])
        #expect(Self.starts(line, run, Self.reading(free: 24, cpu: 97), takes: [:], turns: turns) == ["build": .init(at: nil, after: "suite")], "thirty minutes are the longest it waits, not when it starts (T321)")
        #expect(Self.starts(line, run, Self.reading(free: 24, cpu: 97), takes: ["suite": 60], turns: turns) == ["build": Self.at(25, nil)], "asked five minutes ago, and the suite is known to take longer")
        // The film's end at the tenth minute changes nothing for it: nobody knows the suite's.
        let both = run + [Self.running("film", need: 2, for: 120, held: 2)]
        #expect(Self.starts(line, both, Self.reading(free: 24, cpu: 97), takes: ["film": 12], turns: turns) == ["build": .init(at: nil, after: "suite")])
        // Nor can the next one be told a time that hangs on that start.
        let two = line + [Self.request("next", need: 24, at: 1)]
        #expect(Self.starts(two, run, Self.reading(free: 24, cpu: 97), takes: ["build": 5], turns: turns)["next"]?.at == nil)
    }

    @Test func aJobHePutBehindAnotherStartsAtItsEnd() {
        let run = [Self.running("film", need: 4, for: 240, held: 4)], owners = Gate.First(placed: ["shot"], behind: ["shot": "film"])
        #expect(Self.starts([Self.request("shot", need: 2)], run, Self.reading(free: 24), takes: ["film": 9], owners: owners) == ["shot": Self.at(5, "film")])
    }

    @Test func heatGamerModeAndASetTimeAreNotForetold() {
        var hot = Self.reading(free: 24), game = hot
        hot.hottestSoC = 100; game.gamerMode = true
        for r in [hot, game] { #expect(Self.starts([Self.request("a", need: 2)], [Self.running("film", need: 4, for: 240, held: 4)], r, takes: ["film": 9]).isEmpty) }
    }

    // MARK: what is still to be taken

    /// After a minute the ask was held back no more: 5 of its 7 GB were handed on, and as both grew macOS moved the rest to the SSD.
    @Test func whatAJobHasNotTakenYetIsKeptForIt() {
        let line = [Self.request("b", need: 6)]
        func why(_ r: Gate.Running, free: UInt64 = 12) -> GateWait? { Gate.reasons(waiting: line, running: [r], reading: Self.reading(free: free, cpu: 50), now: Self.t0)["b"] }
        #expect(why(Self.running("a", need: 7, for: 120, held: 2, expected: 7), free: 11) == .memory(need: 6 * Self.gb, available: 6 * Self.gb, startsAt: 6 * Self.gb + Gate.margin))
        #expect(why(Self.running("a", need: 7, for: 120, held: 2, expected: 7), free: 15) == nil)
        #expect(why(Self.running("a", need: 7, for: 120, held: 7, expected: 7)) == nil && why(Self.running("a", need: 7, for: 120, held: 9, expected: 7)) == nil, "it has it all")
        #expect(why(Self.running("a", need: 7, for: 120, held: 2, expected: 3)) == nil, "it never took more in its earlier runs")
        #expect(why(Self.running("a", need: 7, for: 120, held: 2)) == nil && why(Self.running("a", need: 7, for: 120, expected: 7)) == nil, "unknown")
        #expect(why(Self.running("a", need: 7, for: 120, held: 2, expected: 7, paused: true)) == nil, "a paused one takes nothing")
        #expect(why(Self.running("a", need: 7, for: Gate.growsFor + 1, held: 2, expected: 7)) == nil, "not for good")
        #expect(why(Self.running("a", need: 7, for: 30, held: 2, expected: 3)) == .memory(need: 6 * Self.gb, available: 5 * Self.gb, startsAt: 6 * Self.gb + Gate.margin), "in its first minute the whole ask")
    }

    /// T318: the order beside the gate keeps the same memory, and a number nobody can hold is none: two of them added up would end Steinra.
    @Test func whatIsSpokenForIsSaidInOneRule() {
        let run = [Self.running("new", need: 7, for: 30, held: 1, expected: 3, gpu: true), Self.running("grows", need: 7, for: 120, held: 2, expected: 6), Self.running("whole", need: 7, for: 120, held: 6, expected: 6)]
        #expect(Gate.loading(run, now: Self.t0) == [Gate.Loading(need: 7 * Self.gb, gpu: true), Gate.Loading(need: 4 * Self.gb, gpu: false)])
        #expect(Gate.expected(past: 6 * Self.gb, asked: 4 * Self.gb) == 6 * Self.gb && Gate.expected(past: nil, asked: 4 * Self.gb) == 4 * Self.gb && Gate.expected(past: nil, asked: nil) == nil)
        #expect(Gate.expected(past: .max, asked: 4 * Self.gb) == 4 * Self.gb && Gate.expected(past: .max, asked: nil) == nil, "the ledger is not read yet")
        #expect(Gate.expected(past: nil, asked: .max) == Gate.mostNeed)
    }

    @Test func aStepIsNotHeldForWhatItsOwnSuiteIsToTake() {
        let why = Gate.reasons(waiting: [Self.request("step", need: 6, inside: "suite")], running: [Self.running("suite", need: 7, for: 120, held: 2, expected: 7)], reading: Self.reading(free: 12, cpu: 50), now: Self.t0)
        #expect(why.isEmpty)
    }

    // MARK: memory on the SSD

    @Test func swapThatGrowsIsSeenAndIsOverAMinuteLater() {
        var w = SwapWatch()
        for s in stride(from: 0.0, through: 60, by: 5) { w.take(2 * Self.gb, at: Self.t0 + s) }
        #expect(!w.isSpilling && w.grown == 0, "old swap is no news")
        w.take(3 * Self.gb - 1, at: Self.t0 + 65)
        #expect(!w.isSpilling)
        w.take(4 * Self.gb, at: Self.t0 + 70)
        #expect(w.isSpilling && w.grown == 2 * Self.gb)
        w.take(nil, at: Self.t0 + 75)
        #expect(w.isSpilling, "unread is no news")
        for s in stride(from: 75.0, through: 130, by: 5) { w.take(4 * Self.gb, at: Self.t0 + s) }
        #expect(!w.isSpilling)
        w.take(5 * Self.gb, at: Self.t0 - 600)
        #expect(!w.isSpilling, "the clock set back")
    }

    @Test func nothingNewStartsWhileMemoryRunsOver() {
        var r = Self.reading(free: 24)
        r.isSpilling = true
        #expect(Gate.room(need: Self.gb, gpu: false, reading: r, loading: []) == .pressure(.warning))
        r.pressure = .critical
        #expect(Gate.room(need: Self.gb, gpu: false, reading: r, loading: []) == .pressure(.critical))
    }

    /// 04:50 on 2026-12-25: 12 GB of the disk went into swap, and the notice put it down to nobody.
    @Test func swapIsNamedWhereItIsMostOfWhatTheDiskLost() {
        let f = DiskFall.Filling(free: 17 * Self.gb, lost: 12 * Self.gb, seconds: 60)
        #expect(DiskWriter.swap(9 * Self.gb, filling: f) == .memory(bytes: 9 * Self.gb))
        #expect(DiskWriter.swap(5 * Self.gb, filling: f) == nil && DiskWriter.swap(Self.gb / 2, filling: .init(free: 1, lost: 1, seconds: 60)) == nil)
    }
}
