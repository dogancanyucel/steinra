import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit
@testable import PulseProbes
import PulseStore

/// T275: Force Quit in Activity Monitor, or a `kill -9`, leaves nobody to wake what Steinra had paused. The real watcher in a throwaway home, a `sleep` in Steinra's place.
@Suite struct LeftPausedTests {
    final class Stage {
        let home = TestFolder("left-paused")
        var started: [Process] = []
        var support: URL { home.url.appendingPathComponent("Library/Application Support/\(ThisApp.bundleID)") }

        func start(_ path: String, _ arguments: [String]) throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = arguments
            p.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            started.append(p)
            return p
        }
        func key(_ p: Process) -> JobKey { JobKey(pid: p.processIdentifier, started: ProcessProbe.started(p.processIdentifier)) }
        func write(_ keys: [JobKey], to file: String) throws { try StoredJSON<[JobKey]>(url: support.appendingPathComponent(file), fresh: []).save(keys) }
        func list(_ file: String) -> [JobKey]? { if case .ok(let keys) = StoredJSON<[JobKey]>(url: support.appendingPathComponent(file), fresh: []).load() { keys } else { nil } }
        func watch(_ steinra: Process) throws -> Process { try start(GateCommandTests.binary.path, ["keep-up", "--pid", String(steinra.processIdentifier)]) }
        deinit {
            // With what they started: a test that stops half way left its shell's `sleep` behind.
            let own = Set(started.map(\.processIdentifier))
            for r in ProcessProbe.shared.read() ?? [] where own.contains(r.ppid) { kill(r.pid, SIGKILL) }
            for p in started where p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }
    /// By its priority, 4 in background mode and 31 out of it: `getpriority(PRIO_DARWIN_PROCESS)` says 0 of another process either way.
    static func isSlowed(_ pid: Int32) -> Bool {
        let said = Subprocess.run("/bin/ps", ["-o", "pri=", "-p", String(pid)], timeout: 60).stdout
        return Int(said.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 < 10 } ?? false
    }

    @Test func aKilledSteinrasJobsRunAgainAtOnce() throws {
        let stage = Stage(), steinra = try stage.start("/bin/sleep", ["300"]), paused = try stage.start("/bin/sleep", ["300"])
        // Slowed, and what it has started since is on no list.
        let slowed = try stage.start("/bin/sh", ["-c", "sleep 300 & wait"])
        kill(paused.processIdentifier, SIGSTOP)
        ProcessControl.background(true, [stage.key(slowed)])
        var child: Int32?
        soon {
            child = ProcessProbe.shared.read()?.first { $0.ppid == slowed.processIdentifier && $0.path == "/bin/sleep" }?.pid
            return child != nil
        }
        let born = try #require(child)
        // On a loaded Mac a stop and a priority show a moment after the call (T307), and one of them, asked once, had not taken hold a minute later (2026-12-27): asked until they do.
        try #require(soon {
            kill(paused.processIdentifier, SIGSTOP)
            ProcessControl.background(true, [stage.key(slowed), JobKey(pid: born, started: ProcessProbe.started(born))])
            return ProcessProbe.isStopped(paused.processIdentifier) && Self.isSlowed(slowed.processIdentifier) && Self.isSlowed(born)
        }, "the stage stands")
        try stage.write([stage.key(paused)], to: "held.json")
        try stage.write([stage.key(slowed)], to: "slowed.json")

        let watcher = try stage.watch(steinra)
        kill(steinra.processIdentifier, SIGKILL)
        try #require(Subprocess.waitForExit(watcher, seconds: 60))
        #expect(soon { !ProcessProbe.isStopped(paused.processIdentifier) && !Self.isSlowed(slowed.processIdentifier) && !Self.isSlowed(born) })
        #expect(stage.list("held.json") == [] && stage.list("slowed.json") == [], "the next start wakes nothing he has stopped himself since")
    }

    /// A script closed Steinra for a moment: his pauses stay for the next one (T174).
    @Test func aCloseThatKeepsHisPausesKeepsThem() throws {
        let stage = Stage(), steinra = try stage.start("/bin/sleep", ["300"]), paused = try stage.start("/bin/sleep", ["300"])
        kill(paused.processIdentifier, SIGSTOP)
        try stage.write([stage.key(paused)], to: "held.json")
        let files = GateFiles(root: stage.support.appendingPathComponent("gate"))
        try files.publish(GateState(time: Date(), availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [], running: []))
        files.markClosed(.backSoon)
        let watcher = try stage.watch(steinra)
        kill(steinra.processIdentifier, SIGKILL)
        try #require(Subprocess.waitForExit(watcher, seconds: 60))
        #expect(ProcessProbe.isStopped(paused.processIdentifier) && stage.list("held.json") == [stage.key(paused)])
    }

    /// A pid another program has taken by now is not touched, and a list nobody can read is left for the start.
    @Test func onlyWhatSteinraHeldIsWoken() throws {
        let stage = Stage(), other = try stage.start("/bin/sleep", ["300"])
        kill(other.processIdentifier, SIGSTOP)
        try stage.write([JobKey(pid: other.processIdentifier, started: Date(timeIntervalSince1970: 1))], to: "held.json")
        #expect(LeftPaused.giveBack(in: stage.support) == (0, 0) && ProcessProbe.isStopped(other.processIdentifier))
        try Data("{".utf8).write(to: stage.support.appendingPathComponent("held.json"))
        #expect(LeftPaused.giveBack(in: stage.support) == (0, 0) && FileManager.default.contents(atPath: stage.support.path + "/held.json") == Data("{".utf8))
    }
}
