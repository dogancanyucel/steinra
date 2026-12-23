import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit
@testable import PulseWinProbes

/// Windows' `steinra` command (Sources/PulseGateWin, T51 part 4), run as agents run it, always with a throwaway
/// LOCALAPPDATA: the owner's gate folder is never touched, and no Steinra is installed there, so a test can never open
/// his Steinra (LESSONS 2026-11-18). The test itself plays Steinra: it looks at the gate as the app does.
@Suite(.serialized) struct GateCommandWinTests {
    static let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build\\out\\Products\\Debug-windows-x86_64\\steinra-gate.exe")

    let folder = TestFolder("gate-home")
    var home: URL { folder.url }
    var files: GateFiles { GateFiles(root: home.appendingPathComponent(ThisApp.name).appendingPathComponent("gate")) }

    /// Steinra's looks every 0.3 s on a thread of their own, with the room and Cancels the test sets.
    final class StandIn: @unchecked Sendable {
        let files: GateFiles
        private let lock = NSLock()
        private var _reading: GateReading
        private var _cancelled: Set<String> = []
        private var stopped = false
        private var thread: Thread?
        private let ended = DispatchSemaphore(value: 0)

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
                    if !lock.withLock({ stopped }) { look() }
                }
                ended.signal()
            }
            thread = t
            t.start()
        }

        private func look() {
            _ = GateDesk.look(files: files, reading: reading, now: Date(), paused: [], cancelled: cancelled, alive: WorkProbe.alive)
        }

        /// Waits for a look under way: one that ended after the test had removed its folder made the folder again.
        func stop() {
            lock.withLock { stopped = true }
            if thread != nil { _ = ended.wait(timeout: .now() + 10); thread = nil }
        }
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

    /// How long a client and its job may take to start and write their files: 15 s ran out once with the processor at
    /// 99 % from other work (2026-12-20, `aStopRequestEndsARunningJobsWholeTree`); the tests judge what the gate does,
    /// not how fast Windows starts a process under load.
    static let started = 30.0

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

    /// T223 (the Mac's 15946677): a console that has closed, an agent that ended: what the command says as it ends reaches nobody. It crashed
    /// there, before it had given its place in the line back.
    @Test func aRunNobodyReadsAnyMoreEndsWithoutACrash() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.full)
        steinra.start()
        defer { steinra.stop() }
        let run = try start(["run", "--name", "nobody", "--ram", "1", "--", "cmd", "/c", "exit 0"])
        try #require(Self.until(Self.started) { files.state()?.waiting.isEmpty == false }, "it waits for its turn")
        try run.out.fileHandleForReading.close()
        try run.err.fileHandleForReading.close()
        steinra.cancelled = Set(files.requests().map(\.id))
        try #require(Self.waitForExit(run.process, seconds: 20))
        #expect(run.process.terminationReason == .exit && run.process.terminationStatus == 143, "\(run.process.terminationReason.rawValue) \(run.process.terminationStatus)")
        #expect(files.requests().isEmpty, "its place in the line is given back")
    }

    /// T202 (G4-6): `--id` of a job that is already asked is refused and writes nothing: taken, the run overwrote that
    /// job's request with itself as the client and could start on the other job's grant.
    @Test func anIdAnotherJobHoldsIsRefused() throws {
        defer { cleanUp() }
        let other = GateRequest(id: "taken", name: "render", folder: "C:\\work", command: ["blender"], needRAM: nil, gpu: true,
                                client: JobKey(pid: 7, started: Date()), askedAt: Date(), via: "cli")
        try files.ask(other)
        let run = try start(["run", "--id", "taken", "--name", "impostor", "--", "cmd", "/c", "exit 0"])
        try #require(Self.waitForExit(run.process, seconds: 10))
        #expect(run.process.terminationStatus == 2, "exit \(run.process.terminationStatus): \(run.stderr)")
        #expect(files.request("taken")?.name == "render" && files.request("taken")?.client.pid == 7, "the other job's request was taken")
        #expect(files.done("taken") == nil, "a done record was written for the other job")
    }

    /// T202 (G4-5): Git Bash's programs, started by a Windows program, expand and unquote what comes without quotes: an
    /// agent's `*.md` reached its script as a file's name. Each argument comes back as it was written.
    @Test func gitBashsProgramsGetTheirArgumentsAsWritten() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        // No empty one: this test's own Process drops it on the way; Git Bash takes `""` whole (2026-12-22).
        let arguments = ["*", "it's", "~", "{a,b}", "a\\\\b c", "x \"q\" y", "a\\\"b", "C:\\my dir\\", "$HOME"]
        // By its path: `bash` alone is WSL's in a terminal without Git on its PATH, as the suite's.
        let bash = (environmentValue("ProgramFiles") ?? "C:\\Program Files") + "\\Git\\bin\\bash.exe"
        try #require(FileManager.default.fileExists(atPath: bash), "Git for Windows is not installed")
        let run = try start(["run", "--name", "msys", "--ram", "1", "--", bash, "-c", "printf '[%s]' \"$@\"", "x"] + arguments)
        try #require(Self.waitForExit(run.process, seconds: 30))
        #expect(run.process.terminationStatus == 0, "exit \(run.process.terminationStatus): \(run.stderr)")
        let said = String(decoding: run.out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(said == arguments.map { "[" + $0 + "]" }.joined(), "\(said)")
    }

    /// T202 (G4-4): a batch file runs under cmd.exe, which read `&` in an argument as a second command: an agent passing
    /// a file or branch name to `gradlew.bat` ran whatever followed it. Such an argument is refused and nothing runs.
    @Test func aBatchFileIsNeverGivenAnArgumentCmdWouldRunAsACommand() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let batch = home.appendingPathComponent("echo.bat").path, planted = home.appendingPathComponent("planted.txt").path
        try "@echo %1\r\n".write(toFile: batch, atomically: true, encoding: .utf8)
        // No space, so the C runtime's rules leave it unquoted, as an agent's file or branch name would be.
        try #require(!planted.contains(" "), "the throwaway folder's path has a space: \(planted)")
        let run = try start(["run", "--name", "batch", "--ram", "1", "--", batch, "a&ver>" + planted])
        try #require(Self.waitForExit(run.process, seconds: 20))
        #expect(run.process.terminationStatus == 2, "exit \(run.process.terminationStatus): \(run.stderr)")
        #expect(!FileManager.default.fileExists(atPath: planted), "cmd ran the argument's second command")
        let plain = try start(["run", "--name", "batch", "--ram", "1", "--", batch, "a plain name"])
        try #require(Self.waitForExit(plain.process, seconds: 20))
        #expect(plain.process.terminationStatus == 0, "exit \(plain.process.terminationStatus): \(plain.stderr)")
        #expect(WindowsCommandLine.batchRefusal(["x.CMD", "100%"]) == "100%")
        #expect(WindowsCommandLine.batchRefusal(["x.exe", "a&b"]) == nil, "a program parses its own arguments")
    }

    /// T231: from a command whose job lets nothing out (a Claude Code command's) the answer to `--at` said so letter by letter, as a list of
    /// single characters. The command runs in another gate job here, whose job object lets nothing out either.
    @Test func aTimedRunAnswersInSentencesFromInsideAnotherJob() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        let at = GateClock.stamp(Date().addingTimeInterval(7200))
        let run = try start(["run", "--name", "outer", "--ram", "1", "--", Self.binary.path,
                             "run", "--name", "later", "--ram", "1", "--at", at, "--", "cmd", "/c", "exit 0"])
        try #require(Self.waitForExit(run.process, seconds: Self.started))
        #expect(run.process.terminationStatus == 0, "exit \(run.process.terminationStatus): \(run.stderr)")
        // Waited for, so `cleanUp` finds the one that goes on by itself and ends it.
        try #require(Self.until(Self.started) { files.requests().contains { $0.name == "later" && $0.startAfter != nil } }, "the timed run waits by itself")
        let lines = String(decoding: run.out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        #expect(lines.map { $0.components(separatedBy: " ")[0] } == ["set", "id:", "log:", "steinra:", "follow"], "\(lines)")
        #expect(lines.contains("steinra: started inside the calling command's job, which does not let it out: if that command is killed, this job is too"), "\(lines)")
    }

    /// T205: a batch file's argument cmd would run, or a program that is nowhere, was found only at the grant: after two hours, or at 03:00.
    @Test func whatCanNeverStartIsRefusedBeforeItWaits() throws {
        defer { cleanUp() }
        // No room: a run that is asked would wait.
        let steinra = StandIn(files: files, reading: Self.full)
        steinra.start()
        defer { steinra.stop() }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let batch = home.appendingPathComponent("echo.bat").path
        try "@echo %1\r\n".write(toFile: batch, atomically: true, encoding: .utf8)
        for (command, code) in [([batch, "a&b"], Int32(2)), (["steinra-no-such-program", "x"], 127)] {
            let run = try start(["run", "--name", "never", "--ram", "1", "--"] + command)
            #expect(Self.waitForExit(run.process, seconds: 20), "it waits")
            #expect(run.process.terminationStatus == code, "\(command)")
        }
        // One Windows finds by itself, without a folder or `.exe`, is asked as before.
        let run = try start(["run", "--name", "fine", "--ram", "1", "--", "where", "cmd"])
        #expect(Self.until(Self.started) { !files.listedRequests().isEmpty })
        run.process.terminate()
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
        try #require(Self.until(Self.started) {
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
        try #require(Self.until(Self.started) {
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
        #expect(request.flatMap { files.done($0.id) }?.stopped == true, "no whole run: it stays out of the ledger (T229)")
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
        try #require(Self.until(Self.started) {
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
        try #require(Self.until(Self.started) { files.state()?.waiting.contains { $0.id == id } == true }, "it waits for room")
        steinra.reading = Self.room
        try #require(Self.until(30) { files.done(id) != nil }, "granted, ran with Git Bash, ended")
        #expect(files.done(id)?.exitCode == 3)
    }
}
