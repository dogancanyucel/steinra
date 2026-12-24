import Foundation
import Testing
import TestSupport
@testable import PulseProbes
import PulseCore

/// The one tool runner (T14): output from both pipes, a timeout that really stops the tool, and a failure text that is
/// never empty and never an exception's own words.
@Suite struct SubprocessTests {
    @Test func readsBothPipesAndTheExitCode() {
        let r = Subprocess.run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
        #expect(r.outcome == .exited(3))
        #expect(r.stdout == "out\n" && r.stderr == "err\n")
        #expect(r.failure("sh") == .toolSaid("err"))
    }

    /// 200 KB on stderr before anything on stdout: a runner that drains stdout first never returns.
    @Test(.timeLimit(.minutes(1))) func aToolFillingStderrDoesNotHang() {
        let r = Subprocess.run("/bin/sh", ["-c", "head -c 200000 /dev/zero >&2; echo done"], timeout: 50)
        #expect(r.outcome == .exited(0))
        #expect(r.stdout == "done\n" && r.stderr.utf8.count == 200_000)
    }

    @Test func aToolThatDoesNotAnswerIsStopped() {
        let start = Date()
        let r = Subprocess.run("/bin/sleep", ["30"], timeout: 1)
        #expect(r.outcome == .timedOut(seconds: 1))
        #expect(Date().timeIntervalSince(start) < 25, "long before its own end")
        #expect(r.failure("sleep") == .timedOut(tool: "sleep", seconds: 1))
    }

    @Test func aToolThatCannotStartSaysSoInPlainWords() {
        let r = Subprocess.run("/nonexistent/tool", [])
        #expect(r.outcome == .couldNotStart)
        #expect(r.failure("tool") == .couldNotStart(tool: "tool"))
    }

    /// osascript failing with nothing on stderr showed an empty error box.
    @Test func aSilentFailureStillSaysSomething() {
        let r = Subprocess.run("/bin/sh", ["-c", "exit 1"])
        #expect(r.failure("osascript") == .exitedSilently(tool: "osascript", code: 1))
        let checked = LaunchControl.runChecked("/bin/sh", ["-c", "exit 4"])
        #expect(checked.0 == 4 && checked.1 == .exitedSilently(tool: "sh", code: 4))
    }

    @Test func loginItemsExplainARefusalAndATimeout() {
        let refused = Subprocess.Result(outcome: .exited(1), stdout: "", stderr: "execution error: Not authorized (-1743)")
        #expect(LoginItems.refusal(refused) == .automationNotAllowed)
        let slow = Subprocess.Result(outcome: .timedOut(seconds: 180), stdout: "", stderr: "")
        #expect(LoginItems.refusal(slow) == .systemEventsWaiting(.timedOut(tool: "System Events", seconds: 180)))
    }

    /// A grandchild that keeps stdout open past the tool's end: the output is not waited for, and the result says it
    /// was not read instead of passing "" off as the answer (change scan T14).
    @Test func outputLeftUnreadIsNotASuccess() {
        let r = Subprocess.run("/bin/sh", ["-c", "sleep 6 & echo hi"], timeout: 60)
        #expect(r.outcome == .exited(0) && !r.complete && !r.succeeded)
        #expect(r.failure("sh") == .outputUnread(tool: "sh"))
    }

    /// The pipes are read on threads of their own. They were read on GCD's shared utility pool (2026-11-18, T33): while
    /// other work held that pool's threads — readers of slow tools, a test suite — a fresh tool's readers waited
    /// past the 2 s allowed after it ended, and its answer read as unread (the health check's six reads at once hit it).
    @Test func aBusyThreadPoolDoesNotLoseAToolsOutput() {
        let release = DispatchSemaphore(value: 0)
        let busy = DispatchGroup()
        for _ in 0..<128 {
            busy.enter()
            DispatchQueue.global(qos: .utility).async { _ = release.wait(timeout: .now() + 8); busy.leave() }
        }
        let r = Subprocess.run("/bin/sh", ["-c", "echo x"], timeout: 60)
        for _ in 0..<128 { release.signal() }
        busy.wait()
        #expect(r.succeeded && r.stdout == "x\n")
    }

    /// A failed read is nil, never "": "" was read as no agents loaded, no snapshot, no simulator, no receipt.
    @Test func aFailedReadIsNilNotEmpty() {
        #expect(BackgroundProbe.run("/bin/sh", ["-c", "echo x"]) == "x\n")
        #expect(BackgroundProbe.run("/bin/sh", ["-c", "echo partial; exit 1"]) == nil)
        #expect(BackgroundProbe.run("/nonexistent/tool", []) == nil)
    }

    /// A tool that ignores SIGTERM is killed two seconds later; the run still returns.
    @Test func aToolIgnoringTheStopIsKilled() {
        let start = Date()
        let r = Subprocess.run("/bin/sh", ["-c", "trap '' TERM; while :; do sleep 0.2; done"], timeout: 1)
        #expect(r.outcome == .timedOut(seconds: 1))
        #expect(Date().timeIntervalSince(start) < 25)
    }
}

/// The bounded wait that replaced `waitUntilExit`: it gives up at its deadline on a process still running, and sees
/// the end of one that has stopped.
@Suite struct SubprocessWaitTests {
    /// Called from one of Swift's own threads Foundation's wait never returned although its child had ended, and the whole suite stood for ten minutes (2026-11-19); a month later five
    /// tests waited so again.
    @Test func nobodyOnTheMacWaitsWithoutADeadline() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var read = 0, found: [String] = []
        for folder in ["Sources", "Tests"] {
            for case let file as URL in try #require(FileManager.default.enumerator(at: repo.appendingPathComponent(folder), includingPropertiesForKeys: nil)) where file.pathExtension == "swift" {
                read += 1
                // Windows' own: a target of its, and what stands under its `#if`.
                let text = try String(contentsOf: file, encoding: .utf8).replacing(/(?s)#if os\(Windows\).*?#(?:else|endif)/, with: "")
                if !file.path.contains("/PulseWin"), text.contains("." + "waitUntilExit()") { found.append(file.lastPathComponent) }
            }
        }
        #expect(read > 400 && found == [], "Subprocess.run, or Subprocess.waitForExit")
    }

    /// T196: Foundation's stop reaches a tool's children too, but one that ignores it ran on: only the tool was killed then.
    @Test func aToolOutOfTimeTakesWhatItStartedWithIt() throws {
        // The shell it starts writes its number once its trap stands. On a loaded Mac it had not begun when one second was over (red once on the laptop, 5f21dcdf): then longer.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-tree-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        var started: Int32?
        for limit: TimeInterval in [3, 20, 60] where started == nil {
            let r = Subprocess.run("/bin/sh", ["-c", "/bin/sh -c 'trap \"\" TERM; echo $$ > \"\(file.path)\"; while :; do /bin/sleep 0.2; done' & wait"], timeout: limit)
            #expect(r.outcome == .timedOut(seconds: Int(limit)))
            started = (try? String(contentsOf: file, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        let child = try #require(started, "set up")
        defer { kill(child, SIGKILL) }
        #expect(soon { kill(child, 0) != 0 }, "the shell it started ended too")
    }

    @Test func waitsUpToTheDeadlineAndSeesTheEnd() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["30"]
        try p.run()
        defer { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        let start = Date()
        #expect(Subprocess.waitForExit(p, seconds: 0.3) == false)
        #expect(Date().timeIntervalSince(start) >= 0.3)
        kill(p.processIdentifier, SIGKILL)
        #expect(Subprocess.waitForExit(p, seconds: 60))
        #expect(!p.isRunning)
    }

    /// Steinra quitting while `brew upgrade` ran cut its pipes, and its next line failed it half way (2026-12-20): here
    /// the starter is a process that ends while its tool still has to write.
    @Test func aToolThatOutlivesUsWritesToFilesAndIsReadWhenWeStay() {
        let r = Subprocess.run("/bin/sh", ["-c", "echo one; echo bad >&2; exit 3"], timeout: 60, outlivesUs: true)
        #expect(r.stdout == "one\n" && r.stderr == "bad\n" && r.outcome == .exited(3))
        let kinds = Subprocess.run("/bin/sh", ["-c", "for fd in 1 2; do [ -p /dev/fd/$fd ] && echo pipe || echo file; done"], timeout: 60, outlivesUs: true)
        #expect(kinds.stdout == "file\nfile\n")
        #expect(Subprocess.run("/bin/sh", ["-c", "[ -p /dev/fd/1 ] && echo pipe"], timeout: 60).stdout == "pipe\n", "the probe sees a pipe")
    }
}
