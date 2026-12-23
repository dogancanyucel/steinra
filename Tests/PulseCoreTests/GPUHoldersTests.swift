import Foundation
import Testing
@testable import PulseCore

/// T82: who holds the GPU, from two reads of each process's accumulated GPU time.
@Suite struct GPUHoldersTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let s: UInt64 = 1_000_000_000

    func reading(_ at: TimeInterval, _ nanos: [Int32: UInt64]) -> GPUHolders.Reading {
        GPUHolders.Reading(at: Self.t0 + at, gpuNanos: nanos,
                           names: [168: "WindowServer", 4120: "Blender", 700: "Chrome", 900: "Photos", 50: "burn"])
    }

    @Test func sharesAreTheGPUTimeOverTheSpanBiggestFirstAndNoiseLeftOut() throws {
        // Over 5 s: Blender 4.1 s, WindowServer 0.3 s, Chrome 0.05 s (1 %, noise).
        let before = reading(0, [4120: 10 * Self.s, 168: 50 * Self.s, 700: 2 * Self.s])
        let after = reading(5, [4120: 10 * Self.s + 4_100_000_000, 168: 50 * Self.s + 300_000_000, 700: 2 * Self.s + 50_000_000])
        let holders = try #require(GPUHolders.between(before, after))
        #expect(holders.map(\.name) == ["Blender", "WindowServer"])
        #expect(abs(holders[0].percent - 82) < 0.001 && abs(holders[1].percent - 6) < 0.001)
        #expect(GPUHolders.line(holders) == "Blender 82 % (pid 4120), WindowServer 6 % (pid 168)")
    }

    @Test func aProcessNewInTheSpanCountsAllItsTimeAndAClosedConnectionIsLeftOut() throws {
        // burn started inside the span (absent before); WindowServer's total fell (a connection closed): unknown.
        let before = reading(0, [168: 50 * Self.s])
        let after = reading(5, [50: 2 * Self.s, 168: 40 * Self.s])
        let holders = try #require(GPUHolders.between(before, after))
        #expect(holders.map(\.name) == ["burn"] && abs(holders[0].percent - 40) < 0.001)
    }

    @Test func atMostThreeAreNamedAndOneShareIsCappedAtTheWholeGPU() throws {
        let before = reading(0, [:])
        // Parallel queues can add up past the span: one process never reads above 100 %.
        let after = reading(5, [4120: 7 * Self.s, 168: 1 * Self.s, 700: 1 * Self.s / 2, 900: 1 * Self.s / 4])
        let holders = try #require(GPUHolders.between(before, after))
        #expect(holders.map(\.pid) == [4120, 168, 700])
        #expect(holders[0].percent == 100)
    }

    @Test func readsTooFarApartOrOutOfOrderSayUnknownNotNobody() {
        let before = reading(0, [4120: 0])
        #expect(GPUHolders.between(before, reading(GPUHolders.maxGap + 1, [4120: 20 * Self.s])) == nil)
        #expect(GPUHolders.between(before, reading(0, [4120: 20 * Self.s])) == nil)
        #expect(GPUHolders.between(reading(5, [:]), before) == nil)
        // Comparable but idle: nobody, which is not the same answer.
        #expect(GPUHolders.between(before, reading(5, [4120: 0])) == [])
    }

    /// T196: the last cast that could end `steinra status`, the MCP server and a waiting job's client: the shares they print
    /// come from state.json, which any program can write (T202 held every other number in it).
    @Test func aShareNoWholeNumberFitsIsAQuestionMark() {
        #expect(GPUHolders.line([GPUHolder(pid: 7, name: "x", percent: 1e300)]) == "x ? % (pid 7)")
    }

    func request(_ id: String, gpu: Bool, askedAgo: TimeInterval, now: Date, startAfter: Date? = nil) -> GateRequest {
        GateRequest(id: id, name: id, folder: "/tmp", command: ["true"], needRAM: nil, gpu: gpu,
                    client: JobKey(pid: 1, started: Self.t0), askedAt: now - askedAgo, via: "cli", startAfter: startAfter)
    }

    @Test func onlyAGPUJobWaitingTenMinutesForTheGPUItselfPaysForARead() {
        let now = Self.t0 + 86_400
        let busy = GateWait.gpuBusy(percent: 97, limit: 80)
        #expect(GPUHolders.wanted(waiting: [request("a", gpu: true, askedAgo: 600, now: now)], reasons: ["a": busy], now: now))
        #expect(!GPUHolders.wanted(waiting: [request("a", gpu: true, askedAgo: 599, now: now)], reasons: ["a": busy], now: now))
        // Waiting for memory, or not a GPU job: the GPU's holder is not its answer.
        #expect(!GPUHolders.wanted(waiting: [request("a", gpu: true, askedAgo: 3600, now: now)],
                                   reasons: ["a": .memory(need: 1, available: 0)], now: now))
        #expect(!GPUHolders.wanted(waiting: [request("a", gpu: false, askedAgo: 3600, now: now)], reasons: ["a": busy], now: now))
        // A timed job asked last night waits from its time (T44), not from its asking.
        let timed = request("t", gpu: true, askedAgo: 36_000, now: now, startAfter: now - 300)
        #expect(!GPUHolders.wanted(waiting: [timed], reasons: ["t": busy], now: now))
    }

    @Test func aStateWrittenBeforeTheFieldReadsAsNoHolders() throws {
        let old = #"{"time":0,"pressure":1,"waiting":[],"running":[]}"#
        let state = try JSONDecoder().decode(GateState.self, from: Data(old.utf8))
        #expect(state.gpuHolders == nil)
    }
}
