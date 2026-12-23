import Foundation
import Testing
@testable import PulseCore

/// T95: a gate job asked without `--gpu` that used the GPU anyway counts as a GPU job.
@Suite struct GPUUseTests {
    static let s: UInt64 = 1_000_000_000

    /// 500 = `steinra run`'s job (heavy-run.sh) → 510 python; 600 = another job → 610 its Metal start-up;
    /// 168 = WindowServer, under launchd, in no job.
    static let parents: [Int32: Int32] = [500: 400, 510: 500, 600: 400, 610: 600, 620: 600, 168: 1, 400: 1]

    func seen(_ nanos: [Int32: UInt64], jobs: [String: Int32] = ["lora": 500, "build": 600]) -> Set<String> {
        GPUUse.seen(jobs: jobs, reading: GPUHolders.Reading(at: Date(), gpuNanos: nanos, names: [:])) { Self.parents[$0] }
    }

    @Test func aJobWhoseGrandchildUsedTheGPUIsSeenAndAStartUpIsNot() {
        #expect(seen([510: 30 * Self.s, 610: Self.s / 2, 168: 9_000 * Self.s]) == ["lora"])
    }

    /// T223: a job stood 10 levels under its session on 2026-12-22; past 12 its GPU use was nobody's.
    @Test func aGPUUserDeepInTheTreeIsItsJobs() {
        let seen = GPUUse.seen(jobs: ["job": 100], reading: GPUHolders.Reading(at: Date(), gpuNanos: [130: GPUUse.seenAfter], names: [:])) { $0 > 100 ? $0 - 1 : nil }
        #expect(seen == ["job"])
    }

    @Test func theTimeOfAllAJobsProcessesIsAddedUp() {
        #expect(seen([610: 2 * Self.s, 620: 2 * Self.s]) == ["build"])
        #expect(seen([610: 2 * Self.s]).isEmpty)
    }

    @Test func aGPUUserUnderNoJobOrWithAGoneParentCountsForNone() {
        #expect(seen([168: 9_000 * Self.s, 777: 50 * Self.s]).isEmpty)
        #expect(seen([510: 30 * Self.s], jobs: [:]).isEmpty)
    }

    @Test func aRunningJobSeenOnTheGPUHoldsAGPUJobToTheLimitBesideARender() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func request(_ id: String, gpu: Bool) -> GateRequest {
            GateRequest(id: id, name: id, folder: "/tmp", command: ["x"], needRAM: 2 << 30, gpu: gpu,
                        client: JobKey(pid: 1, started: t0), askedAt: t0, via: "cli")
        }
        let reading = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 60)
        let perf = request("perf", gpu: true)
        let quiet = Gate.Running(request: request("lora", gpu: false), grantedAt: t0)
        var onGPU = quiet
        onGPU.gpuSeen = true
        // Alone, the 60 % GPU is under the idle limit: the GPU job starts.
        #expect(Gate.next(waiting: [perf], running: [quiet], reading: reading, now: t0 + 120) == .grant("perf"))
        #expect(Gate.next(waiting: [perf], running: [onGPU], reading: reading, now: t0 + 120)
                == .wait("perf", .gpuBusy(percent: 60, limit: Gate.gpuLimitBesideRender)))
    }

    @Test func aStateWrittenBeforeReadsAsNotSeen() throws {
        let old = #"{"id":"a","name":"a","gpu":false,"needRAM":1,"grantedAt":0,"paused":false}"#
        #expect(try JSONDecoder().decode(GateState.Job.self, from: Data(old.utf8)).gpuSeen == nil)
    }
}
