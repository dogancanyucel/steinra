import Foundation
import Testing
@testable import PulseCore

/// T27 (owner, 2026-11-16): agents' jobs start in the order asked, when GPU and RAM are enough
/// ("it should start and manage them when the GPU/RAM is enough"; "it waits in the queue and hands to the
/// second worker when the GPU is free").
@Suite struct GateTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let gb: UInt64 = 1 << 30
    /// The margin in GB on this platform (4 on the Mac, 2 on Windows): the memory cases below hold on both.
    static let m: UInt64 = Gate.margin / gb

    static func request(_ id: String, at offset: TimeInterval, gb need: UInt64? = nil, gpu: Bool = false,
                        child: Int32? = nil) -> GateRequest {
        GateRequest(id: id, name: id, folder: "/tmp", command: ["true"], needRAM: need.map { $0 * gb }, gpu: gpu,
                    client: JobKey(pid: 1000, started: t0), askedAt: t0 + offset,
                    child: child.map { JobKey(pid: $0, started: t0) }, via: "cli")
    }

    static func reading(freeGB: UInt64? = 24, pressure: PressureLevel = .normal, gpu: Double? = 5) -> GateReading {
        GateReading(availableRAM: freeGB.map { $0 * gb }, pressure: pressure, gpuBusy: gpu)
    }

    @Test func onlyTheFirstAskedStartsAndOnePerLook() {
        let a = Self.request("a", at: 0), b = Self.request("b", at: 1)
        #expect(Gate.next(waiting: [b, a], running: [], reading: Self.reading(), now: Self.t0 + 2) == .grant("a"))
        #expect(Gate.places(waiting: [b, a]) == ["a": 1, "b": 2])
    }

    /// T196: the clock set back an hour, every waiting job had asked "later than now" and stood as a timed one, "starts at" the
    /// moment it had asked: nothing started until the clock was back. Only a job given a time waits for one.
    @Test func aClockSetBackMakesNoWaitingJobATimedOne() {
        let back = Self.t0 - 3600
        let a = Self.request("a", at: 0), gpu = Self.request("g", at: 5, gpu: true)
        #expect(Gate.next(waiting: [a, gpu], running: [], reading: Self.reading(), now: back) == .grant("a"))
        #expect(Gate.reasons(waiting: [a, gpu], running: [], reading: Self.reading(gpu: 97), now: back)
                == ["g": .gpuBusy(percent: 97, limit: Gate.gpuLimitIdle)])
        var timed = a
        timed.startAfter = Self.t0
        #expect(Gate.reasons(waiting: [timed], running: [], reading: Self.reading(), now: back) == ["a": .timed(at: Self.t0)])
        #expect(Gate.next(waiting: [timed], running: [], reading: Self.reading(), now: Self.t0) == .grant("a"))
        // The holders of a GPU it waits for: how long it has waited is not known, so they are named.
        #expect(GPUHolders.wanted(waiting: [gpu], reasons: ["g": .gpuBusy(percent: 97, limit: 80)], now: back))
    }

    @Test func aSecondGPUJobWaitsWhileTheGPUIsBusyAndStartsWhenItIsFree() {
        let first = Gate.Running(request: Self.request("render", at: 0, gpu: true, child: 50), grantedAt: Self.t0)
        let second = Self.request("model", at: 10, gpu: true)
        let later = Self.t0 + Gate.warmup + 1
        #expect(Gate.next(waiting: [second], running: [first], reading: Self.reading(gpu: 97), now: later)
                == .wait("model", .gpuBusy(percent: 97, limit: Gate.gpuLimitBesideRender)))
        #expect(Gate.next(waiting: [second], running: [], reading: Self.reading(gpu: 3), now: later) == .grant("model"))
    }

    @Test func aGPUJobStillLoadingCountsAsBusyBeforeTheMeterShowsIt() {
        let first = Gate.Running(request: Self.request("render", at: 0, gpu: true), grantedAt: Self.t0)
        let second = Self.request("model", at: 1, gpu: true)
        #expect(Gate.next(waiting: [second], running: [first], reading: Self.reading(gpu: 2), now: Self.t0 + 5)
                == .wait("model", .gpuJobStarting))
    }

    /// T37 (owner, 2026-11-17: "80 % when idle"): desktop load alone held the GPU at 59–66 % and starved a 4 GB and a
    /// 6 GB Unreal job under the single 50 % limit. With no render running a GPU job starts under 80 %.
    @Test func desktopLoadAloneDoesNotHoldAGPUJob() {
        let job = Self.request("ue-py", at: 0, gb: 4, gpu: true)
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(gpu: 66), now: Self.t0) == .grant("ue-py"))
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(gpu: 80), now: Self.t0)
                == .wait("ue-py", .gpuBusy(percent: 80, limit: 80)))
    }

    /// Beside a running render the T30 limit stays: a render found in the process list that nobody queued counts.
    @Test func besideARenderTheGPULimitStaysFifty() {
        let job = Self.request("ue-py", at: 0, gb: 4, gpu: true)
        var beside = Self.reading(gpu: 66)
        beside.renderRunning = true
        #expect(Gate.next(waiting: [job], running: [], reading: beside, now: Self.t0)
                == .wait("ue-py", .gpuBusy(percent: 66, limit: 50)))
        beside.gpuBusy = 40
        #expect(Gate.next(waiting: [job], running: [], reading: beside, now: Self.t0) == .grant("ue-py"))
    }

    /// The gate's own GPU job counts as a render while it runs (a local model is no render in the process list); a
    /// paused one uses no GPU and does not.
    @Test func theGatesOwnGPUJobSetsTheStrictLimitUnlessPaused() {
        let model = Gate.Running(request: Self.request("model", at: 0, gpu: true), grantedAt: Self.t0)
        let job = Self.request("render", at: 10, gpu: true)
        let later = Self.t0 + Gate.warmup + 1
        #expect(Gate.next(waiting: [job], running: [model], reading: Self.reading(gpu: 66), now: later)
                == .wait("render", .gpuBusy(percent: 66, limit: 50)))
        var paused = model
        paused.paused = true
        #expect(Gate.next(waiting: [job], running: [paused], reading: Self.reading(gpu: 66), now: later) == .grant("render"))
    }

    @Test func aCPUJobDoesNotWaitForTheGPU() {
        let job = Self.request("build", at: 0)
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(gpu: 99), now: Self.t0) == .grant("build"))
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(gpu: nil), now: Self.t0) == .grant("build"))
    }

    /// T81 (owner, 2026-11-28): the 15.7 GB laptop has ~6.7 GB available, so Windows keeps 2 GB, the Mac 4 GB (T30).
    @Test func windowsKeepsTwoGBFreeTheMacFour() {
        #expect(Gate.margin(windows: true) == 2 * Self.gb && Gate.margin(windows: false) == 4 * Self.gb)
        #if os(Windows)
        #expect(Gate.margin == 2 * Self.gb)
        // A 4 GB render on the laptop starts at 6 GB available, under the 60 % cap of 15.7 GB.
        let laptop = UInt64(15.7 * Double(Self.gb))
        #expect(Gate.wanted(need: 4 * Self.gb, totalRAM: laptop) == 6 * Self.gb)
        #else
        #expect(Gate.margin == 4 * Self.gb)
        #endif
    }

    @Test func memoryNeedPlusMarginMustFitAndALoadingJobsNeedIsHeldBack() {
        let job = Self.request("trellis", at: 0, gb: 12)
        // 12 + margin needed.
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(freeGB: 12 + Self.m), now: Self.t0) == .grant("trellis"))
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(freeGB: 11 + Self.m), now: Self.t0)
                == .wait("trellis", .memory(need: 12 * Self.gb, available: (11 + Self.m) * Self.gb, startsAt: (12 + Self.m) * Self.gb)))
        let loading = Gate.Running(request: Self.request("blender", at: -5, gb: 8), grantedAt: Self.t0 - 10)
        #expect(Gate.next(waiting: [job], running: [loading], reading: Self.reading(freeGB: 20), now: Self.t0)
                == .wait("trellis", .memory(need: 12 * Self.gb, available: 12 * Self.gb, startsAt: (12 + Self.m) * Self.gb)))
        // Once it has loaded, its memory is already out of the reading.
        #expect(Gate.next(waiting: [job], running: [loading], reading: Self.reading(freeGB: 20), now: Self.t0 + Gate.warmup)
                == .grant("trellis"))
    }

    @Test func aBigJobWaitsForAtMostSixtyPercentOfTheMac() {
        // TRELLIS on the 32 GB M5: 24 + 4 = 28 GB free never happens on a busy Mac; 60 % of 32 = 19.2 GB does.
        let job = Self.request("trellis", at: 0, gb: 24)
        let mac = GateReading(availableRAM: 20 * Self.gb, pressure: .normal, gpuBusy: 5, totalRAM: 32 * Self.gb)
        #expect(Gate.next(waiting: [job], running: [], reading: mac, now: Self.t0) == .grant("trellis"))
        let busier = GateReading(availableRAM: 19 * Self.gb, pressure: .normal, gpuBusy: 5, totalRAM: 32 * Self.gb)
        #expect(Gate.next(waiting: [job], running: [], reading: busier, now: Self.t0)
                == .wait("trellis", .memory(need: 24 * Self.gb, available: 19 * Self.gb,
                                         startsAt: UInt64(Double(32 * Self.gb) * 0.6))))
    }

    @Test func undeclaredMemoryCountsAsTheDefault() {
        let job = Self.request("x", at: 0)
        #expect(job.need == Gate.defaultNeed)
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(freeGB: 3 + Self.m), now: Self.t0)
                == .wait("x", .memory(need: Gate.defaultNeed, available: (3 + Self.m) * Self.gb, startsAt: Gate.defaultNeed + Gate.margin)))
    }

    @Test func nothingStartsUnderPressureOrOnAnUnreadMac() {
        let job = Self.request("x", at: 0)
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(pressure: .warning), now: Self.t0)
                == .wait("x", .pressure(.warning)))
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(pressure: .unknown), now: Self.t0) == .wait("x", .unread))
        #expect(Gate.next(waiting: [job], running: [], reading: Self.reading(freeGB: nil), now: Self.t0) == .wait("x", .unread))
        let gpuJob = Self.request("g", at: 0, gpu: true)
        #expect(Gate.next(waiting: [gpuJob], running: [], reading: Self.reading(gpu: nil), now: Self.t0) == .wait("g", .unread))
    }

    /// T94: nothing new starts while the chip is at the hot line; under it, or unread, the other rules decide.
    @Test func nothingNewStartsWhileTheChipIsHot() {
        let job = Self.request("x", at: 0)
        var hot = Self.reading(); hot.hottestSoC = Heat.hotAt
        #expect(Gate.next(waiting: [job], running: [], reading: hot, now: Self.t0) == .wait("x", .heat(celsius: Heat.hotAt)))
        var red = hot; red.pressure = .critical
        #expect(Gate.room(need: 1, gpu: false, reading: red, loading: []) == .pressure(.critical), "memory is said first")
        var under = hot; under.hottestSoC = Heat.hotAt - 0.5
        #expect(Gate.next(waiting: [job], running: [], reading: under, now: Self.t0) == .grant("x"))
        var unread = hot; unread.hottestSoC = nil
        #expect(Gate.next(waiting: [job], running: [], reading: unread, now: Self.t0) == .grant("x"))
    }

    /// T101 (owner, 2026-12-06): while his gamer mode is on nothing new starts, however much room the Mac has — the
    /// gate's line and the run order's paused jobs (both through `room`) — and each waiting job says why.
    @Test func gamerModeHoldsEveryNewJobUntilItIsTurnedOff() {
        let a = Self.request("a", at: 0), b = Self.request("b", at: 1, gpu: true)
        let timed = GateRequest(id: "t", name: "t", folder: "/tmp", command: ["true"], needRAM: nil, gpu: false,
                                client: JobKey(pid: 1000, started: Self.t0), askedAt: Self.t0, via: "cli",
                                startAfter: Self.t0 + 3600)
        var gamer = Self.reading(); gamer.gamerMode = true
        #expect(Gate.next(waiting: [a, b], running: [], reading: gamer, now: Self.t0 + 2) == .wait("a", .gamerMode))
        let why = Gate.reasons(waiting: [a, b, timed], running: [], reading: gamer, now: Self.t0 + 2)
        #expect(why == ["a": .gamerMode, "b": .gamerMode, "t": .timed(at: Self.t0 + 3600)])
        #expect(Gate.room(need: 1, gpu: false, reading: gamer, loading: []) == .gamerMode)
        var red = gamer; red.pressure = .critical
        #expect(Gate.room(need: 1, gpu: false, reading: red, loading: []) == .gamerMode, "the owner's hold is said first")
        gamer.gamerMode = false
        #expect(Gate.next(waiting: [a, b], running: [], reading: gamer, now: Self.t0 + 2) == .grant("a"))
        #expect(Self.reading().gamerMode == false, "off unless he turns it on")
    }

    /// T36 (owner, 2026-11-17: "Pass, with a 10 min cap"): sinew-tests (6 GB) could not start at 9 GB free, and a 5 GB
    /// render that fitted waited behind it.
    @Test func aLaterJobThatFitsPassesAFirstThatDoesNot() {
        let tests = Self.request("sinew-tests", at: 0, gb: 6), render = Self.request("ue-render", at: 30, gb: 5, gpu: true)
        // 6 + margin does not fit in 5 + margin; 5 + margin does.
        let free = 5 + Self.m
        #expect(Gate.next(waiting: [tests, render], running: [], reading: Self.reading(freeGB: free), now: Self.t0 + 60)
                == .grant("ue-render"))
        let why = Gate.reasons(waiting: [tests, render], running: [], reading: Self.reading(freeGB: free), now: Self.t0 + 60)
        #expect(why == ["sinew-tests": .memory(need: 6 * Self.gb, available: free * Self.gb, startsAt: (6 + Self.m) * Self.gb)])
    }

    /// Owner, 2026-12-14 ("eger musaitse ram gpu baslasin"): a job that fits starts however long the first has waited,
    /// whatever it waits for, and whatever its size. T36's 10 min cap and T132's 8 GB / 30 min window held Sinew's 6 GB
    /// capture behind nw-p2-export's 19.2 GB line for 30 min.
    @Test func aJobThatFitsStartsHoweverLongTheFirstHasWaited() {
        let hours = Self.t0 + 3 * 3600
        let head = Self.request("nw-p2-export", at: 0, gb: 20), bake = Self.request("bake", at: 30, gb: 9)
        #expect(Gate.next(waiting: [head, bake], running: [], reading: Self.reading(freeGB: 9 + Self.m), now: hours) == .grant("bake"))
        let render = Self.request("ue-render", at: 0, gb: 6, gpu: true), tests = Self.request("tests", at: 30, gb: 2)
        #expect(Gate.reasons(waiting: [render, tests], running: [], reading: Self.reading(freeGB: 24, gpu: 99), now: hours)["tests"] == nil,
                "behind a first waiting for the GPU too")
        // A later job that does not fit keeps its own reason.
        let huge = Self.request("huge", at: 40, gb: 20), free = 9 + Self.m
        #expect(Gate.reasons(waiting: [head, huge], running: [], reading: Self.reading(freeGB: free), now: hours)["huge"]
                == .memory(need: 20 * Self.gb, available: free * Self.gb, startsAt: (20 + Self.m) * Self.gb))
    }

    @Test func eachWaitingRowGetsItsOwnReason() {
        let first = Self.request("a", at: 0, gb: 12), gpuJob = Self.request("b", at: 1, gb: 2, gpu: true)
        let small = Self.request("c", at: 2, gb: 2)
        let why = Gate.reasons(waiting: [first, gpuJob, small], running: [], reading: Self.reading(freeGB: 9, gpu: 97),
                               now: Self.t0 + 5)
        #expect(why == ["a": .memory(need: 12 * Self.gb, available: 9 * Self.gb, startsAt: (12 + Self.m) * Self.gb), "b": .gpuBusy(percent: 97, limit: Gate.gpuLimitIdle)])
        #expect(Gate.next(waiting: [first, gpuJob, small], running: [], reading: Self.reading(freeGB: 9, gpu: 97),
                          now: Self.t0 + 5) == .grant("c"))
    }

    @Test func wantedIsTheNeedPlusTheMarginCappedAtSixtyPercent() {
        #expect(Gate.wanted(need: 6 * Self.gb, totalRAM: 32 * Self.gb) == (6 + Self.m) * Self.gb)
        #expect(Gate.wanted(need: 24 * Self.gb, totalRAM: 32 * Self.gb) == UInt64(Double(32 * Self.gb) * 0.6))
        #expect(Gate.wanted(need: 6 * Self.gb, totalRAM: nil) == (6 + Self.m) * Self.gb)
    }

    @Test func emptyLineIsIdle() {
        #expect(Gate.next(waiting: [], running: [], reading: Self.reading(), now: Self.t0) == .idle)
    }

    @Test func stateIsStaleWhenSteinraStoppedWriting() {
        let s = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        #expect(s.isFresh(now: Self.t0 + 5))
        #expect(!s.isFresh(now: Self.t0 + GateState.staleAfter))
    }

    @Test func waitReasonsSurviveTheFile() throws {
        let s = GateState(time: Self.t0, availableRAM: 3, pressure: .warning, gpuBusy: 40,
                          waiting: [.init(id: "a", name: "a", place: 1, wait: .memory(need: 5, available: 3)),
                                    .init(id: "b", name: "b", place: 2, wait: .gpuJobStarting, need: 5, startsAt: 9),
                                    .init(id: "g", name: "g", place: 3, wait: .gamerMode)],
                          running: [.init(id: "c", name: "c", pid: 9, gpu: true, needRAM: 4, grantedAt: Self.t0, paused: false)])
        let back = try JSONDecoder().decode(GateState.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        // A memory wait written before it carried its start line (T39) still reads.
        let old = #"{"memory":{"need":5,"available":3}}"#
        #expect(try JSONDecoder().decode(GateWait.self, from: Data(old.utf8)) == .memory(need: 5, available: 3))
    }

    // MARK: - The memory ask (T39, 2026-11-18)

    @Test func aMemoryAskThatIsNoAmountOrCanNeverFitIsRefused() {
        let mac: UInt64 = 32 * Self.gb
        #expect(Gate.ramProblem(gb: 8, physical: mac) == nil)
        let exact = Double(32 - Self.m)
        #expect(Gate.ramProblem(gb: exact, physical: mac) == nil, "the ask plus the headroom is exactly the Mac")
        #expect(Gate.ramProblem(gb: exact + 0.5, physical: mac) == .neverFits(physical: mac))
        #expect(Gate.ramProblem(gb: 5000, physical: mac) == .notAnAmount)
        #expect(Gate.ramProblem(gb: 0, physical: mac) == .notAnAmount)
        #expect(Gate.ramProblem(gb: -2, physical: mac) == .notAnAmount)
        #expect(Gate.ramProblem(gb: .nan, physical: mac) == .notAnAmount)
    }

    /// T105 (owner 2026-12-05): job 107 asked 3 GB and waited 2 h at 3.9 GB free for need + margin while the laptop sat
    /// idle. An idle, cool machine starts a job once its need is free; busy, warm, unread or a job still loading keeps
    /// the margin; a hot machine starts nothing.
    @Test func anIdleCoolMachineStartsAJobWithoutTheMarginAndAHotOneStartsNone() {
        let job = Self.request("107", at: 0, gb: 3, gpu: true)
        func reading(cpu: Double? = 8, gpu: Double? = 2, celsius: Double? = 54, freeGB: UInt64 = 3) -> GateReading {
            GateReading(availableRAM: freeGB * Self.gb + Self.gb / 2, pressure: .normal, gpuBusy: gpu, totalRAM: 16 * Self.gb,
                        cpuBusy: cpu, celsius: celsius)
        }
        let now = Self.t0 + 1
        #expect(Gate.next(waiting: [job], running: [], reading: reading(), now: now) == .grant("107"))
        let held = GateWait.memory(need: 3 * Self.gb, available: 3 * Self.gb + Self.gb / 2, startsAt: (3 + Self.m) * Self.gb)
        #expect(Gate.next(waiting: [job], running: [], reading: reading(cpu: 45), now: now) == .wait("107", held), "CPU busy")
        #expect(Gate.next(waiting: [job], running: [], reading: reading(gpu: 25), now: now) == .wait("107", held), "GPU busy")
        #expect(Gate.next(waiting: [job], running: [], reading: reading(celsius: 80), now: now) == .wait("107", held), "warm")
        #expect(Gate.next(waiting: [job], running: [], reading: reading(cpu: nil), now: now) == .wait("107", held),
                "an unread CPU is never idle (the Mac until it passes one)")
        #expect(Gate.next(waiting: [job], running: [], reading: reading(celsius: nil), now: now) == .wait("107", held))
        #expect(Gate.next(waiting: [job], running: [], reading: reading(freeGB: 2), now: now)
                == .wait("107", .memory(need: 3 * Self.gb, available: 2 * Self.gb + Self.gb / 2, startsAt: 3 * Self.gb)),
                "idle still waits for the job's own need")
        #expect(Gate.room(need: 3 * Self.gb, gpu: false, reading: reading(), loading: [.init(need: 0, gpu: false)]) != nil,
                "a job still loading: the margin holds")
        // T116: `celsius` is the idle start's alone; the heat hold is `Heat`'s, on `hottestSoC` (Windows passes both).
        #expect(Gate.next(waiting: [job], running: [], reading: reading(celsius: 91, freeGB: 12), now: now) == .grant("107"))
        #expect(Gate.idle(reading(), loading: []) && !Gate.idle(reading(cpu: 30), loading: []))
    }
}
