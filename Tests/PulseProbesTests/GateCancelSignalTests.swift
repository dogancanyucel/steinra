import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// The Mac's own half of the gate's Cancel: SIGTERM reaches a real waiting client (the protocol's tests are shared, in
/// PulseGateKitTests).
@Suite struct GateCancelSignalTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let folder = TestFolder("gate")
    var files: GateFiles { GateFiles(root: folder.url) }

    /// - gone: the client's own file taken away since, as an update does with the old copy: macOS gives no path for it then (T196).
    @Test(arguments: [false, true]) func cancelStopsAWaitingClientAndNamesItInTheStateFirst(gone: Bool) throws {
        // The command itself stands in for the waiting `steinra run`, under its own name, waiting for its input.
        let named = files.root.appendingPathComponent("steinra")
        try FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: GateCommandTests.binary, to: named)
        let client = Process()
        client.executableURL = named
        client.arguments = ["mcp"]
        let input = Pipe(), output = Pipe()
        client.standardInput = input
        client.standardOutput = output
        try client.run()
        defer { if client.isRunning { client.terminate() }; try? FileManager.default.removeItem(at: files.root) }
        let pid = client.processIdentifier
        let key = JobKey(pid: pid, started: ProcessProbe.started(pid))
        #expect(key.started > 0, "the stand-in's start time was read")
        // It answers, so it runs: a program whose file goes while it is still being loaded ends at once.
        input.fileHandleForWriting.write(Data("{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"tools/list\"}\n".utf8))
        #expect(!output.fileHandleForReading.availableData.isEmpty)
        if gone {
            try FileManager.default.removeItem(at: named)
            #expect(ProcessProbe.path(pid) == nil && ProcessProbe.program(pid) == "steinra", "set up")
        }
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

    /// T206, on real processes: Ctrl-Z in a tab stops `steinra run … | tee log` whole. Ended, the client left its `tee` stopped until `fg`.
    @Test func theReaderOfAStoppedClientGoesWithIt() throws {
        let fm = FileManager.default, named = files.root.appendingPathComponent("steinra"), log = files.root.appendingPathComponent("log")
        try fm.createDirectory(at: files.root, withIntermediateDirectories: true)
        try fm.copyItem(at: GateCommandTests.binary, to: named)
        // A shell without job control: its pipeline shares its group, as a tab's foreground job does.
        let shell = Process(), input = Pipe()
        (shell.executableURL, shell.arguments) = (URL(fileURLWithPath: "/usr/bin/perl"), ["-e", "setpgrp(0, 0); exec @ARGV", "/bin/sh", "-c", "\"$0\" mcp | /usr/bin/tee \"$1\"; sleep 30", named.path, log.path])
        shell.standardInput = input
        shell.standardOutput = FileHandle.nullDevice
        try shell.run()
        let group = shell.processIdentifier
        defer { kill(-group, SIGKILL); try? fm.removeItem(at: files.root) }
        func member(_ name: String) -> ProcessRow? { (ProcessProbe().read(includeUnreadable: true) ?? []).first { $0.pgid == group && ActiveWork.exe($0.path) == name } }
        func soon(_ holds: () -> Bool) -> Bool { for _ in 0..<250 { if holds() { return true }; usleep(20_000) }; return false }
        #expect(soon { member("steinra") != nil && member("tee") != nil }, "set up")
        // It answers, so it runs.
        input.fileHandleForWriting.write(Data("{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"tools/list\"}\n".utf8))
        #expect(soon { (try? Data(contentsOf: log))?.isEmpty == false })
        let client = try #require(member("steinra")), tee = try #require(member("tee"))
        kill(-group, SIGSTOP)
        #expect(soon { ProcessProbe.isStopped(client.pid) && ProcessProbe.isStopped(tee.pid) && ProcessProbe.isStopped(group) })
        #expect(ProcessControl.stopGateClients([JobKey(client)]) == [JobKey(client)])
        #expect(soon { !ProcessProbe.alive(JobKey(tee)) || ProcessProbe.bsd(tee.pid)?.pbi_status == UInt32(SZOMB) }, "it read its end and went")
        #expect(ProcessProbe.isStopped(group), "the script around them does not run on")
    }

    /// T207: the job a request names is any program's word too: one outside the session and the group its gone client made is not ended.
    @Test func aJobThatIsNotItsClientsIsNotEnded() throws {
        let other = Process()
        (other.executableURL, other.arguments) = (URL(fileURLWithPath: "/bin/sleep"), ["30"])
        try other.run()
        defer { other.terminate() }
        let key = JobKey(pid: other.processIdentifier, started: ProcessProbe.started(other.processIdentifier))
        // macOS gives no process a number this high: a client that is gone for sure.
        #expect(ProcessControl.stopGateJob(key, ofGoneClient: 99_999) == nil)
        #expect(ProcessControl.stopGateJob(key, ofGoneClient: key.pid) == nil, "named as its own client")
        usleep(200_000)
        #expect(other.isRunning)
    }

    /// T196: a request is a file any program can write; its client named another program, and Cancel ended that one.
    @Test func cancelSignalsOnlyTheGatesOwnClient() throws {
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["30"]
        try other.run()
        defer { other.terminate(); try? FileManager.default.removeItem(at: files.root) }
        let key = JobKey(pid: other.processIdentifier, started: ProcessProbe.started(other.processIdentifier))
        try files.ask(GateRequest(id: "aa", name: "job", folder: "/", command: ["x"], needRAM: nil, gpu: false, client: key, askedAt: Self.t0, via: "cli"))
        let state = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        #expect(GateDesk.cancel("aa", files: files, state: state, cancelled: ["aa"]) == .notStopped)
        usleep(200_000)
        #expect(other.isRunning)
    }
}
