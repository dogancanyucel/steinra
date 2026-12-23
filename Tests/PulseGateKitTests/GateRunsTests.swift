import Foundation
import Testing
@testable import PulseCore
@testable import PulseGateKit

/// T226: the clock behind "about 6m left": how long each gate job worked, and the line it leaves in the ledger.
@Suite struct GateRunsTests {
    static let t0 = Date(timeIntervalSince1970: 1_798_000_000)
    static func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    static func job(_ id: String, pid: Int32? = 9, granted: Double = 0, paused: Bool = false) -> GateState.Job {
        .init(id: id, name: "suite", pid: pid, gpu: false, needRAM: 1, grantedAt: at(granted), paused: paused, folder: "/p")
    }

    @Test func pausesAndSleepAreNoWork() {
        var runs = GateRuns()
        #expect(runs.look([Self.job("a")], awake: 0, now: Self.at(0), done: { _ in nil }).isEmpty && runs.worked(9) == 0)
        _ = runs.look([Self.job("a", paused: true)], awake: 5, now: Self.at(5), done: { _ in nil })
        #expect(runs.worked(9) == 5)
        _ = runs.look([Self.job("a", paused: true)], awake: 5, now: Self.at(10), done: { _ in nil })
        _ = runs.look([Self.job("a")], awake: 5, now: Self.at(15), done: { _ in nil })
        #expect(runs.worked(9) == 5, "it stood paused for both looks")
        // The lid closed for an hour: awake for 4 of the 3,604 seconds.
        _ = runs.look([Self.job("a")], awake: 4, now: Self.at(3_619), done: { _ in nil })
        #expect(runs.worked(9) == 9)
        let ended = runs.look([], awake: 5, now: Self.at(3_624)) { .init(id: $0, exitCode: 0, endedAt: Self.at(3_622)) }
        #expect(ended.map(\.run) == [JobRun(name: "suite", folder: "/p", seconds: 12, exit: 0, ended: Self.at(3_622))] && ended.map(\.pid) == [9])
        #expect(runs.worked(9) == nil && runs.look([], awake: 5, now: Self.at(3_629), done: { _ in nil }).isEmpty, "told once")
    }

    @Test func aJobBetweenTwoLooksIsTimedToItsEndAndOneThatNeverRanIsNone() {
        var runs = GateRuns()
        _ = runs.look([Self.job("a"), Self.job("b", pid: nil), Self.job("c", pid: nil)], awake: 5, now: Self.at(0), done: { _ in nil })
        let ended = runs.look([], awake: 5, now: Self.at(5)) { id in
            switch id {
            case "a": .init(id: id, exitCode: 1, endedAt: Self.at(2))
            case "b": .init(id: id, exitCode: 143, endedAt: Self.at(1), waitEnd: .cancelledByOwner)
            default: nil
            }
        }
        #expect(ended.map(\.run.seconds) == [2] && ended.map(\.run.exit) == [1])
    }

    /// T224: three of his Stops at 5 s, each answered with "all well", made a job of ten minutes one of "about 5s".
    @Test func aJobThatWasStoppedIsNoWholeRun() {
        var runs = GateRuns()
        _ = runs.look([Self.job("a", pid: 7), Self.job("b", pid: 8), Self.job("c", pid: 9)], awake: 5, now: Self.at(0), done: { _ in nil })
        let ended = runs.look([], awake: 5, now: Self.at(5)) { .init(id: $0, exitCode: 0, endedAt: Self.at(4), stopped: $0 == "b" ? true : nil) }
        #expect(Set(ended.compactMap(\.pid)) == [7, 9], "an agent's cancel_job, or Ctrl-C")
        #expect(GateRuns.whole(ended, stopped: [7]).count == 1 && GateRuns.whole(ended, stopped: []).count == 2)
    }

    /// Steinra opened in the middle of a job: from its grant, so an installed update does not make every row start again.
    @Test func aJobOlderThanThisSteinraIsTimedFromItsGrant() {
        var runs = GateRuns()
        _ = runs.look([Self.job("a", granted: -600)], awake: 0, now: Self.at(0), done: { _ in nil })
        #expect(runs.worked(9) == 600)
        _ = runs.look([Self.job("a", granted: -600)], awake: -3, now: Self.at(-5), done: { _ in nil })
        #expect(runs.worked(9) == 600, "a clock set back takes nothing off")
    }

    /// T224: paused for a night over an update of Steinra, it stood in the ledger as 8 hours of work, and the next run had "about 7h 49m left".
    @Test func aJobOlderThanThisSteinraLeavesNoLine() {
        var runs = GateRuns()
        func ends(granted: Double) -> Int {
            _ = runs.look([Self.job("a", granted: granted)], awake: 0, now: Self.at(0), done: { _ in nil })
            _ = runs.look([Self.job("a", granted: granted)], awake: 5, now: Self.at(5), done: { _ in nil })
            return runs.look([], awake: 5, now: Self.at(10)) { .init(id: $0, exitCode: 0, endedAt: Self.at(9)) }.count
        }
        #expect(ends(granted: -28_800) == 0 && ends(granted: -4) == 1)
    }

    /// Of the last 500 jobs on the owner's Mac 62 had three earlier runs of their name: agents number them (2026-12-23). Both ways in tell them not to.
    @Test func agentsAreToldToKeepAJobsName() throws {
        #expect(GateText.usage.contains("--name: the same name each time for the same kind of job"))
        let mcp = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PulseGateKit/GateMCP.swift"), encoding: .utf8)
        #expect(mcp.contains("\"name\": [\"type\": \"string\", \"description\": \"Short name shown in Steinra; the same each time for the same kind of job"))
    }

    /// Whose a job is is asked by its client's process while it has no process of its own (T226).
    @Test func theStateNamesTheClientOfARunningJob() throws {
        let files = GateFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: files.root) }
        let client = JobKey(pid: 4_242, started: Self.t0)
        try files.ask(GateRequest(id: "x", name: "suite", folder: "/p", command: ["true"], needRAM: 1, gpu: false, client: client, askedAt: Self.t0, via: "cli"))
        let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 20 << 30, pressure: .normal, gpuBusy: 0), now: Self.at(1), paused: []) { _ in true }
        #expect(look.granted == ["x"] && look.state.running.map(\.client) == [4_242] && files.state()?.running.first?.client == 4_242)
    }
}
