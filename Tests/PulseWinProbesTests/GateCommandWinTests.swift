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
        private var _cancelled: Set<String> = [], _paused: Set<String> = []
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

        /// The jobs its looks tell as paused.
        var paused: Set<String> {
            get { lock.withLock { _paused } }
            set { lock.withLock { _paused = newValue } }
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
            _ = GateDesk.look(files: files, reading: reading, now: Date(), paused: paused, cancelled: cancelled, alive: WorkProbe.alive)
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
        fileprivate let said = Said()
        /// All it has said so far, and once it has ended all it said; for a run whose `err` nobody else reads.
        var stderr: String { said.text(of: err, whole: !process.isRunning) }
    }

    /// What a client writes, read on a thread of its own from the first question on. `availableData` waits for the next word: with a rule broken a client said nothing more, and its test
    /// and the suite stood for good (T359, 2026-12-28).
    fileprivate final class Said: @unchecked Sendable {
        private let lock = NSLock(), came = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        private var bytes = Data(), isRead = false

        func text(of pipe: Pipe, whole: Bool) -> String {
            if !lock.withLock({ defer { isRead = true }; return isRead }) {
                nonisolated(unsafe) let handle = pipe.fileHandleForReading
                Thread.detachNewThread { [self] in
                    while case let part = handle.availableData, !part.isEmpty {
                        lock.withLock { bytes.append(part) }
                        came.signal()
                    }
                    ended.signal()
                }
                // What was said before the first question is there; of a client that has said nothing this costs two seconds, once.
                _ = came.wait(timeout: .now() + 2)
            }
            // A job that outlives its client holds the pipe open: five seconds are enough for what was written.
            if whole, ended.wait(timeout: .now() + 5) == .success { ended.signal() }
            return lock.withLock { String(decoding: bytes, as: UTF8.self) }
        }
    }

    func start(_ arguments: [String], input: Pipe? = nil) throws -> Ran {
        let p = Process()
        p.executableURL = Self.binary
        p.arguments = arguments
        // The suite itself may run as a job of the gate's, whose name its steps would carry on (T274: red the first time it did).
        p.environment = ProcessInfo.processInfo.environment.filter { $0.key.uppercased() != Gate.insideVariable }.merging(["LOCALAPPDATA": home.path]) { $1 }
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

    /// T308 (the Mac's T302): between two looks for Steinra to open the wait asks whether a stop came. Ctrl+C and cancel_job were heard after up to 46 s.
    @Test func theWaitForSteinraToOpenHearsAStop() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PulseGateWin/GateWin.swift")
        let gate = try String(contentsOf: file, encoding: .utf8)
        #expect(gate.contains("            if fresh(files) { return true }\n            if stopped() { return false }\n            Sleep(500)\n"))
        #expect(gate.contains("GateClientHost(ensureRunning: { WinSteinra.ensureRunning($0, stopped: { stopped() != nil }) }, stopped: stopped,\n"))
        #expect(gate.contains("sleep: { WinSteinra.sleep($0, stopped: { stopped() != nil }) }, say: WinSteinra.say, isAlive: WorkProbe.alive)"))
        #expect(gate.contains("        guard seconds > 5 else { return Sleep(DWORD(seconds * 1000)) }\n        for _ in 0..<Int(seconds * 2) {\n            if stopped() { return }\n"), "a timed job's pace stays 5 s")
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
        // How a program gets its arguments is asked here, not how fast one starts: red twice beside other sessions' jobs, in 30 s, and never alone (T254).
        let began = Date(), ended = Self.waitForExit(run.process, seconds: 180)
        let took = Int(Date().timeIntervalSince(began)), exit = run.process.isRunning ? -1 : run.process.terminationStatus
        // A slow one is green up to 180 s, and nobody would know: `build/test-output.log` says it (T257).
        if took > 30 { print("SLOW START: steinra run with Git Bash took \(took) s") }
        let said = ended ? String(decoding: run.out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : ""
        #expect(ended && exit == 0 && said == arguments.map { "[" + $0 + "]" }.joined(), "ended \(ended) after \(took) s, exit \(exit), said \(said), told \(run.stderr)")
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
        // Not atomically: a virus scanner opens a fresh .bat for a moment, and the rename of an atomic write in that moment is refused (error 32, once, T254).
        try "@echo %1\r\n".write(toFile: batch, atomically: false, encoding: .utf8)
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
        try "@echo %1\r\n".write(toFile: batch, atomically: false, encoding: .utf8)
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

    /// The Mac's T343: a Steinra that runs and has given no sign for a while, its window's thread busy, was taken for one that is gone, and the job was refused.
    @Test func aRunAskedWhileSteinraIsSlowKeepsItsPlace() throws {
        defer { cleanUp() }
        var old = GateState(time: Date(timeIntervalSinceNow: -40), availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        old.app = WorkProbe.key(Int32(ProcessInfo.processInfo.processIdentifier))
        try files.write(old)
        let run = try start(["run", "--name", "seven", "--", "cmd", "/c", "exit 7"])
        try #require(Self.until(Self.started) { !files.requests().isEmpty }, "it queued: \(run.process.isRunning ? "" : run.stderr)")
        let said = Self.until(Self.started) { run.stderr.contains("Steinra runs but has given no sign for ") }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        try #require(Self.waitForExit(run.process, seconds: 20))
        #expect(said && run.process.terminationStatus == 7, "exit \(run.process.terminationStatus): \(run.stderr)")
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

    /// T229: a job that answers Ctrl+C with exit 0 had no whole run. No test here has a console whose keys it could press (`console-close-probe.ps1 -CtrlC` has): the line that
    /// says so is read instead.
    @Test func aJobStoppedInItsConsoleIsSaidSo() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PulseGateWin/GateWin.swift")
        let code = try String(contentsOf: file, encoding: .utf8), wait = String(try MeasuringCopyTests.window(code, from: "private func wait(_ child", to: "\n    }\n"))
        let told = try #require(wait.range(of: "let wasStopped = stopping || consoleStop != 0"), "Ctrl+C is not counted as a stop")
        #expect(wait[told.upperBound...].contains("return (Int32(bitPattern: code), wasStopped, most)"))
        #expect(code.contains("end(ended.code, stopped: ended.wasStopped || byOwner ? true : nil, byOwner: byOwner ? true : nil, most: ended.most)"))
    }

    /// T258, seen live on build 1849: he stopped a job in My jobs, and its agent read exit 1 and the advice to ask for more memory next time.
    @Test func theOwnersStopOfARunningJobIsToldToItsAgent() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        /// A job that holds more than it asked for, ended as My jobs ends one. - after: seconds it holds that; its client looks every other second by then.
        func ended(_ name: String, after: TimeInterval = 0, mark: (JobKey) -> Void) throws -> (done: GateFiles.Done, said: String, exit: Int32) {
            let holds = home.appendingPathComponent(name + ".txt")
            let run = try start(["run", "--name", name, "--ram", "0.3", "--", "cmd", "/c", Self.holds("; [IO.File]::WriteAllText('\(holds.path)', 'x'); Start-Sleep 60")])
            try #require(Self.until(Self.started) { FileManager.default.fileExists(atPath: holds.path) }, "it holds its memory")
            let request = try #require(files.requests().first { $0.name == name }), child = try #require(request.child)
            Thread.sleep(forTimeInterval: after)
            mark(child)
            #expect(WorkProbe.endTree(child, wait: 5)?.isEmpty == true)
            try #require(Self.waitForExit(run.process, seconds: 10), "its client ends with it")
            return (try #require(files.done(request.id)), String(decoding: run.err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), run.process.terminationStatus)
        }
        let his = try ended("his", after: 1) { files.markStopped([$0], at: Date()) }
        #expect(his.said.contains("steinra: stopped by the owner in Steinra \u{2014} do not run it again unless the owner asks"), "\(his.said)")
        #expect(!his.said.contains("most memory") && his.exit == 1, "nothing of its ask, and the job's own exit code: \(his.exit), \(his.said)")
        #expect(his.done.byOwner == true && his.done.stopped == true && his.done.mostMemory != nil, "\(his.done)")
        // Asked long ago, answered with Cancel at its "Save?": its end is its own again.
        let own = try ended("own", after: 3) { files.markStopped([$0], at: Date().addingTimeInterval(-GateFiles.stopHolds - 60)) }
        #expect(!own.said.contains("by the owner") && own.said.contains("most memory") && own.done.byOwner == nil && own.done.stopped == nil, "\(own)")
    }

    /// T238: an ask is only as good as the last measurement, and nothing measured (Gatherfall's session, 2026-12-23: 3.0 GB asked, 4.0 held). The tree's most memory is kept,
    /// a child's of a child too, and the end says it when the ask was off. T276: what lies in memory, not what Windows promised: a job that takes a gigabyte and never touches it holds none.
    @Test func aJobEndsWithTheMostMemoryItHeld() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        func ends(_ ram: String, _ line: String) throws -> (done: GateFiles.Done, said: String) {
            let before = Set(try doneIDs())
            let run = try start(["run", "--name", "most", "--ram", ram, "--", "cmd", "/c", line])
            try #require(Self.waitForExit(run.process, seconds: 40), "the job ended")
            let said = String(decoding: run.err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return (try #require(try doneIDs().first { !before.contains($0) }.flatMap(files.done)), said)
        }
        // Two processes hold 400 MB each at the same time: one alone has under 600. Long enough for a look, every other second by then; and what is left at the last look, a `ping`, holds none.
        let short = try ends("0.3", Self.holds("; " + Self.holds("; Start-Sleep 3", quoted: true)) + " & ping -n 4 127.0.0.1 > NUL")
        let most = try #require(short.done.mostMemory)
        #expect(most > 800 << 20 && most < 1536 << 20, "\(most >> 20) MB")
        #expect(short.done.exitCode == 0 && short.said.contains("steinra: most memory \(GateText.gb(most)), asked 0.3 GB: next time --ram "), "\(short.said)")
        // Seen at a turn of its client, one each half second: alone on the PC this one was over before the first.
        let right = try ends("1", Self.holds("; Start-Sleep 2"))
        #expect(right.done.mostMemory != nil && !right.said.contains("most memory"), "the ask was about right: \(right.said)")
        #expect(try ends("4", "ping -n 3 127.0.0.1 > NUL").said.contains("asked 4.0 GB: next time --ram 0.5"))
        #expect(!(try ends("4", "ping -n 3 127.0.0.1 > NUL & exit 1").said.contains("most memory")), "one that failed may not have come to its most")
        let promised = try ends("0.3", "powershell -NoProfile -Command $a = New-Object byte[] 1GB; Start-Sleep 3")
        #expect(promised.done.mostMemory ?? .max < 300 << 20 && !promised.said.contains("most memory"), "\(promised)")
    }

    /// T277: a job that starts one short program after another. No two reads of the processes see any of them, and its job object's account holds them all.
    @Test func whatHasEndedInAJobCountsAsItsWork() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        let run = try start(["run", "--name", "short", "--ram", "0.3", "--", "cmd", "/c", "for /l %i in (1,1,2000) do @cmd /c rem"])
        var child: JobKey?
        try #require(Self.until(Self.started) { child = files.requests().first { $0.child != nil }?.child; return child != nil })
        let root = try #require(child)
        /// Nanoseconds of the job in all, and of the processes of it that live now.
        func used() -> (all: UInt64, living: UInt64)? {
            guard let all = WorkProbe.gateJobCPU(root.pid), let members = WorkProbe.gateJobMembers(root.pid) else { return nil }
            return (all, (WorkProbe.read() ?? []).filter { members.contains($0.pid) }.reduce(0) { $0 + $1.cpuNanos })
        }
        var last: (all: UInt64, living: UInt64)?
        #expect(Self.until(30) { last = used() ?? last; return last.map { $0.all > $0.living + 1_000_000_000 } ?? false }, "a second of work by programs that have ended: \(String(describing: last))")
        try files.askToStop(try #require(files.requests().first?.id))
        #expect(Self.waitForExit(run.process, seconds: 15))
        #expect(WorkProbe.gateJobCPU(root.pid) == nil, "no job object is left by that name")
    }

    /// T269: a step of a suite that asks for itself says whose it is, or it would wait for its own suite on a full processor.
    @Test func aJobsOwnStepsSayWhoseTheyAre() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let run = try start(["run", "--name", "suite", "--ram", "0.3", "--", Self.binary.path, "run", "--name", "step", "--ram", "0.3", "--", "ping", "-n", "4", "127.0.0.1"])
        var step: GateRequest?
        #expect(Self.until(Self.started) { step = files.requests().first { $0.name == "step" }; return step != nil })
        #expect(step?.inside != nil && step?.inside == files.requests().first { $0.name == "suite" }?.id, "\(String(describing: step?.inside))")
        #expect(files.requests().first { $0.name == "suite" }?.inside == nil, "asked in no job")
        #expect(Self.waitForExit(run.process, seconds: 30))
    }

    /// T266: `island-build-try` held 14 GB of the 3 it had asked and stood paused under red memory, and its `steinra run` said nothing.
    @Test func aPausedJobsAgentIsToldAtOnceAndWhenItGoesOn() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let mark = home.appendingPathComponent("holds.txt")
        let run = try start(["run", "--name", "stands", "--ram", "0.3", "--", "cmd", "/c", Self.holds("; [IO.File]::WriteAllText('\(mark.path)', 'x'); Start-Sleep 60")])
        try #require(Self.until(Self.started) { FileManager.default.fileExists(atPath: mark.path) }, "it holds its memory")
        let id = try #require(files.requests().first?.id)
        var said = ""
        func hears(_ words: String) -> Bool { Self.until(15) { said = run.stderr; return said.contains(words) } }
        steinra.reading = GateReading(availableRAM: 1 << 30, pressure: .critical, gpuBusy: 1, totalRAM: 16 << 30)
        steinra.paused = [id]
        #expect(hears("where it asked 0.3 GB. Paused it gives nothing back"), "\(said)")
        #expect(said.contains("steinra: the job is paused: memory is red, and it has held 0."), "\(said)")
        steinra.paused = []
        #expect(hears("steinra: the job goes on"), "\(said)")
        #expect(said.components(separatedBy: "the job is paused").count == 2, "once a pause: \(said)")
        try files.askToStop(id)
        #expect(Self.waitForExit(run.process, seconds: 10))
    }

    /// T238: a job that was stopped had not come to its most yet: kept, not spoken of.
    @Test func aStoppedJobIsToldNothingOfItsAsk() throws {
        defer { cleanUp() }
        let steinra = StandIn(files: files, reading: Self.room)
        steinra.start()
        defer { steinra.stop() }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let mark = home.appendingPathComponent("holds.txt")
        let run = try start(["run", "--name", "most", "--ram", "0.3", "--", "cmd", "/c", Self.holds("; [IO.File]::WriteAllText('\(mark.path)', 'x'); Start-Sleep 60")])
        try #require(Self.until(Self.started) { FileManager.default.fileExists(atPath: mark.path) }, "it holds its memory")
        let id = try #require(files.requests().first?.id)
        try files.askToStop(id)
        try #require(Self.waitForExit(run.process, seconds: 10), "the client ended its job")
        let said = String(decoding: run.err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), done = try #require(files.done(id))
        #expect(done.stopped == true && done.mostMemory ?? 0 > 400 << 20, "\(done)")
        #expect(said.contains("asked to stop") && !said.contains("most memory"), "\(said)")
    }

    /// A command line for cmd, without a quotation mark, which cmd would hand on escaped: PowerShell below it takes 400 MB, touches all of it, then does `then`.
    /// - quoted: for a PowerShell above it, which would read the names as its own.
    static func holds(_ then: String, quoted: Bool = false) -> String {
        let line = "$a = New-Object byte[] 400MB; for ($i = 0; $i -lt $a.Length; $i += 4096) { $a[$i] = 1 }" + then
        return "powershell -NoProfile -Command " + (quoted ? "'" + line + "'" : line)
    }

    func doneIDs() throws -> [String] {
        guard FileManager.default.fileExists(atPath: files.doneDir.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: files.doneDir.path).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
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
