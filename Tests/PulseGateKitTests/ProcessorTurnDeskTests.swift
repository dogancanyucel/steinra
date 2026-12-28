import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit

/// T269, the gate's look: who counts as working on the processor, and what the state says of a job that takes its turn.
@Suite struct ProcessorTurnDeskTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let folder = TestFolder("gate-turn")
    var files: GateFiles { GateFiles(root: folder.url) }
    let full = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4, totalRAM: 32 << 30, cpuBusy: 97)

    func ask(_ id: String, at offset: TimeInterval, child: Int32? = nil, name: String? = nil) throws {
        try files.ask(GateRequest(id: id, name: name ?? "job-\(id)", folder: "/p", command: ["true"], needRAM: 1 << 30, gpu: false,
                                  client: JobKey(pid: 100, started: Self.t0), askedAt: Self.t0 + offset, child: child.map { JobKey(pid: $0, started: Self.t0) }, via: "cli"))
    }
    /// "aa" runs since ten minutes, "bb" asks now.
    func oneRunsOneAsks() throws {
        try ask("aa", at: -600, child: 7, name: "suite")
        try files.write(grant: GateGrant(id: "aa", grantedAt: Self.t0 - 600))
        try ask("bb", at: 0)
    }
    func look(_ cpuOf: ((Int32) -> Double?)?, runs: @escaping (GateRequest) -> [Double] = { _ in [] }, after: TimeInterval = 5, reading: GateReading? = nil) -> GateDesk.Look {
        GateDesk.look(files: files, reading: reading ?? full, now: Self.t0 + after, paused: [], cpuOf: cpuOf, runs: runs) { _ in true }
    }

    @Test func aJobWaitsForTheOneThatWorks() throws {
        try oneRunsOneAsks()
        let held = look { $0 == 7 ? 310 : nil }
        #expect(held.granted.isEmpty && held.state.waiting.first?.wait == .cpuBusy(percent: 97, behind: "suite"))
        #expect(look { _ in nil }.granted.isEmpty, "not known yet is not idle")
        #expect(look { _ in 99.9 }.granted == ["bb"], "under one core its end would make no room")
    }

    @Test func aJobJustStartedCountsBeforeItsLoadShows() throws {
        try ask("aa", at: 0, child: 7)
        try files.write(grant: GateGrant(id: "aa", grantedAt: Self.t0))
        try ask("bb", at: 1)
        #expect(look({ _ in 3 }, after: Gate.warmup - 1).granted.isEmpty)
        #expect(look({ _ in 3 }, after: Gate.warmup).granted == ["bb"])
    }

    /// The job just let in is one that works: the rows behind it are told so at the same look.
    @Test func theRestIsToldOfTheOneJustLetIn() throws {
        for (n, id) in ["aa", "bb"].enumerated() { try ask(id, at: Double(n)) }
        let look = look { _ in nil }
        #expect(look.granted == ["aa"] && look.state.waiting.first?.wait == .cpuBusy(percent: 97, behind: "job-aa"))
    }

    @Test func aJobKnownToBeShortPassesALongOne() throws {
        try oneRunsOneAsks()
        #expect(look({ _ in 300 }, runs: { $0.id == "bb" ? [30, Gate.shortRun + 1, 300] : [] }).granted.isEmpty)
        #expect(look({ _ in 300 }, runs: { $0.id == "bb" ? [30, 30] : [] }).granted.isEmpty, "two short runs are no rule (T351)")
        #expect(look({ _ in 300 }, runs: { $0.id == "bb" ? [30, Gate.shortRun, 300] : [] }).granted == ["bb"])
    }

    /// An app that says nothing of its jobs' use (Windows until its own keeper does) holds nobody for the processor.
    @Test func withoutTheJobsUseNobodyIsHeld() throws {
        try oneRunsOneAsks()
        #expect(look(nil).granted == ["bb"])
        try ask("cc", at: 1)
        let next = look(nil, after: 6)
        #expect(next.granted == ["cc"])
    }

    /// An older `steinra`, in a chat open since before, reads this file too: a word it does not know in `wait` made the whole state unreadable, and it took
    /// Steinra for gone while its job waited.
    @Test func theStateSaysItInAWordAnOlderCommandKnows() throws {
        try oneRunsOneAsks()
        _ = look { _ in 300 }
        let data = try Data(contentsOf: folder.url.appendingPathComponent("state.json"))
        let waiting = try #require(((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["waiting"] as? [[String: Any]])?.first)
        let wait = try #require(waiting["wait"] as? [String: Any])
        #expect(Array(wait.keys) == ["nearLine"] && (wait["nearLine"] as? [String: Any])?["first"] as? String == "suite")
        #expect(waiting["cpuBusy"] as? Double == 97)
        let read = try #require(files.state())
        #expect(read.waiting.first?.wait == .cpuBusy(percent: 97, behind: "suite") && read.cpuBusy == 97)
        // And a wait for the first in line stays that.
        #expect(GateState.Waiting(id: "x", name: "x", place: 1, wait: .nearLine(first: "a", gap: 0)).wait == .nearLine(first: "a", gap: 0))
    }

    @Test func agentsAreToldWhomTheyWaitFor() throws {
        #expect(GateText.describe(.cpuBusy(percent: 97.4, behind: "suite"))
                == "the processor is 97 % busy and suite works on it — starts once that ends or the processor is under 85 %; held at most 30 min")
        try oneRunsOneAsks()
        let said = GateText.status(look { _ in 300 }.state, running: true, now: Self.t0 + 5)
        #expect(said.contains("processor: 97 % busy — full, jobs without --gpu take turns"), "\(said)")
        #expect(said.contains("the processor is 97 % busy and suite works on it"), "\(said)")
        let calm = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4, cpuBusy: 20)
        #expect(GateText.status(look({ _ in 300 }, reading: calm).state, running: true, now: Self.t0 + 5).contains("processor: 20 % busy\n"))
    }

    @Test func aStepSaysWhichJobItWasAskedIn() {
        #expect(GateClient.askedIn([Gate.insideVariable: "2c5b11f1-42e2-41e0-b8e5-e350942546c1"]) == "2c5b11f1-42e2-41e0-b8e5-e350942546c1")
        #expect(GateClient.askedIn([:]) == nil && GateClient.askedIn([Gate.insideVariable: "../grants/x"]) == nil)
    }
}
