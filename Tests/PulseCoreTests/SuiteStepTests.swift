import Foundation
import Testing
@testable import PulseCore

/// T280 (reported by a session whose suite waited behind itself, 2026-12-24): a `steinra run` inside a job of the gate's is a step of that job. The memory kept for a suite that has just
/// started was kept from its own first step too, and with a job near its start in line the suite stood still for ten minutes, holding the memory that one waited for.
@Suite struct SuiteStepTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let gb: UInt64 = 1 << 30
    /// What a job of 1 GB starts at.
    static let start = gb + Gate.margin

    static func request(_ id: String, need: UInt64 = 1, gpu: Bool = false, inside: String? = nil, at offset: TimeInterval = 0) -> GateRequest {
        GateRequest(id: id, name: "job-" + id, folder: "/tmp", command: ["true"], needRAM: need * gb, gpu: gpu,
                    client: JobKey(pid: 1000, started: t0), askedAt: t0 + offset, via: "cli", inside: inside)
    }
    /// - ago: how long it ran at `t0`; under `Gate.warmup` its ask is kept from the others.
    static func running(_ id: String, need: UInt64 = 4, gpu: Bool = false, inside: String? = nil, ago: TimeInterval = 10) -> Gate.Running {
        Gate.Running(request: request(id, need: need, gpu: gpu, inside: inside), grantedAt: t0 - ago)
    }
    static func reading(_ free: UInt64, gpu: Double = 5, cpu: Double = 60) -> GateReading {
        GateReading(availableRAM: free, pressure: .normal, gpuBusy: gpu, totalRAM: 32 * gb, cpuBusy: cpu, celsius: 50)
    }
    static func why(_ waiting: [GateRequest], _ running: [Gate.Running], _ reading: GateReading, near: Gate.NearLine? = nil, owners: Gate.First = Gate.First()) -> [String: GateWait] {
        Gate.reasons(waiting: waiting, running: running, reading: reading, now: t0 + 5, nearLine: near, owners: owners)
    }
    static func short(of start: UInt64, held: UInt64) -> GateWait { .memory(need: gb, available: start > held ? start - held : 0, startsAt: start) }

    @Test func theMemoryKeptForASuiteIsItsSteps() {
        let suite = Self.running("suite"), step = Self.request("step", inside: "suite"), other = Self.request("other", at: 1), held = 4 * Self.gb
        #expect(Self.why([step, other], [suite], Self.reading(Self.start)) == ["other": Self.short(of: Self.start, held: held)])
        #expect(Self.why([step], [suite], Self.reading(Self.start - 1))["step"] != nil, "what lies in memory counts for a step as for any other")
        // A step of a step, a suite that is over, and a file that names itself.
        let part = Self.running("part", need: 2, inside: "suite")
        #expect(Self.why([Self.request("step", inside: "part")], [suite, part], Self.reading(Self.start)).isEmpty)
        #expect(Self.why([Self.request("step", inside: "gone")], [suite], Self.reading(Self.start)) == ["step": Self.short(of: Self.start, held: held)])
        #expect(Self.why([Self.request("step", inside: "step")], [suite], Self.reading(Self.start)) == ["step": Self.short(of: Self.start, held: held)])
    }

    /// What another step has just begun to take is not there for this one.
    @Test func aStepWaitsForWhatIsKeptForItsSisters() {
        let suite = Self.running("suite"), one = Self.running("one", need: 1, inside: "suite")
        #expect(Self.why([Self.request("two", inside: "suite")], [suite, one], Self.reading(Self.start)) == ["two": Self.short(of: Self.start, held: Self.gb)])
        #expect(Self.why([Self.request("two", inside: "suite")], [suite, one], Self.reading(Self.start + Self.gb)).isEmpty)
    }

    @Test func aStepOnTheGPUIsNotHeldForItsOwnSuite() {
        let step = Self.request("step", gpu: true, inside: "suite"), other = Self.request("other", gpu: true, at: 1), room = Self.start + 4 * Self.gb
        #expect(Self.why([step, other], [Self.running("suite", gpu: true)], Self.reading(room)) == ["other": .gpuJobStarting])
        // The suite is the render that a second one would only share the GPU with, and its step is no second one.
        #expect(Self.why([step, other], [Self.running("suite", gpu: true, ago: 600)], Self.reading(room, gpu: 60)) == ["other": .gpuBusy(percent: 60, limit: Gate.gpuLimitBesideRender)])
    }

    /// The idle start (T105) wants nothing loading beside a job, and its own suite is not beside it.
    @Test func theLineAStepIsToldIsTheOneItIsJudgedBy() {
        let suite = Self.running("suite"), quiet = Self.reading(Self.gb, cpu: 5), step = Self.request("step", inside: "suite")
        #expect(Self.why([step], [suite], quiet).isEmpty)
        #expect(Gate.startsAt(step, reading: quiet, running: [suite], now: Self.t0 + 5) == Self.gb && Gate.startsAt(Self.request("other"), reading: quiet, running: [suite], now: Self.t0 + 5) == Self.start)
    }

    /// T133 holds a later job for the first in line, so that the first's room is not taken. A part of a running suite takes no more than that suite has had its turn for.
    @Test func aPartOfARunningSuiteIsHeldForNobodysApproach() {
        let suite = Self.running("suite", need: 8, ago: 600), first = Self.request("first", need: 18), reading = Self.reading(18 * Self.gb), near = Gate.NearLine(first: "first", since: Self.t0)
        func held(_ later: GateRequest) -> (begins: Bool, waits: Bool) {
            (Gate.nearLine(previous: nil, waiting: [first, later], running: [suite], reading: reading, now: Self.t0 + 5) != nil, Self.why([first, later], [suite], reading, near: near)[later.id] != nil)
        }
        let part = held(Self.request("part", need: 8, inside: "suite", at: 1))
        #expect(!part.begins)
        #expect(!part.waits)
        #expect(held(Self.request("other", need: 8, at: 1)) == (true, true))
        #expect(held(Self.request("more", need: 9, inside: "suite", at: 1)) == (true, true), "it asks for more than its suite did")
        #expect(held(Self.request("render", need: 8, gpu: true, inside: "suite", at: 1)) == (true, true), "its suite did not ask for the GPU")
    }

    /// Nor for the project the owner put first (T209), whose job waits for the memory that suite holds.
    @Test func norForTheProjectPutFirst() {
        let suite = Self.running("suite", ago: 600), his = Self.request("his", need: 18), owners = Gate.First(ids: ["his"], since: Self.t0)
        let why = Self.why([his, Self.request("part", inside: "suite", at: 1), Self.request("other", at: 1)], [suite], Self.reading(8 * Self.gb), owners: owners)
        #expect(Set(why.keys) == ["his", "other"])
        guard case .nearLine(first: "job-his", _) = why["other"] else { Issue.record("held for his: \(why)"); return }
    }
}
