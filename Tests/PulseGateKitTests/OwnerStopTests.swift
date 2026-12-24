import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit

/// T258: a job the owner stopped in My jobs ended with exit 1 and no word of him, so its agent had every reason to start it again. Steinra writes his Stop into the job's
/// grant; its client and MCP's job_status say it.
@Suite struct OwnerStopTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let folder = TestFolder("owner-stop")
    var files: GateFiles { GateFiles(root: folder.url) }

    /// A job asked through the gate; with a `child` it was let run and that is its process.
    func job(_ id: String, child: Int32? = nil) throws {
        var r = GateRequest(id: id, name: "job-\(id)", folder: "/p", command: ["x"], needRAM: nil, gpu: false,
                            client: JobKey(pid: 100 + (child ?? 0), started: Self.t0), askedAt: Self.t0, via: "cli")
        if let child {
            r.child = JobKey(pid: child, started: Self.t0)
            try files.write(grant: GateGrant(id: id, grantedAt: Self.t0))
        }
        try files.ask(r)
    }

    func jobStatus(_ id: String) -> String {
        GateMCP(files: files, host: GateMCPHost(ensureRunning: { _ in true }, me: nil, shell: { [$0] }, isFolder: { _ in true },
                                                detach: { _, _, _, _ in .failure(GateDetachError(text: "")) }, stop: { _ in false }, physical: 16 << 30))
            .call("job_status", ["id": id]).0
    }

    @Test func hisStopIsWrittenIntoItsJobsGrantAlone() throws {
        try job("a", child: 7)
        try job("b", child: 8)
        try job("waits")
        // The whole tree is handed over: only the process the gate knows as the job names it.
        files.markStopped([JobKey(pid: 70, started: Self.t0), JobKey(pid: 7, started: Self.t0)], at: Self.t0 + 60)
        #expect(files.grant("a")?.stoppedByOwner == Self.t0 + 60 && files.grant("a")?.grantedAt == Self.t0, "\(String(describing: files.grant("a")))")
        #expect(files.wasStoppedByOwner("a", now: Self.t0 + 61) && !files.wasStoppedByOwner("b", now: Self.t0 + 61) && !files.wasStoppedByOwner("waits", now: Self.t0 + 61))
        // The system hands a pid out again: that process is another one.
        files.markStopped([JobKey(pid: 8, started: Self.t0 + 5)], at: Self.t0 + 60)
        #expect(!files.wasStoppedByOwner("b", now: Self.t0 + 61))
        // Nothing of it could be asked: it runs on, and its end is its own.
        files.markStopped([JobKey(pid: 7, started: Self.t0)], at: nil)
        #expect(!files.wasStoppedByOwner("a", now: Self.t0 + 61) && files.grant("a")?.grantedAt == Self.t0)
    }

    /// One whose grant is gone, or was never read, gets none made: the next look would take the job for one it let run.
    @Test func noGrantIsMadeForAJobWithoutOne() throws {
        try job("a", child: 7)
        files.removeGrant("a")
        files.markStopped([JobKey(pid: 7, started: Self.t0)], at: Self.t0)
        #expect(files.grants().isEmpty)
    }

    @Test func aLookKeepsHisStop() throws {
        try job("a", child: 7)
        files.markStopped([JobKey(pid: 7, started: Self.t0)], at: Self.t0 + 60)
        let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4), now: Self.t0 + 62, paused: []) { _ in true }
        #expect(look.state.running.map(\.id) == ["a"] && files.wasStoppedByOwner("a", now: Self.t0 + 63))
    }

    /// A program asks "Save?", he answers Cancel, and the job goes on: hours later it ends by itself, and its agent is told nothing of him.
    @Test func hisStopHoldsForAWhileOnly() throws {
        try job("a", child: 7)
        files.markStopped([JobKey(pid: 7, started: Self.t0)], at: Self.t0)
        #expect(files.wasStoppedByOwner("a", now: Self.t0 + GateFiles.stopHolds - 1) && !files.wasStoppedByOwner("a", now: Self.t0 + GateFiles.stopHolds + 1))
    }

    @Test func jobStatusSaysWhoStoppedIt() {
        files.end(.init(id: "his", exitCode: 1, endedAt: Date(), stopped: true, byOwner: true, mostMemory: 3 << 30))
        files.end(.init(id: "agents", exitCode: 143, endedAt: Date(), stopped: true))
        let his = jobStatus("his"), agents = jobStatus("agents")
        #expect(his == "ended \u{B7} stopped by the owner in Steinra \u{2014} do not run it again unless the owner asks \u{B7} exit code 1 \u{B7} most memory 3.0 GB", "\(his)")
        #expect(agents == "ended \u{B7} exit code 143", "\(agents)")
    }

    /// Its `steinra run` was killed before: nobody is left to say it but Steinra.
    @Test func aJobWithoutItsClientIsSaidToBeStoppedByHimToo() throws {
        try job("his", child: 7)
        try job("own", child: 8)
        files.markStopped([JobKey(pid: 7, started: Self.t0)], at: Self.t0 + 60)
        _ = GateDesk.look(files: files, reading: GateReading(availableRAM: nil, pressure: .normal, gpuBusy: nil), now: Self.t0 + 62, paused: []) { _ in false }
        #expect(files.done("his")?.byOwner == true && files.done("his")?.stopped == true && files.done("own") != nil && files.done("own")?.byOwner == nil)
        #expect(jobStatus("his").hasPrefix("ended \u{B7} stopped by the owner in Steinra") && jobStatus("own").hasPrefix("ended without a record"), "\(jobStatus("his"))")
    }

    /// A grant and a record written before these fields.
    @Test func recordsOfAnOlderVersionAreRead() throws {
        for (dir, text) in [(files.grantsDir, #"{"id":"a","grantedAt":1800000000}"#), (files.doneDir, #"{"id":"a","exitCode":0,"endedAt":1800000000,"stopped":true}"#)] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: dir.appendingPathComponent("a.json"))
        }
        #expect(files.grant("a")?.grantedAt == Self.t0 && !files.wasStoppedByOwner("a", now: Self.t0) && files.done("a")?.stopped == true && files.done("a")?.byOwner == nil)
    }
}
