import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// The Mac's own half of the gate's Cancel: SIGTERM reaches a real waiting client (the protocol's tests are shared, in
/// PulseGateKitTests).
@Suite struct GateCancelSignalTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let files = GateFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)"))

    @Test func cancelStopsAWaitingClientAndNamesItInTheStateFirst() throws {
        // A real process stands in for the waiting `steinra run`.
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/bin/sleep")
        client.arguments = ["30"]
        try client.run()
        defer { if client.isRunning { client.terminate() } }
        let pid = client.processIdentifier
        let key = JobKey(pid: pid, started: ProcessProbe.started(pid))
        #expect(key.started > 0, "the stand-in's start time was read")
        let r = GateRequest(id: "aa", name: "job-aa", folder: "/tmp", command: ["sleep", "1"], needRAM: 2 << 30, gpu: false,
                            client: key, askedAt: Self.t0, via: "cli")
        try files.ask(r)
        let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0),
                                 now: Self.t0, paused: []) { _ in true }
        #expect(look.state.waiting.map(\.id) == ["aa"], "no room: it waits")
        #expect(GateDesk.cancel("aa", files: files, state: look.state, cancelled: ["aa"]) == .cancelled)
        try #require(Subprocess.waitForExit(client, seconds: 10), "the client ended")
        #expect(client.terminationReason == .uncaughtSignal && client.terminationStatus == SIGTERM)
        let told = try #require(files.state())
        #expect(told.wasCancelled("aa") && told.waiting.isEmpty)
    }
}
