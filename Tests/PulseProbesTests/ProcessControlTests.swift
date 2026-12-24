import Darwin
import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// Real signals on a real child process: what My jobs' Pause, Resume and Stop do (owner, 2026-11-14).
@Suite(.serialized) struct ProcessControlTests {
    /// A `sleep` this test owns, reaped at the end so it never outlives the test.
    final class Child {
        let process = Process()
        /// - catchesTerm: a shell that ends with status 3 from its own SIGTERM handler, as Blender and Claude Code
        ///   handle a stop to close cleanly. Without a handler the kernel ends even a paused process on SIGTERM.
        init(catchesTerm: Bool = false) throws {
            if catchesTerm {
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", "trap 'exit 3' TERM; echo; while :; do sleep 0.1; done"]
            } else {
                process.executableURL = URL(fileURLWithPath: "/bin/sleep")
                process.arguments = ["30"]
            }
            let said = Pipe()
            if catchesTerm { process.standardOutput = said }
            try process.run()
            // It says so once its handler stands, however long the Mac takes to get to it.
            if catchesTerm { _ = said.fileHandleForReading.availableData }
        }
        var pid: Int32 { process.processIdentifier }
        var key: JobKey { JobKey(pid: pid, started: ProcessProbe.started(pid)) }
        var row: ProcessRow? { ProcessProbe().read()?.first { $0.pid == pid } }
        deinit { if process.isRunning { kill(pid, SIGKILL) }; Subprocess.waitForExit(process, seconds: 60) }
    }

    @Test func pauseThenResume() throws {
        let c = try Child()
        #expect(ProcessControl.send(.pause, to: [c.key]) == [c.key])
        #expect(try #require(c.row).isStopped)
        #expect(ProcessControl.send(.resume, to: [c.key]) == [c.key])
        #expect(try #require(c.row).isStopped == false)
    }

    /// A paused program's own SIGTERM handler cannot run until it is woken; Stop wakes it so it really ends.
    @Test func stopEndsEvenAPausedJob() async throws {
        let c = try Child(catchesTerm: true)
        let key = c.key  // read while it lives: after the stop its start time is gone
        ProcessControl.send(.pause, to: [key])
        #expect(ProcessControl.send(.stop, to: [key]) == [key])
        // Polled with a deadline, not waitUntilExit: a stop that never lands must fail the test, not hang it.
        for _ in 0..<600 where c.process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!c.process.isRunning, "a paused job ignored the stop")
        if !c.process.isRunning { #expect(c.process.terminationReason == .exit && c.process.terminationStatus == 3, "ended by its own handler") }
    }

    /// T148 O6: a Terminal tab's job paused and resumed stays the tab's foreground job, so Ctrl-C still reaches it. The tab
    /// is a real interactive shell in a pseudo-terminal (`script`).
    @Test func aPausedTabJobStaysInItsTabsForeground() async throws {
        let tab = Process(), keys = Pipe()
        tab.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        tab.arguments = ["-q", "/dev/null", "/bin/zsh", "-f", "-i"]
        tab.standardInput = keys
        tab.standardOutput = FileHandle.nullDevice
        tab.standardError = FileHandle.nullDevice
        try tab.run()
        func child(of pid: Int32) async throws -> Int32? {
            for _ in 0..<600 {
                if let c = ProcessProbe().read()?.first(where: { $0.ppid == pid }) { return c.pid }
                try await Task.sleep(for: .milliseconds(100))
            }
            return nil
        }
        let shell = try #require(try await child(of: tab.processIdentifier))
        defer { kill(shell, SIGKILL); tab.terminate() }
        keys.fileHandleForWriting.write(Data("/bin/sleep 300\n".utf8))
        let job = try #require(try await child(of: shell))
        defer { kill(job, SIGKILL) }
        let key = JobKey(pid: job, started: ProcessProbe.started(job))
        soon { !ProcessControl.tabShells(of: key).isEmpty }  // the shell gives it the terminal
        let found = ProcessControl.tabShells(of: key)
        #expect(found.map(\.pid) == [shell])
        ProcessControl.send(.pause, to: found); ProcessControl.send(.pause, to: [key])
        try await Task.sleep(for: .milliseconds(300))
        #expect(ProcessControl.tabShells(of: key).isEmpty, "a shell somebody else stopped is left alone")
        #expect(ProcessControl.tabShells(of: key, held: Set(found)) == found, "one held for another job of the tab is shared")
        ProcessControl.send(.resume, to: [key]); ProcessControl.send(.resume, to: found)
        try await Task.sleep(for: .milliseconds(300))
        #expect(ProcessControl.tabShells(of: key) == found, "still the tab's foreground job")
        // Without the shell stopped first, the tab takes the terminal back: the trap this closes.
        ProcessControl.send(.pause, to: [key])
        soon { ProcessControl.tabShells(of: key).isEmpty }
        ProcessControl.send(.resume, to: [key])
        #expect(ProcessControl.tabShells(of: key).isEmpty, "in the background now")
        #expect(ActiveWork.keepsJobs("/bin/zsh") && !ActiveWork.keepsJobs("/opt/homebrew/bin/tmux"), "every pane shares tmux's server")
        let c = try Child()
        #expect(ProcessControl.tabShells(of: c.key).isEmpty, "no tab, no shell")
    }

    /// The pid's start time is checked first: a pid a newer process took is never signalled.
    @Test func aKeyWithAnotherStartTimeIsNotSignalled() throws {
        let c = try Child()
        let stale = JobKey(pid: c.pid, started: Date(timeIntervalSince1970: 1_000))
        #expect(ProcessControl.send(.stop, to: [stale]).isEmpty)
        #expect(c.process.isRunning)
    }

    /// T123: the one "still there" check (gate, My jobs' Quit, MCP's cancel_job) — a living key, a pid another process
    /// took, and an ended process.
    @Test func aliveIsTheSameProcessStillRunning() async throws {
        let c = try Child()
        let key = c.key
        #expect(ProcessProbe.alive(key))
        #expect(!ProcessProbe.alive(JobKey(pid: c.pid, started: Date(timeIntervalSince1970: 1_000))))
        kill(c.pid, SIGKILL)
        Subprocess.waitForExit(c.process, seconds: 60)
        #expect(!ProcessProbe.alive(key))
    }

    /// Background items and Open at login keep their Quit card until the app has really ended (T14).
    @Test func waitUntilGoneSeesAnEndAndAProcessStillThere() async throws {
        let c = try Child()
        let key = c.key
        #expect(await ProcessControl.waitUntilGone([key], seconds: 0.5) == false)
        ProcessControl.send(.stop, to: [key])
        #expect(await ProcessControl.waitUntilGone([key], seconds: 60))
    }

    /// T58: what a Quit says once the wait ends, on real processes. `copies` stands in for NSWorkspace's list of the
    /// app's copies; a child the test starts after the first ends plays the helper that opens the app again.
    @MainActor @Test func settleTellsAnEndAComebackAndAProcessStillThere() async throws {
        let first = try Child()
        let firstKey = first.key
        var later: Child?
        let copies: @MainActor () -> [JobKey] = { [first.key, later?.key].compactMap { $0 }.filter { k in
            ProcessProbe.started(k.pid).map { JobKey(pid: k.pid, started: $0) == k } ?? false } }

        #expect(await ProcessControl.settle([firstKey], seconds: 0.3, grace: 0.3, copies: copies) == .stillOpen)

        ProcessControl.send(.stop, to: [firstKey])
        later = try Child()
        #expect(await ProcessControl.settle([firstKey], seconds: 60, grace: 2, copies: copies) == .cameBack)

        let laterKey = try #require(later?.key)
        ProcessControl.send(.stop, to: [laterKey])
        #expect(await ProcessControl.settle([laterKey], seconds: 60, grace: 0.3, copies: copies) == .gone)
    }

    @Test func pulseNeverSignalsItself() {
        let me = JobKey(pid: getpid(), started: ProcessProbe.started(getpid()))
        // SIGCONT, not SIGSTOP: if the guard ever broke, the test must fail, not freeze the runner.
        #expect(ProcessControl.send(.resume, to: [me]).isEmpty)
    }
}

/// Free up memory's Quit on a restart-by-itself service that My jobs has paused (change scan, 2026-11-14).
@Suite(.serialized) struct QuitPausedTests {
    @MainActor @Test func quittingAPausedServiceEndsIt() async throws {
        let c = try ProcessControlTests.Child(catchesTerm: true)
        let key = c.key
        // Quit checks the pid still runs the same program; /bin/sh hands over to another shell, so its real path is used.
        let path = try #require(c.row?.path)
        ProcessControl.send(.pause, to: [key])
        JobsProbe.quit(Candidate(name: "test", appPath: path, bundleID: "", bytes: 0, isFrontmost: false, servicePID: c.pid))
        for _ in 0..<600 where c.process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!c.process.isRunning, "the paused service ignored the quit")
    }
}

/// T282: a build tool's daemon has its Quit for being idle. A build that began while the question stood was cut with it.
@Suite struct WorkingHelperTests {
    @Test func aDaemonABuildUsesByNowIsTold() throws {
        func helper(_ pid: Int32?) -> Candidate { Candidate(name: "Gradle", appPath: "/jbr/java", bundleID: "", bytes: 0, isFrontmost: false, servicePID: pid) }
        func works(_ reads: [UInt64?]) -> Bool {
            var left = reads
            return JobsProbe.isWorking(helper(7), used: { #expect($0 == 7); return left.removeFirst() }, wait: { usleep(20_000) })
        }
        #expect(works([5_000_000_000, 5_010_000_000]) && !works([5_000_000_000, 5_000_000_000]), "10 ms of the 20")
        #expect(!works([nil]) && !works([5_000_000_000, nil]) && !works([5_000_000_000, 4_000_000_000]), "gone, or its number is another's by now")
        #expect(!JobsProbe.isWorking(helper(nil)))
        // The real clock of a real process: this one, which works meanwhile.
        #expect(JobsProbe.isWorking(helper(getpid()), wait: { let end = Date() + 0.1; while Date() < end {} }))
    }
}

/// Which running apps a Quit reaches (T39, 2026-11-18).
@Suite struct QuitMatchTests {
    static func app(_ id: String, _ path: String) -> Candidate {
        Candidate(name: "x", appPath: path, bundleID: id, bytes: 0, isFrontmost: false)
    }

    @Test func anAppIsFoundByItsBundleIDOrWithoutOneByItsPath() {
        let id = "com.tinyspeck.slackmacgap", slack = Self.app(id, "/Applications/Slack.app"), other: (String?, String?) = (nil, "/Applications/Other.app")
        #expect(JobsProbe.copies(of: slack, among: [other, (id, "/Applications/Slack.app")]) == [1])
        #expect(JobsProbe.copies(of: slack, among: [other, (id, "/Users/o/Slack.app")], onDisk: { _ in false }) == [1], "moved since the list was read")
        #expect(JobsProbe.copies(of: slack, among: [other]).isEmpty)
        // An app whose Info.plist names no bundle id: its Quit matched nothing.
        let tool = Self.app("", "/Applications/Tool.app")
        #expect(JobsProbe.copies(of: tool, among: [other, (nil, "/Applications/Tool.app")]) == [1])
        #expect(JobsProbe.copies(of: tool, among: [other]).isEmpty, "never every app without an id")
    }

    /// T206: every Unreal version has one bundle id. The list offered the idle 5.8 and left out the 5.9 a job ran in; Quit closed both.
    @Test func quitClosesTheCopyWhoseRowHePressed() {
        let id = "com.epicgames.UnrealEditor", old = Self.app(id, "/UE_5.8/UnrealEditor.app")
        let running: [(String?, String?)] = [(id, "/UE_5.9/UnrealEditor.app"), (id, "/UE_5.8/UnrealEditor.app")]
        #expect(JobsProbe.copies(of: old, among: running) == [1])
        // It ended while its row still stood, or while the question was open: its other version, with a job in it, was quit instead.
        #expect(JobsProbe.copies(of: old, among: [running[0]], onDisk: { $0 == "/UE_5.8/UnrealEditor.app" }).isEmpty)
    }

    /// While Steinra's own window is in front, the app he uses is the one before it.
    @Test func theAppInFrontIsNeverSteinraItself() {
        #expect(FrontApp.inFront("/A/Steinra.app", before: "/A/Chrome.app", own: "/A/Steinra.app") == "/A/Chrome.app")
        #expect(FrontApp.inFront("/A/Slack.app", before: "/A/Chrome.app", own: "/A/Steinra.app") == "/A/Slack.app")
        #expect(FrontApp.inFront("/A/Steinra.app", before: nil, own: "/A/Steinra.app") == nil)
    }

    /// T148: Quit woke an app first with kill(pid, SIGCONT); an app without a process has pid -1, which reaches every
    /// process of the owner.
    @Test func onlyOneRealOtherProcessIsWokenByPid() {
        #expect(!ProcessControl.mayWake(-1), "-1 is every process of the owner")
        #expect(!ProcessControl.mayWake(0), "0 is the caller's own group")
        #expect(!ProcessControl.mayWake(1), "launchd")
        #expect(!ProcessControl.mayWake(getpid()))
        #expect(ProcessControl.mayWake(getppid()))
    }

    /// The same through Quit's own order: the guard must sit where the signal is sent, not only in `mayWake`.
    @Test func quitSendsNoWakeToAnAppWithoutAProcess() {
        var sent: [pid_t] = []
        var quits = 0
        let record: (pid_t, Int32) -> Int32 = { pid, _ in sent.append(pid); return 0 }
        ProcessControl.wakeThenQuit(-1, signal: record) { quits += 1 }
        #expect(sent.isEmpty, "kill(-1, SIGCONT) wakes every paused job of the owner")
        ProcessControl.wakeThenQuit(getppid(), signal: record) { quits += 1 }
        #expect(sent == [getppid()])
        #expect(quits == 2, "the quit request goes out either way")
    }
}
