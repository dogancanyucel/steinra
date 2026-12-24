import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// The `steinra` command itself (Sources/PulseGate), run as the agents run it, always in a throwaway home
/// (`CFFIXED_USER_HOME` moves Application Support; HOME does not), so the owner's gate is never touched — not even by a
/// red check that breaks the guard a test relies on (T39: one queued three real jobs).
@Suite struct GateCommandTests {
    /// The command as `swift test` builds it. `STEINRA_GATE_UNDER_TEST` names another: the stripped one a release ships had never run under these (T220).
    static let binary = ProcessInfo.processInfo.environment["STEINRA_GATE_UNDER_TEST"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/debug/PulseGate")

    /// One `tools/call` to `steinra mcp`; the reply's text and isError.
    /// - home: a throwaway home the test made its gate files in; nil makes (and removes) an empty one.
    static func call(_ tool: String, _ arguments: [String: Any], home given: URL? = nil) throws -> (text: String, isError: Bool) {
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                      "params": ["name": tool, "arguments": arguments]]
        // A throwaway home even here: with the refusal broken (a red check), the call queues a real job.
        let home = given ?? FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { if given == nil { try? FileManager.default.removeItem(at: home) } }
        let p = Process()
        p.executableURL = binary
        p.arguments = ["mcp"]
        p.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        try p.run()
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        try #require(Subprocess.waitForExit(p, seconds: 60), "steinra mcp ended")
        let reply = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try #require(reply["result"] as? [String: Any])
        let content = try #require((result["content"] as? [[String: Any]])?.first)
        return (try #require(content["text"] as? String), try #require(result["isError"] as? Bool))
    }

    @Test func runJobRefusesAMemoryAskBeforeQueueing() throws {
        // T39 (2026-11-18): ram_gb 5000 answered "queued"; its `steinra run` exited on the flag, and job_status
        // read "starting" for ever.
        #expect(FileManager.default.isExecutableFile(atPath: Self.binary.path), "swift test builds the command")
        let job: [String: Any] = ["name": "t39", "command": "true", "folder": "/tmp"]
        for (ram, says) in [(5000 as Any, "above 0"), (-1 as Any, "above 0"), (1000 as Any, "never start"),
                            ("8" as Any, "must be a number")] {
            let answer = try Self.call("run_job", job.merging(["ram_gb": ram]) { $1 })
            #expect(answer.isError && answer.text.contains(says), "ram_gb \(ram): \(answer.text)")
            #expect(!answer.text.contains("queued"))
        }
    }

    @Test func aStopThatArrivesWithTheGrantStartsNothing() throws {
        // T39 (2026-11-18): a SIGTERM (MCP cancel_job, the owner's Cancel) that landed while the client slept, with its
        // grant already written, was recorded and ignored — the client woke, saw the grant and started the job.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        // A fresh state: the client takes Steinra as running and does not try to open it.
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let marker = home.appendingPathComponent("ran")
        let client = Process()
        client.executableURL = Self.binary
        client.arguments = ["run", "--name", "t39", "--", "/bin/sh", "-c", "sleep 2; touch '\(marker.path)'"]
        client.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        client.standardError = FileHandle.nullDevice
        try client.run()
        defer { if client.isRunning { kill(client.processIdentifier, SIGKILL) } }
        soon { !files.requests().isEmpty }
        let asked = files.requests().first
        let id = try #require(asked?.id, "the client asked")
        try files.write(grant: GateGrant(id: id, grantedAt: Date()))
        kill(client.processIdentifier, SIGTERM)
        try #require(Subprocess.waitForExit(client, seconds: 60), "the client ended")
        usleep(2_500_000)  // past the job's own 2 s: a job that started and was not stopped has made its marker
        #expect(client.terminationStatus == 128 + SIGTERM, "exit \(client.terminationStatus)")
        #expect(!FileManager.default.fileExists(atPath: marker.path), "the job ran")
        #expect(files.done(id)?.exitCode == 128 + SIGTERM)
    }

    /// T44: a wrong, past or far `at` is refused before anything is queued, as a wrong `ram_gb` is.
    @Test func runJobRefusesAWrongTimeBeforeQueueing() throws {
        let job: [String: Any] = ["name": "t44", "command": "true", "folder": "/tmp"]
        for (at, says) in [("25:00" as Any, "not a time"), ("2020-01-01T00:00" as Any, "has passed"),
                           ("2099-01-01T00:00" as Any, "days ahead"), (3 as Any, "must be a time")] {
            let answer = try Self.call("run_job", job.merging(["at": at]) { $1 })
            #expect(answer.isError && answer.text.contains(says), "at \(at): \(answer.text)")
            #expect(!answer.text.contains("queued"))
        }
    }

    /// T44: `steinra run --at` from a shell returns at once with the job's id and log, and the job waits in its own
    /// process, timed; the owner's Cancel reaches it and its agent is told the owner cancelled it.
    @Test func aTimedRunReturnsAtOnceAndItsDetachedWaitHearsTheOwnersCancel() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let marker = home.appendingPathComponent("ran")
        let at = Date().addingTimeInterval(3600)
        let f = ISO8601DateFormatter()
        let client = Process()
        client.executableURL = Self.binary
        client.arguments = ["run", "--name", "t44", "--at", f.string(from: at), "--", "/usr/bin/touch", marker.path]
        client.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        let out = Pipe()
        client.standardOutput = out
        client.standardError = FileHandle.nullDevice
        try client.run()
        // A red check that breaks the detach leaves this client waiting an hour: it goes with the test.
        defer { if client.isRunning { kill(client.processIdentifier, SIGKILL) } }
        try #require(Subprocess.waitForExit(client, seconds: 60), "a timed run returns at once")
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(client.terminationStatus == 0, "exit \(client.terminationStatus): \(said)")
        #expect(said.hasPrefix("set — starts at ") && said.contains("id: ") && said.contains("log: "), "\(said)")
        soon { !files.requests().isEmpty }
        let asked = files.requests().first
        let request = try #require(asked, "the detached run asked")
        defer { kill(request.client.pid, SIGKILL) }
        #expect(request.client.pid != client.processIdentifier, "it waits in its own process")
        #expect(abs((request.startAfter ?? .distantPast).timeIntervalSince(at)) < 1)
        #expect(said.contains("id: \(request.id)"))
        // The owner's Cancel: the state names it, then its client gets SIGTERM (`GateDesk.cancel`).
        var told = try #require(files.state())
        told.cancelled = [request.id]
        try files.publish(told)
        kill(request.client.pid, SIGTERM)
        soon { files.done(request.id) != nil }
        let done = files.done(request.id)
        #expect(done?.waitEnd == .cancelledByOwner, "\(String(describing: done))")
        #expect(!FileManager.default.fileExists(atPath: marker.path), "the job ran")
    }

    /// T93: a job paused by the conductor or the owner (SIGSTOP) still ends when its agent stops it — MCP's cancel_job
    /// or a SIGTERM to its `steinra run`. The client passed TERM on without a wake-up, so the job stayed frozen, holding
    /// its memory, until something resumed it (the owner's Stop in My jobs wakes it first: `ProcessControl.send`).
    @Test func aStopReachesAJobThatIsPaused() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let client = Process()
        client.executableURL = Self.binary
        // A job that catches TERM, as renders and model servers do: a stopped process with TERM's default action dies
        // at once, one with a handler only once it runs again (measured 2026-12-05 with `sleep` and a `trap`).
        client.arguments = ["run", "--name", "t93", "--", "/bin/sh", "-c",
                            "trap 'exit 143' TERM; for i in $(seq 1 300); do sleep 0.2; done"]
        client.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        client.standardError = FileHandle.nullDevice
        try client.run()
        defer { if client.isRunning { kill(client.processIdentifier, SIGKILL) } }
        soon { !files.requests().isEmpty }
        let asked = files.requests().first
        let id = try #require(asked?.id, "the client asked")
        try files.write(grant: GateGrant(id: id, grantedAt: Date()))
        soon { files.request(id)?.child != nil }
        let job = try #require(files.request(id)?.child, "the job started").pid
        defer { kill(job, SIGKILL) }
        soon { ProcessProbe().read()?.contains { $0.ppid == job } == true }  // its first step runs, so its trap stands
        kill(job, SIGSTOP)  // as the conductor's pause step does
        soon { ProcessProbe.isStopped(job) }
        kill(client.processIdentifier, SIGTERM)
        try #require(Subprocess.waitForExit(client, seconds: 60), "the client ended: the paused job got the stop")
        #expect(client.terminationStatus == 128 + SIGTERM, "exit \(client.terminationStatus)")
        #expect(files.done(id)?.exitCode == 128 + SIGTERM)
    }

    /// Runs `steinra run` as given, in a home of its own where a job is granted at once, until its job has started.
    /// - body: the client, its job's process and the home; everything still running of them is ended after it.
    private func granted(_ program: URL, _ arguments: [String], _ body: (Process, pid_t, URL) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let client = Process()
        (client.executableURL, client.arguments, client.standardError) = (program, arguments, FileHandle.nullDevice)
        client.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path, "MARK": home.path + "/mark"]) { $1 }
        try client.run()
        defer { if client.isRunning { kill(client.processIdentifier, SIGKILL) } }
        soon { !files.requests().isEmpty }
        let id = try #require(files.requests().first?.id, "the client asked")
        try files.write(grant: GateGrant(id: id, grantedAt: Date()))
        soon { files.request(id)?.child != nil }
        let job = try #require(files.request(id)?.child, "the job started").pid
        defer { kill(job, SIGKILL) }
        try body(client, job, home.appendingPathComponent("mark"))
    }

    /// A stop that ended only the shell left the render behind a pipe running, on no list and with its memory uncounted (T205).
    @Test func aStopReachesEveryProcessOfTheJob() throws {
        try granted(Self.binary, ["run", "--name", "t205", "--", "/bin/zsh", "-c", "/bin/sh -c 'sleep 2; touch \"$MARK\"' | cat; true"]) { client, _, mark in
            usleep(500_000)
            kill(client.processIdentifier, SIGTERM)
            try #require(Subprocess.waitForExit(client, seconds: 60))
            #expect(client.terminationStatus == 128 + SIGTERM, "exit \(client.terminationStatus)")
            usleep(2_500_000)
            #expect(!FileManager.default.fileExists(atPath: mark.path), "the step behind the pipe ended with its shell")
        }
    }

    /// T206: a `steinra run` inside the job waited on for its own grant after the job was stopped, and rendered later.
    @Test func aStopReachesARunInsideTheJob() throws {
        // Under its real name: a client is known by it, and as "PulseGate" the inner one was any program of the job's.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gate-inner-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let steinra = folder.appendingPathComponent("steinra")
        try FileManager.default.copyItem(at: Self.binary, to: steinra)
        let line = "'\(steinra.path)' run --name inner -- /usr/bin/touch \"$MARK\"; sleep 20"
        try granted(steinra, ["run", "--name", "outer", "--", "/bin/sh", "-c", line]) { client, _, mark in
            let files = GateFiles(root: mark.deletingLastPathComponent().appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
            func inner() -> Bool { files.requests().contains { $0.name == "inner" } }
            try #require(soon(inner), "the inner run asked")
            kill(client.processIdentifier, SIGTERM)
            try #require(Subprocess.waitForExit(client, seconds: 60))
            #expect(soon { !inner() }, "it waits no more")
            for r in files.requests() where r.name == "inner" { kill(r.client.pid, SIGKILL) }  // with the rule broken it would wait on
        }
    }

    /// `nohup steinra run … &` outlives its Terminal tab: a signal its caller ignores stays ignored, for the job too (T205).
    @Test func aSignalTheCallerIgnoresEndsNothing() throws {
        let line = "trap '' HUP; exec \"$0\" run --name hup -- /bin/sh -c 'sleep 1; touch \"$MARK\"'"
        try granted(URL(fileURLWithPath: "/bin/sh"), ["-c", line, Self.binary.path]) { client, job, mark in
            kill(client.processIdentifier, SIGHUP)
            kill(job, SIGHUP)   // the tab's whole process group gets it
            try #require(Subprocess.waitForExit(client, seconds: 60))
            #expect(client.terminationStatus == 0 && FileManager.default.fileExists(atPath: mark.path), "exit \(client.terminationStatus)")
        }
    }

    /// A job started through the agent server in a throwaway home, granted, with its `steinra run` killed.
    /// - steps: the programs its shell runs once all of it stands. By name: the owner's login files start helpers of their own first, and on a
    ///   loaded Mac one of those was taken for the step.
    private func orphaned(_ command: String, steps: [String], _ body: (_ job: JobKey, _ whole: [JobKey], _ id: String, _ home: URL, _ files: GateFiles) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let queued = try Self.call("run_job", ["name": "t207", "command": command, "folder": "/tmp"], home: home)
        try #require(!queued.isError && soon { !files.requests().isEmpty }, "\(queued.text)")
        let asked = try #require(files.requests().first)
        defer { kill(asked.client.pid, SIGKILL) }
        try files.write(grant: GateGrant(id: asked.id, grantedAt: Date()))
        try #require(soon { files.request(asked.id)?.child != nil }, "the job started")
        let job = try #require(files.request(asked.id)?.child)
        func all() -> [ProcessRow] { ProcessTree.everything(under: job.pid, rows: ProcessProbe().read(includeUnreadable: true) ?? [], myUID: getuid()) }
        let started = soon { all().dropFirst().map { ActiveWork.exe($0.path) }.sorted() == steps.sorted() }, whole = all().map(JobKey.init)
        defer { for key in whole where ProcessProbe.alive(key) { kill(key.pid, SIGKILL) } }
        try #require(started, "\(whole)")
        kill(asked.client.pid, SIGKILL)
        try #require(soon { !ProcessProbe.alive(asked.client) })
        try body(job, whole, asked.id, home, files)
    }

    /// T207 (the laptop's T205): a job whose `steinra run` was killed runs on, and cancel_job said "it left the line" over a render that went
    /// on. All of it ends: the shell, what stands behind its pipe, a pause with a handler of its own in it.
    @Test func cancelEndsAJobWhoseRunWasKilled() throws {
        try orphaned("trap 'exit 143' TERM; /bin/sleep 61 | /bin/cat; true", steps: ["sleep", "cat"]) { job, whole, id, home, files in
            kill(job.pid, SIGSTOP)
            #expect(soon { ProcessProbe.isStopped(job.pid) })
            let answer = try Self.call("cancel_job", ["id": id], home: home)
            #expect(!answer.isError && answer.text.contains("pid \(job.pid), was ended"), "\(answer.text)")
            #expect(!whole.contains(where: ProcessProbe.alive) && files.request(id) == nil)
            #expect(try Self.call("job_status", ["id": id], home: home).text.hasPrefix("ended · exit code 143"))
            #expect(try Self.call("cancel_job", ["id": id], home: home) == ("already ended", true) && !files.stopAsked(id))
        }
    }

    /// T207: its shell ends at once and a step of it takes longer: the answer named the dead shell, the next one said "it left the line" over
    /// the living step, and Steinra gave its place and memory away.
    @Test func aStepThatOutlivesTheCancelIsNamedAndKeepsThePlace() throws {
        // Two minutes at most: a suite stopped in the middle left one that nothing but a SIGKILL ends, a row of its own in My jobs (T210).
        try orphaned("/usr/bin/perl -e '$SIG{TERM} = sub {}; $| = 1; print qq(handles\\n); sleep 1 for 1..120'; true", steps: ["perl"]) { job, whole, id, home, files in
            let step = try #require(whole.last)
            // Its own handler stands: asked before, it ended like any other.
            try #require(soon { (try? String(contentsOf: files.logsDir.appendingPathComponent(id + ".log"), encoding: .utf8))?.contains("handles") == true })
            let answer = try Self.call("cancel_job", ["id": id], home: home)
            #expect(answer.isError && answer.text.contains("pid \(step.pid) has not ended"), "\(answer.text)")
            #expect(!ProcessProbe.alive(job) && ProcessProbe.alive(step) && files.request(id)?.child == step)
            let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0), now: Date(), paused: [], alive: ProcessProbe.alive)
            #expect(look.state.running.map(\.pid) == [step.pid] && look.dropped.isEmpty)
            kill(step.pid, SIGKILL)
            #expect(soon { !ProcessProbe.alive(step) })
            _ = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0), now: Date(), paused: [], alive: ProcessProbe.alive)
            #expect(try Self.call("job_status", ["id": id], home: home).text.hasPrefix("ended without a record"))
        }
    }

    /// T207 (the laptop's T205): a cancel right after run_job, before its `steinra run` had asked, was told "unknown id", and the job ran.
    @Test func aRunCancelledBeforeItAskedStartsNothing() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        // All there is of a run_job in its first moment: the log its run writes to.
        try FileManager.default.createDirectory(at: files.logsDir, withIntermediateDirectories: true)
        try Data().write(to: files.logsDir.appendingPathComponent("ee.log"))
        #expect(try Self.call("cancel_job", ["id": "ee"], home: home) == ("asked to stop", false))
        #expect(files.stopAsked("ee"))
        #expect(try Self.call("cancel_job", ["id": "ff"], home: home) == ("unknown id", true))
        #expect(!files.stopAsked("ff"))
        let mark = home.appendingPathComponent("ran"), run = Process()
        (run.executableURL, run.arguments) = (Self.binary, ["run", "--via", "mcp", "--id", "ee", "--name", "t207", "--", "/usr/bin/touch", mark.path])
        run.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        run.standardError = FileHandle.nullDevice
        try run.run()
        defer { if run.isRunning { kill(run.processIdentifier, SIGKILL) } }
        try #require(Subprocess.waitForExit(run, seconds: 60), "it read the stop and left the line")
        #expect(run.terminationStatus == 128 + SIGTERM && files.done("ee")?.waitEnd == .stoppedWhileWaiting, "exit \(run.terminationStatus)")
        #expect(files.request("ee") == nil && !files.stopAsked("ee") && !FileManager.default.fileExists(atPath: mark.path))
    }

    /// Right after the Mac woke, Steinra's last look is old and Steinra is there: opening it then would show its window.
    @Test func theAppItselfIsKnownAmongTheProcesses() {
        func row(_ path: String, uid: UInt32 = 501) -> ProcessRow { ProcessRow(pid: 9, path: path, uid: uid, footprint: 0) }
        #expect(GateFiles.appRuns([row("/Applications/Steinra.app/Contents/MacOS/Steinra")], myUID: 501))
        #expect(!GateFiles.appRuns([row("/Applications/Steinra.app/Contents/Helpers/steinra"), row("/Applications/Steinra.app/Contents/MacOS/Steinra", uid: 502)], myUID: 501))
    }

    /// T82: once Steinra names who holds the GPU, `steinra status` prints it and a waiting GPU job's line says it at once.
    @Test func statusAndAWaitingGPUJobNameWhoHoldsTheGPU() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        let id = GateFiles.newID()
        let holders = [GPUHolder(pid: 4120, name: "Blender", percent: 82), GPUHolder(pid: 168, name: "WindowServer", percent: 6)]
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 97,
                                    waiting: [.init(id: id, name: "render", place: 1, wait: .gpuBusy(percent: 97, limit: 80))],
                                    running: [], gpuHolders: holders))
        let env = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }

        let status = Process()
        status.executableURL = Self.binary
        status.arguments = ["status"]
        status.environment = env
        let out = Pipe()
        status.standardOutput = out
        try status.run()
        try #require(Subprocess.waitForExit(status, seconds: 60))
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(said.contains("GPU held by: Blender 82 % (pid 4120), WindowServer 6 % (pid 168)"), "\(said)")
        // MCP's job_status for the same wait (an MCP job's own line goes to its log, which an agent may not read).
        try files.ask(GateRequest(id: id, name: "render", folder: "/tmp", command: ["true"], needRAM: nil, gpu: true,
                                  client: JobKey(pid: getpid(), started: nil), askedAt: Date(), via: "mcp"))
        let job = try Self.call("job_status", ["id": id], home: home)
        #expect(job.text.hasPrefix("waiting · #1 · GPU is 97 % busy — starts under 80 %; held by Blender 82 % (pid 4120)"), "\(job.text)")
        files.withdraw(id)

        let client = Process()
        client.executableURL = Self.binary
        client.arguments = ["run", "--id", id, "--gpu", "--name", "render", "--", "/usr/bin/true"]
        client.environment = env
        let err = Pipe()
        client.standardError = err
        // Read off the pipe as it comes, never blocking: with the line broken (a red check) the client would wait on,
        // and once the state goes stale it would open the owner's Steinra.
        let heard = Heard()
        err.fileHandleForReading.readabilityHandler = { heard.add($0.availableData) }
        try client.run()
        defer { if client.isRunning { kill(client.processIdentifier, SIGKILL) } }
        soon { heard.text.contains("held by") }
        // Killed, not asked: its last record, written after this test had removed the home, made the folder again (T207).
        kill(client.processIdentifier, SIGKILL)
        err.fileHandleForReading.readabilityHandler = nil
        let lines = heard.text
        #expect(lines.contains("GPU is 97 % busy — starts under 80 %; held by Blender 82 % (pid 4120)"), "\(lines)")
    }

    final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func add(_ d: Data) { lock.withLock { data += d } }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    /// A closed Terminal tab: what `steinra run` says as it ends went to a screen that is gone, and it crashed there (a report on the owner's Mac, 2026-12-22).
    @Test func aRunWhoseTerminalIsGoneEndsWithoutACrash() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        var screen: Int32 = -1, tab: Int32 = -1
        try #require(openpty(&screen, &tab, nil, nil, nil) == 0)
        let run = Process(), terminal = FileHandle(fileDescriptor: tab, closeOnDealloc: false)
        (run.executableURL, run.arguments) = (Self.binary, ["run", "--name", "tab", "--", "/bin/sleep", "1"])
        run.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        (run.standardInput, run.standardOutput, run.standardError) = (terminal, terminal, terminal)
        try run.run()
        defer { if run.isRunning { kill(run.processIdentifier, SIGKILL) } }
        try #require(soon { !files.requests().isEmpty }, "it waits for its turn")
        close(tab)
        close(screen)
        kill(run.processIdentifier, SIGTERM)
        try #require(Subprocess.waitForExit(run, seconds: 60))
        #expect(run.terminationReason == .exit && run.terminationStatus == 128 + SIGTERM, "\(run.terminationReason.rawValue) \(run.terminationStatus)")
        #expect(files.requests().isEmpty, "its place in the line is given back")
    }

    /// T245, looked for here after the laptop's 58afec1c: Ctrl-C reaches the job and its `steinra run` at once. A job that answers it with exit 0 and is gone at once is no
    /// whole run all the same, or its few seconds stand in the ledger as the time it takes.
    @Test func aJobEndedByCtrlCSaysSoAlsoWhenItAnswersWithZero() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let ready = home.appendingPathComponent("ready"), run = Process()
        (run.executableURL, run.arguments) = (Self.binary, ["run", "--name", "c", "--id", "c1", "--", "/usr/bin/perl", "-e", "$SIG{INT} = sub { exit 0 }; open(F, '>', '\(ready.path)'); close F; sleep 30"])
        run.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        (run.standardInput, run.standardOutput, run.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try run.run()
        let group = run.processIdentifier
        defer { if run.isRunning { kill(-group, SIGKILL) } }
        try #require(getpgid(group) == group, "a group of its own, as a terminal's front job has")
        try #require(soon { !files.requests().isEmpty }, "it waits for its turn")
        try files.write(grant: GateGrant(id: "c1", grantedAt: Date()))
        try #require(soon { FileManager.default.fileExists(atPath: ready.path) }, "the job runs")
        kill(-group, SIGINT)
        try #require(Subprocess.waitForExit(run, seconds: 60))
        let done = files.done("c1")
        #expect(run.terminationStatus == 0 && done?.exitCode == 0 && done?.stopped == true, "\(String(describing: done))")
    }

    /// T269: a suite's step that asks for itself says which job it was asked in, or it would be held for its own suite, which waits for it.
    @Test func aJobKnowsWhichJobItRunsInAndItsStepsSayIt() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let told = home.appendingPathComponent("told"), run = Process()
        (run.executableURL, run.arguments) = (Self.binary, ["run", "--id", "step1", "--", "/bin/sh", "-c", "printf %s \"$\(Gate.insideVariable)\" > '\(told.path)'"])
        run.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path, Gate.insideVariable: "suite1"]) { $1 }
        (run.standardInput, run.standardOutput, run.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try run.run()
        defer { if run.isRunning { kill(run.processIdentifier, SIGKILL) } }
        try #require(soon { files.request("step1") != nil }, "it waits for its turn")
        #expect(files.request("step1")?.inside == "suite1")
        try files.write(grant: GateGrant(id: "step1", grantedAt: Date()))
        try #require(Subprocess.waitForExit(run, seconds: 60))
        #expect(try String(contentsOf: told, encoding: .utf8) == "step1", "its own steps are its, not the suite's")
    }

    /// T271 and the laptop's T258 and T266: what a job's agent hears of it from Steinra. - then: what stands in the state or the grant once the job runs, and what ends it.
    func told(_ end: String, _ then: (GateFiles, _ state: (GateState.Job) throws -> Void, GateState.Job) throws -> Void) throws -> (said: String, done: GateFiles.Done?, code: Int32) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        func publish(_ jobs: [GateState.Job]) throws { try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .critical, gpuBusy: 0, waiting: [], running: jobs)) }
        try publish([])
        let said = home.appendingPathComponent("said"), go = home.appendingPathComponent("go"), run = Process()
        FileManager.default.createFile(atPath: said.path, contents: nil)
        (run.executableURL, run.arguments) = (Self.binary, ["run", "--id", "film", "--ram", "6", "--", "/bin/sh", "-c", "while [ ! -e '\(go.path)' ]; do sleep 0.1; done; \(end)"])
        run.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        (run.standardInput, run.standardOutput, run.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, try FileHandle(forWritingTo: said))
        try run.run()
        defer { FileManager.default.createFile(atPath: go.path, contents: nil); if run.isRunning { kill(run.processIdentifier, SIGKILL) } }
        try #require(soon { files.request("film") != nil })
        try files.write(grant: GateGrant(id: "film", grantedAt: Date()))
        try #require(soon { files.request("film")?.child != nil })
        let job = GateState.Job(id: "film", name: "film", pid: files.request("film")?.child?.pid, gpu: false, needRAM: 6 << 30, grantedAt: Date(), paused: false)
        func words() -> String { (try? String(contentsOf: said, encoding: .utf8)) ?? "" }
        try then(files, { job in
            let before = words()
            // It reads the state every five seconds.
            if job.paused { try #require(soon { try? publish([job]); return words() != before }, "it says that the job stands") } else { try publish([job]) }
        }, job)
        FileManager.default.createFile(atPath: go.path, contents: nil)
        try #require(Subprocess.waitForExit(run, seconds: 60))
        return (words(), files.done("film"), run.terminationStatus)
    }

    @Test func anAgentHearsWhatItsJobHeldAndThatItStoodPaused() throws {
        let heard = try told("exit 3") { _, state, job in
            var job = job
            (job.mostMemory, job.paused) = (14 << 30, true)
            try state(job)
            job.paused = false
            try state(job)
        }
        #expect(heard.said.contains("the job is paused: memory is red, and it has held 14.0 GB where it asked 6.0 GB"), "\(heard.said)")
        #expect(heard.said.contains("most memory 14.0 GB, asked 6.0 GB: next time --ram 14") && heard.code == 3, "\(heard.said)")
        #expect(heard.done?.mostMemory == 14 << 30 && heard.done?.stopped == nil && heard.done?.byOwner == nil)
    }

    @Test func anAgentHearsThatTheOwnerStoppedItsJob() throws {
        let heard = try told("exit 1") { files, state, job in
            var job = job
            job.mostMemory = 14 << 30
            try state(job)
            files.markStopped([try #require(files.request("film")?.child)], at: Date())
        }
        #expect(heard.said.contains(GateText.stoppedByOwner) && !heard.said.contains("next time --ram"), "\(heard.said)")
        #expect(heard.done?.byOwner == true && heard.done?.stopped == true && heard.code == 1)
    }

    /// T270: in the sandbox an agent's commands run in (Claude Code's own rule: read anything, write its temporary folder), as macOS itself holds it. The run ended
    /// with "could not write the request" there, exit 75, and the agent started its job without a turn.
    @Test func aSandboxedAgentGetsItsTurn() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)").resolvingSymlinksInPath()
        let root = home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"), side = GateFiles.side(of: root)
        defer { for f in [home, side] { try? FileManager.default.removeItem(at: f) } }
        let files = GateFiles(root: root, side: side)
        // Steinra writes it every 5 s: written once, it would be old for a run that begins late on a loaded Mac, which then takes Steinra for closed.
        func steinraRuns() { try? files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: [])) }
        steinraRuns()
        let rules = "(version 1)(allow default)(deny file-write*)(allow file-write* (subpath \"/private/tmp/claude\") (subpath \"/dev\"))"
        let run = Process(), out = Pipe(), said = home.appendingPathComponent("said")
        FileManager.default.createFile(atPath: said.path, contents: nil)
        (run.executableURL, run.arguments) = (URL(fileURLWithPath: "/usr/bin/sandbox-exec"), ["-p", rules, Self.binary.path, "run", "--id", "boxed", "--", "/bin/echo", "it ran"])
        run.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        (run.standardInput, run.standardOutput, run.standardError) = (FileHandle.nullDevice, out, try FileHandle(forWritingTo: said))
        try run.run()
        defer { if run.isRunning { kill(run.processIdentifier, SIGKILL) } }
        let asked = soon { steinraRuns(); return files.request("boxed") != nil || !run.isRunning }
        try #require(asked && run.isRunning, "it asked, and waits for its turn; it said: \((try? String(contentsOf: said, encoding: .utf8)) ?? "")")
        try files.write(grant: GateGrant(id: "boxed", grantedAt: Date()))
        try #require(Subprocess.waitForExit(run, seconds: 60))
        #expect(run.terminationStatus == 0 && String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "it ran\n")
        #expect(files.done("boxed")?.exitCode == 0 && files.listedRequests().isEmpty)
    }

    /// T224: an agent that read the run's lines through a pipe and went (`2>&1 | head -1`): macOS ended the run at its next word, "starting" among them, so
    /// the job it had just been let run never did. The job itself is ended by a closed pipe, as it would be without Steinra.
    @Test func aRunWhoseReaderIsGoneRunsItsJobAllTheSame() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate")), proof = home.appendingPathComponent("ran")
        func state(_ running: [GateState.Job] = []) -> GateState { GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: running) }
        try files.publish(state())
        let run = Process(), said = Pipe()
        // `yes` writes into the closed pipe until macOS ends it: 128 + 13 is the job's own end.
        (run.executableURL, run.arguments) = (Self.binary, ["run", "--name", "pipe", "--id", "pipe1", "--", "/bin/sh", "-c", "touch '\(proof.path)'; /usr/bin/yes; exit $?"])
        run.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        (run.standardInput, run.standardOutput, run.standardError) = (FileHandle.nullDevice, said, said)
        try run.run()
        defer { if run.isRunning { kill(run.processIdentifier, SIGKILL) } }
        try #require(soon { !files.requests().isEmpty }, "it waits for its turn")
        // Both ends of ours: nobody reads any more.
        try said.fileHandleForReading.close()
        try said.fileHandleForWriting.close()
        let request = try #require(files.requests().first)
        try files.write(grant: GateGrant(id: request.id, grantedAt: Date()))
        try #require(Subprocess.waitForExit(run, seconds: 60))
        #expect(FileManager.default.fileExists(atPath: proof.path), "the job ran")
        #expect(run.terminationReason == .exit && run.terminationStatus == 128 + SIGPIPE, "\(run.terminationReason.rawValue) \(run.terminationStatus)")
        #expect(files.done(request.id)?.exitCode == 128 + SIGPIPE && files.done(request.id)?.stopped == nil && files.requests().isEmpty)
    }

    /// T199 (the laptop's 92464422): when Steinra cannot be told the job's process, the run says so; nobody did, and the job had no
    /// Pause in My jobs.
    @Test func aRequestThatCannotBeWrittenIsSaid() throws {
        // From this file's place, not the command's: a release's stands elsewhere (T220).
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PulseGate")
        let run = try String(contentsOf: sources.appendingPathComponent("GateRun.swift"), encoding: .utf8)
        #expect(!run.contains("try? files.ask(") && run.components(separatedBy: "do { try files.ask(request) } catch {").count == 3)
        // T207: judged again for "starting", a stop asked in the moment the run wrote its request was told "unknown id", and the job ran.
        let host = try String(contentsOf: sources.appendingPathComponent("main.swift"), encoding: .utf8)
        #expect(host.contains("stopEarly: { (try? files.askToStop($0)) != nil },"))
    }

    /// T196 (the laptop's 349d7398): a run given another job's id overwrote its request with itself as the client.
    @Test func aRunRefusesAnIDAnotherJobHolds() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gate-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = GateFiles(root: home.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)/gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        let theirs = GateRequest(id: "aa", name: "theirs", folder: "/", command: ["x"], needRAM: nil, gpu: false,
                                 client: JobKey(pid: getpid(), started: ProcessProbe.started(getpid())), askedAt: Date(timeIntervalSince1970: 1_800_000_000), via: "cli")
        try files.ask(theirs)
        let p = Process()
        p.executableURL = Self.binary
        p.arguments = ["run", "--id", "aa", "--", "/usr/bin/true"]
        p.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        p.standardError = FileHandle.nullDevice
        try p.run()
        defer { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        try #require(Subprocess.waitForExit(p, seconds: 60), "refused at once")
        #expect(p.terminationStatus == 64)
        #expect(files.request("aa") == theirs && files.done("aa") == nil)
    }
}
