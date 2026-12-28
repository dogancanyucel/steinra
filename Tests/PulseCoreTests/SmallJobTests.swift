import Foundation
import Testing
@testable import PulseCore

/// T286 (owner, 2026-12-24: yes): a small job starts beside a big one of the gate's though memory is full, while Windows makes room by squeezing what lies unused.
@Suite struct SmallJobTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func gb(_ x: Double) -> UInt64 { UInt64(x * Double(1 << 30)) }

    static func request(_ id: String, _ need: Double = 1.2, gpu: Bool = false, inside: String? = nil, at: TimeInterval = 0) -> GateRequest {
        GateRequest(id: id, name: id, folder: "/tmp", command: ["true"], needRAM: gb(need), gpu: gpu, client: JobKey(pid: 1000, started: t0), askedAt: t0 + at, via: "cli", inside: inside)
    }
    static func running(_ id: String, _ need: Double, since: TimeInterval = 900, paused: Bool = false) -> Gate.Running {
        Gate.Running(request: request(id, need, at: -since), grantedAt: t0 - since, paused: paused)
    }
    /// The laptop on 2026-12-24 at 18:50: 1 GB available beside a test of 6.2, the processor at 13 %.
    static func reading(takesSmall: Bool = true, pressure: PressureLevel = .normal, promise: UInt64? = gb(8), cpu: Double = 13, celsius: Double = 60, gamer: Bool = false) -> GateReading {
        .windows(availableRAM: gb(1), pressure: pressure, gpuBusy: 1, totalRAM: gb(15.7), renderRunning: true, cpuBusy: cpu, celsius: celsius, gamerMode: gamer, commitFree: promise,
                 takesSmall: takesSmall)
    }
    static func why(_ waiting: [GateRequest], _ running: [Gate.Running], _ reading: GateReading = reading(), working: Set<String> = [],
                    small: Set<String> = ["small", "other", "suite", "step"]) -> [String: GateWait] {
        Gate.reasons(waiting: waiting, running: running, reading: reading, now: t0, turns: Gate.Turns(working: working, small: small))
    }
    static let test = running("test", 6.2)
    static let forMemory = GateWait.memory(need: gb(1.2), available: gb(1), startsAt: gb(1.2) + Gate.margin)

    @Test func aSmallJobStartsBesideABigOneThoughMemoryIsFull() {
        let small = Self.request("small")
        #expect(Self.why([small], [Self.test]).isEmpty)
        #expect(Self.why([small], [Self.test], Self.reading(takesSmall: false)) == ["small": Self.forMemory], "as before, and as on the Mac")
        #expect(!GateReading(availableRAM: 1, pressure: .normal, gpuBusy: 1).takesSmall)
        #expect(Gate.next(waiting: [small], running: [Self.test], reading: Self.reading(), now: Self.t0, turns: Gate.Turns(small: ["small"])) == .grant("small"))
        #expect(Gate.next(waiting: [small], running: [Self.test], reading: Self.reading(), now: Self.t0) == .wait("small", Self.forMemory), "nobody said that it is small")
    }

    @Test func whatIsNotSmallWaitsForRoomAsEver() {
        #expect(Self.why([Self.request("small")], [Self.test], small: []) == ["small": Self.forMemory], "its earlier runs held more")
        #expect(Self.why([Self.request("small", gpu: true)], [Self.test]) == ["small": Self.forMemory])
    }

    @Test func oneSmallJobAtATime() {
        let small = Self.request("small"), other = Self.request("other", at: 1)
        #expect(Self.why([small], [Self.test, Self.running("other", 1)]) == ["small": Self.forMemory])
        #expect(Self.why([small], [Self.test, Self.running("other", 1, paused: true)]) == ["small": Self.forMemory], "paused by the conductor, it is to go on first")
        #expect(Gate.next(waiting: [other, small], running: [Self.test], reading: Self.reading(), now: Self.t0, turns: Gate.Turns(small: ["small", "other"])) == .grant("small"))
        #expect(Self.why([other], [Self.test, Self.running("small", 1.2, since: 0)]) == ["other": Self.forMemoryWhileLoading(1.2)])
    }
    /// What the job just let in is about to take is kept from the free memory for its first minute.
    static func forMemoryWhileLoading(_ need: Double) -> GateWait { .memory(need: gb(1.2), available: gb(1) > gb(need) ? gb(1) - gb(need) : 0, startsAt: gb(1.2) + Gate.margin) }

    @Test func noneWhileAnotherStillLoads() {
        #expect(Self.why([Self.request("small")], [Self.running("test", 6.2, since: 59)]) == ["small": Self.forMemoryWhileLoading(6.2)])
        #expect(Self.why([Self.request("small")], [Self.running("test", 6.2, since: 60)]).isEmpty)
    }

    /// Where his own programs fill the memory the margin is theirs, and the conductor never eases off the only job.
    @Test func onlyBesideABigJobThatWorks() {
        #expect(Self.why([Self.request("small")], []) == ["small": Self.forMemory])
        #expect(Self.why([Self.request("small")], [Self.running("test", 6.2, paused: true)]) == ["small": Self.forMemory])
    }

    @Test func whatHoldsEveryJobHoldsItToo() {
        let small = Self.request("small")
        #expect(Self.why([small], [Self.test], Self.reading(pressure: .critical)) == ["small": .pressure(.critical)])
        #expect(Self.why([small], [Self.test], Self.reading(celsius: Heat.hotAt)) == ["small": .heat(celsius: Heat.hotAt)])
        #expect(Self.why([small], [Self.test], Self.reading(gamer: true)) == ["small": .gamerMode])
        #expect(Self.why([small], [Self.test], Self.reading(cpu: 97), working: ["test"]) == ["small": .cpuBusy(percent: 97, behind: "test")])
        // What Windows can still promise: squeezing makes no more of it.
        let least = Self.gb(1.2) + Gate.promiseMargin
        #expect(Self.why([small], [Self.test], Self.reading(promise: least)).isEmpty)
        #expect(Self.why([small], [Self.test], Self.reading(promise: least - 1)) == ["small": Self.forMemory])
        #expect(Self.why([small], [Self.test], Self.reading(promise: nil)) == ["small": Self.forMemory], "unread is not room")
    }

    /// A step asked in a running job is that one's own: held for it, the two would wait for each other.
    @Test func aStepStartsInItsOwnSuite() {
        #expect(Self.why([Self.request("step", inside: "test")], [Self.running("test", 6.2, since: 5)]).isEmpty, "the big one is its own suite, still loading")
        #expect(Self.why([Self.request("step", inside: "suite")], [Self.test, Self.running("suite", 1.5)]).isEmpty, "its suite is the small one let in")
        #expect(Self.why([Self.request("step", inside: "suite")], [Self.test, Self.running("suite", 1.5), Self.running("other", 1)]) == ["step": Self.forMemory])
    }

    /// The other half of the owner's yes: should memory strain, the small one goes first, and the big one is left alone.
    @Test func strainedMemoryEasesOffTheSmallJobFirst() {
        func job(_ pid: Int32, _ age: TimeInterval, _ held: Double) -> Conductor.Job {
            Conductor.Job(key: JobKey(pid: pid, started: Self.t0 - age), place: nil, cpu: 100, bytes: Self.gb(held))
        }
        let jobs = [job(1, 900, 6.2), job(2, 20, 1.2)], small = jobs[1].key
        var c = Conductor()
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0) == .slow(small))
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0 + 30) == .pause(small))
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0 + 90) == nil)
    }
}
