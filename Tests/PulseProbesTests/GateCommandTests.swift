import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// The `steinra` command itself (Sources/PulseGate), run as the agents run it, always in a throwaway home
/// (`CFFIXED_USER_HOME` moves Application Support; HOME does not), so the owner's gate is never touched — not even by a
/// red check that breaks the guard a test relies on (T39: one queued three real jobs).
@Suite struct GateCommandTests {
    static let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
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
        try #require(Subprocess.waitForExit(p, seconds: 10), "steinra mcp ended")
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
        defer { if client.isRunning { client.terminate() } }
        var asked: GateRequest?
        for _ in 0..<100 where asked == nil {
            asked = files.requests().first
            if asked == nil { usleep(50_000) }
        }
        let id = try #require(asked?.id, "the client asked")
        try files.write(grant: GateGrant(id: id, grantedAt: Date()))
        kill(client.processIdentifier, SIGTERM)
        try #require(Subprocess.waitForExit(client, seconds: 10), "the client ended")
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
        defer { if client.isRunning { client.terminate() } }
        try #require(Subprocess.waitForExit(client, seconds: 10), "a timed run returns at once")
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(client.terminationStatus == 0, "exit \(client.terminationStatus): \(said)")
        #expect(said.hasPrefix("set — starts at ") && said.contains("id: ") && said.contains("log: "), "\(said)")
        var asked: GateRequest?
        for _ in 0..<100 where asked == nil {
            asked = files.requests().first
            if asked == nil { usleep(50_000) }
        }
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
        var done: GateFiles.Done?
        for _ in 0..<100 where done == nil {
            done = files.done(request.id)
            if done == nil { usleep(50_000) }
        }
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
        defer { if client.isRunning { client.terminate() } }
        var asked: GateRequest?
        for _ in 0..<100 where asked == nil {
            asked = files.requests().first
            if asked == nil { usleep(50_000) }
        }
        let id = try #require(asked?.id, "the client asked")
        try files.write(grant: GateGrant(id: id, grantedAt: Date()))
        var child: JobKey?
        for _ in 0..<100 where child == nil {
            child = files.request(id)?.child
            if child == nil { usleep(50_000) }
        }
        let job = try #require(child, "the job started").pid
        defer { kill(job, SIGKILL) }
        kill(job, SIGSTOP)  // as the conductor's pause step does
        usleep(200_000)
        kill(client.processIdentifier, SIGTERM)
        try #require(Subprocess.waitForExit(client, seconds: 10), "the client ended: the paused job got the stop")
        #expect(client.terminationStatus == 128 + SIGTERM, "exit \(client.terminationStatus)")
        #expect(files.done(id)?.exitCode == 128 + SIGTERM)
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
        try #require(Subprocess.waitForExit(status, seconds: 10))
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
        defer { if client.isRunning { client.terminate() } }
        for _ in 0..<100 where !heard.text.contains("held by") { usleep(50_000) }
        client.terminate()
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
}
