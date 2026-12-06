import Darwin
import Foundation
import PulseCore

/// The one way Pulse runs a command-line tool (launchctl, osascript, tmutil, simctl, pkgutil, defaults). Three copies
/// lived in BackgroundProbe, LaunchControl and LoginItems (change scan T12, 2026-11-14): one read stdout to its end before
/// stderr — a tool writing more than a pipe holds (64 KB) to stderr would wait forever for a reader that never came —
/// none could stop a tool that did not answer, and a failure with an empty stderr showed the owner an empty error box.
public enum Subprocess {
    public enum Outcome: Sendable, Equatable {
        case exited(Int32)
        /// The tool could not be started at all (missing, not executable).
        case couldNotStart
        /// Stopped by Pulse after `timeout` seconds without an answer.
        case timedOut(seconds: Int)
    }

    public struct Result: Sendable {
        public var outcome: Outcome
        public var stdout: String
        public var stderr: String
        /// False when a grandchild kept a pipe open after the tool ended and the output was left unread: an empty
        /// stdout then means "not read", not "nothing" — a login list read that way said "no apps at login".
        public var complete = true

        public var succeeded: Bool { outcome == .exited(0) && complete }

        /// Why it did not succeed — never empty, never an exception's own text (PulseText words it). `name` is the
        /// tool as the owner would know it ("osascript", "launchctl").
        public func failure(_ name: String) -> Refusal {
            switch outcome {
            case .couldNotStart: return .couldNotStart(tool: name)
            case .timedOut(let s): return .timedOut(tool: name, seconds: s)
            case .exited(0) where !complete: return .outputUnread(tool: name)
            case .exited(let code):
                let said = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return said.isEmpty ? .exitedSilently(tool: name, code: code) : .toolSaid(said)
            }
        }
    }

    /// Waits for a process started elsewhere (a test's stand-in) to end, by polling with a deadline; false when it is
    /// still running then. Never `Process.waitUntilExit`: it waits on the caller's run loop, and called from a Swift
    /// concurrency thread it once never returned although its child had ended — the suite hung 10 min in
    /// ProcessControlTests, sampled inside `-[NSConcreteTask waitUntilExit]` → `mach_msg` (2026-11-19, LESSONS).
    @discardableResult public static func waitForExit(_ p: Process, seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while p.isRunning {
            if Date() >= deadline { return false }
            usleep(10_000)
        }
        return true
    }

    /// Runs `tool` and waits for it. With `timeout`, a tool still running after that many seconds gets SIGTERM, then
    /// SIGKILL two seconds later. nil waits as long as it takes — only for a step the owner is answering (macOS's
    /// password prompt) or one that must not be cut in half (deleting a simulator).
    /// `environment` is added to Steinra's own (Homebrew's switches that keep it offline, T79).
    public static func run(_ tool: String, _ args: [String], timeout: TimeInterval? = nil,
                           environment: [String: String] = [:]) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        if !environment.isEmpty {
            p.environment = ProcessInfo.processInfo.environment.merging(environment) { _, added in added }
        }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in ended.signal() }
        do { try p.run() } catch { return Result(outcome: .couldNotStart, stdout: "", stderr: "") }

        // Both pipes are drained at the same time, so neither can fill and block the tool. Each on a thread of its own,
        // not GCD's shared pool: a blocking read there waits for a free pool thread, and while other reads (a slow
        // tool's, an abandoned grandchild's) held them, a fresh tool's answer was not read within the 2 s below and
        // came back "unread" (2026-11-18, T33 — the health check starts six reads at once).
        let outBox = Box(), errBox = Box(), readers = DispatchGroup()
        for (handle, box) in [(out.fileHandleForReading, outBox), (err.fileHandleForReading, errBox)] {
            readers.enter()
            Thread.detachNewThread {
                box.data = handle.readDataToEndOfFile()
                readers.leave()
            }
        }

        var timedOut: Int?
        if let timeout {
            if ended.wait(timeout: .now() + timeout) == .timedOut {
                timedOut = Int(timeout.rounded())
                p.terminate()
                if ended.wait(timeout: .now() + 2) == .timedOut {
                    kill(p.processIdentifier, SIGKILL)
                    ended.wait()
                }
            }
        } else {
            ended.wait()
        }
        // A grandchild that inherited a pipe can keep it open after the tool ended; its output is then left unread
        // rather than waited for.
        let read = readers.wait(timeout: .now() + 2) == .success
        let text = { (b: Box) in read ? String(decoding: b.data, as: UTF8.self) : "" }
        return Result(outcome: timedOut.map { .timedOut(seconds: $0) } ?? .exited(p.terminationStatus),
                      stdout: text(outBox), stderr: text(errBox), complete: read)
    }

    /// Written by one reader thread, read only after the group says that thread finished.
    private final class Box: @unchecked Sendable { var data = Data() }
}
