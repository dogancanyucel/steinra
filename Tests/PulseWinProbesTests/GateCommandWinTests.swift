import Foundation
import Testing
@testable import PulseCore
@testable import PulseGateKit
@testable import PulseWinProbes

/// Windows' `steinra` command (Sources/PulseGateWin, T51 part 4), run as agents run it, always with a throwaway
/// LOCALAPPDATA: the owner's gate folder is never touched, and no Steinra is installed there, so a test can never open
/// his Steinra (LESSONS 2026-11-18). The test itself plays Steinra: it looks at the gate as the app does.
@Suite(.serialized) struct GateCommandWinTests {
    static let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build\\out\\Products\\Debug-windows-x86_64\\steinra-gate.exe")

    let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
    var files: GateFiles { GateFiles(root: home.appendingPathComponent(ThisApp.name).appendingPathComponent("gate")) }

    /// Steinra's looks every 0.3 s on a thread of their own, with the room and Cancels the test sets.
    final class StandIn: @unchecked Sendable {
        let files: GateFiles
        private let lock = NSLock()
        private var _reading: GateReading
        private var _cancelled: Set<String> = []
        private var stopped = false
        private var thread: Thread?

        init(files: GateFiles, reading: GateReading) { self.files = files; self._reading = reading }

        var reading: GateReading {
            get { lock.withLock { _reading } }
            set { lock.withLock { _reading = newValue } }
        }
        var cancelled: Set<String> {
            get { lock.withLock { _cancelled } }
            set { lock.withLock { _cancelled = newValue } }
        }

        func start() {
            // The first look before returning: a client started at once must find Steinra's state fresh, or it ends at
            // once with 75 as when Steinra is not running (a race seen once in the full suite).
            look()
            let t = Thread { [self] in
                while !lock.withLock({ stopped }) {
                    Thread.sleep(forTimeInterval: 0.3)
                    look()
                }
            }
            thread = t
            t.start()
        }

        private func look() {
            _ = GateDesk.look(files: files, reading: reading, now: Date(), paused: [], cancelled: cancelled, alive: WorkProbe.alive)
        }

        func stop() { lock.withLock { stopped = true } }
    }

    static let room = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 1, totalRAM: 32 << 30)
    static let full = GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 1, totalRAM: 32 << 30)

    struct Ran {
        let process: Process
        let out: Pipe, err: Pipe
        var stderr: String { String(decoding: err.fileHandleForReading.availableData, as: UTF8.self) }
    }

    func start(_ arguments: [String], input: Pipe? = nil) throws -> Ran {
        let p = Process()
        p.executableURL = Self.binary
        p.arguments = arguments
        p.environment = ProcessInfo.processInfo.environment.merging(["LOCALAPPDATA": home.path]) { $1 }
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        if let input { p.standardInput = input }
        try p.run()
        return Ran(process: p, out: out, err: err)
    }

    /// Waits up to `seconds` for the process to end; ends it and returns false if it did not.
    @discardableResult
    static func waitForExit(_ p: Process, seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while p.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return false }
        return true
    }

    static func until(_ seconds: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    /// Every client still asked when a test ends is ended, so nothing it started outlives the test (LESSONS 2026-11-21).
    func cleanUp() {
        for r in files.requests() {
            for key in [r.client] + [r.child].compactMap({ $0 }) {
                WorkProbe.end([WinProcess(pid: key.pid, ppid: 0, path: "", started: Date(timeIntervalSince1970: key.started))])
            }
        }
        try? FileManager.default.removeItem(at: home)
    }

    @Test func theBuiltCommandIsThere() {
        #expect(FileManager.default.fileExists(atPath: Self.binary.path), "swift build makes steinra-gate.exe")
    }

    @Test func withoutSteinraARunEndsAtOnceWithItsCode() throws {
        defer { cleanUp() }
        let run = try start(["run", "--name", "alone", "--", "cmd", "/c", "exit 0"])
        try #require(Self.waitForExit(run.process, seconds: 10), "no Steinra installed here: nothing to wait for")
        #expect(run.process.terminationStatus == 75)
        #expect(run.stderr.contains("Steinra is not running"))
    }

    @Test func aGrantedJobRunsHereAndItsExitCodeComesBack() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        let run = try start(["run", "--name", "seven", "--ram", "1", "--", "cmd", "/c", "exit 7"])
        try #require(Self.waitForExit(run.process, seconds: 20))
        // The client's own words name the cause when it ends early (T101: 2 of 3 full runs on 2026-12-05 ended in 0.08 s).
        #expect(run.process.terminationStatus == 7, "exit \(run.process.terminationStatus): \(run.stderr)")
        let done = try #require(try FileManager.default.contentsOfDirectory(atPath: files.doneDir.path).first)
        #expect(files.done(String(done.dropLast(5)))?.exitCode == 7)
        #expect(files.done(String(done.dropLast(5)))?.waitEnd == nil)
        #expect(files.requests().isEmpty, "the client withdrew its request")
    }

    /// T113: a run asked while quit.ps1's install restarts Steinra ("back soon") queues and waits for the new copy; it
    /// ended at once with 75 here, where nothing is installed - and on the laptop it opened the old copy first.
    @Test func aRunAskedWhileAScriptRestartsSteinraWaitsForIt() throws {
        defer { cleanUp() }
        try files.write(GateState(time: Date(), availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [],
                                  closedBy: .backSoon))
        let run = try start(["run", "--name", "seven", "--", "cmd", "/c", "exit 7"])
        try #require(Self.until(10) { !files.requests().isEmpty },
                     "it queued - client \(run.process.isRunning ? "still running" : "ended with \(run.process.terminationStatus)"): \(run.stderr)")
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        try #require(Self.waitForExit(run.process, seconds: 20))
        #expect(run.process.terminationStatus == 7, "exit \(run.process.terminationStatus): \(run.stderr)")
    }

    @Test func theOwnersCancelEndsAWaitingClientAndTellsItsAgent() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.full)
        steinra.start()
        defer { steinra.stop() }
        let run = try start(["run", "--name", "waits", "--", "cmd", "/c", "exit 0"])
        var id = ""
        try #require(Self.until(15) {
            id = files.state()?.waiting.first?.id ?? ""
            return !id.isEmpty
        }, "the job waits: no room - client \(run.process.isRunning ? "still running" : "ended with \(run.process.terminationStatus)"): \(run.stderr)")
        steinra.cancelled = [id]
        let outcome = GateDesk.cancel(id, files: files, state: try #require(files.state()), cancelled: [id],
                                      send: { $0 }, alive: WorkProbe.alive)
        #expect(outcome == .cancelled)
        try #require(Self.waitForExit(run.process, seconds: 10), "the client read the state and left the line")
        #expect(run.process.terminationStatus == 143)
        #expect(files.done(id)?.waitEnd == .cancelledByOwner)
        #expect(run.stderr.contains("cancelled by the owner"))
    }

    @Test func aStopRequestEndsARunningJobsWholeTree() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        // cmd -> ping: a job with a child of its own, as `bash -lc` -> Blender is.
        let run = try start(["run", "--name", "long", "--", "cmd", "/c", "ping -n 60 127.0.0.1 > NUL"])
        var request: GateRequest?
        try #require(Self.until(15) {
            request = files.requests().first { $0.child != nil }
            return request != nil
        }, "the job started and its client wrote its pid")
        let child = try #require(request?.child)
        var ping: [WinProcess] = []
        try #require(Self.until(5) {
            ping = (WorkProbe.read() ?? []).filter { $0.ppid == child.pid && $0.path.lowercased().hasSuffix("ping.exe") }
            return !ping.isEmpty
        }, "cmd started ping")
        try files.askToStop(try #require(request?.id))
        try #require(Self.waitForExit(run.process, seconds: 10), "the client ended its job")
        #expect(run.process.terminationStatus == 143)
        #expect(!WorkProbe.alive(child), "nothing of the job is left")
        #expect(ping.allSatisfy { !WorkProbe.isRunning($0) }, "nothing of the job is left")
    }

    /// The Mac's T93 (d0ae9d4): a job the conductor or the owner paused stayed frozen when its agent stopped it, since
    /// a stopped process runs its TERM handler only once woken. Here a stop is TerminateJobObject, which ends suspended
    /// processes too; this proves it for a tree paused as the conductor pauses one (`WorkProbe.pause`, NtSuspendProcess).
    @Test func aStopRequestEndsAJobThatIsPaused() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        let run = try start(["run", "--name", "paused", "--", "cmd", "/c", "ping -n 60 127.0.0.1 > NUL"])
        var request: GateRequest?
        try #require(Self.until(15) {
            request = files.requests().first { $0.child != nil }
            return request != nil
        }, "the job started and its client wrote its pid")
        let child = try #require(request?.child)
        var ping: [WinProcess] = []
        try #require(Self.until(5) {
            ping = (WorkProbe.read() ?? []).filter { $0.ppid == child.pid && $0.path.lowercased().hasSuffix("ping.exe") }
            return !ping.isEmpty
        }, "cmd started ping")
        let tree = [child] + ping.map { JobKey(pid: $0.pid, started: $0.started) }
        try #require(WorkProbe.pause(tree).count == tree.count, "the whole tree is suspended, as the conductor's pause step does")
        try files.askToStop(try #require(request?.id))
        try #require(Self.waitForExit(run.process, seconds: 10), "the client ended its paused job")
        #expect(run.process.terminationStatus == 143)
        #expect(!WorkProbe.alive(child), "nothing of the job is left")
        #expect(ping.allSatisfy { !WorkProbe.isRunning($0) }, "nothing of the job is left")
    }

    @Test func runJobQueuesAtOnceAndItsMCPServerEndsWithItsInput() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.full)
        steinra.start()
        defer { steinra.stop() }
        try #require(Self.until(5) { files.state()?.isFresh(now: Date()) == true })
        let input = Pipe()
        let mcp = try start(["mcp"], input: input)
        let folder = FileManager.default.temporaryDirectory.path
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                      "params": ["name": "run_job", "arguments": ["name": "three", "command": "exit 3", "folder": folder]]]
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
        try input.fileHandleForWriting.close()
        // The detached run must not hold the server's output open: the agent reads the reply to its end.
        let reply = mcp.out.fileHandleForReading.readDataToEndOfFile()
        try #require(Self.waitForExit(mcp.process, seconds: 10), "the MCP server ended with its input")
        let text = String(decoding: reply, as: UTF8.self)
        #expect(text.contains("queued"))
        let id = try #require(text.firstMatch(of: /id: ([0-9a-f-]+)/).map { String($0.1) })
        try #require(Self.until(15) { files.state()?.waiting.contains { $0.id == id } == true }, "it waits for room")
        steinra.reading = Self.room
        try #require(Self.until(30) { files.done(id) != nil }, "granted, ran with Git Bash, ended")
        #expect(files.done(id)?.exitCode == 3)
    }
}
