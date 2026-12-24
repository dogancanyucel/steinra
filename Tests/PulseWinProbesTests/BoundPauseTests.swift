import Foundation
import Testing
import WinSDK
@testable import PulseCore
@testable import PulseWinProbes

/// T278 (the Mac's T275): what Steinra has paused runs again the moment Steinra is gone. After Task Manager's End task a paused job stood still until Steinra was opened again. Real programs, each a `ping` of the
/// test's own; the call is Windows 11's (`WorkProbe.bind`).
@Suite(.serialized) struct BoundPauseTests {
    static let trial = GateCommandWinTests.binary.deletingLastPathComponent().appendingPathComponent("PulseUpdateTrial.exe")

    static func start(_ program: URL, _ arguments: [String]) throws -> Process {
        let p = Process()
        p.executableURL = program
        p.arguments = arguments
        (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try p.run()
        return p
    }
    static func ping() throws -> (job: Process, key: JobKey) {
        let job = try start(URL(fileURLWithPath: "C:\\Windows\\System32\\PING.EXE"), ["-n", "60", "127.0.0.1"])
        return (job, WorkProbe.key(job.processIdentifier))
    }
    /// Whether the job stands as `expected`, within some seconds: a loaded laptop takes its time.
    static func stands(_ key: JobKey, _ expected: Bool, within seconds: Double = 10) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if WorkProbe.read()?.first(where: { $0.pid == key.pid })?.isHeld == expected { return true }
            Sleep(20)
        }
        return false
    }

    @Test func aPauseEndsWithTheProgramThatMadeIt() throws {
        let (job, key) = try Self.ping()
        defer { job.terminate() }
        let steinra = try Self.start(Self.trial, ["pause", "\(key.pid)"])
        defer { steinra.terminate() }
        try #require(Self.stands(key, true), "set up: it is paused")
        steinra.terminate()  // TerminateProcess, as End task: nothing of its own runs any more
        #expect(Self.stands(key, false), "the job stood still for good")
    }

    @Test func oneResumeEndsItHoweverOftenItWasAsked() throws {
        let (job, key) = try Self.ping()
        defer { job.terminate() }
        #expect(WorkProbe.pause([key]) == [key] && WorkProbe.pause([key]) == [key] && WorkProbe.holds([key]) == [key])
        #expect(Self.stands(key, true) && WorkProbe.standing([key]) == [key])
        // Another program's wake does not reach it: `steinra run` asks Steinra.
        #expect(WorkProbe.wake(job: nil, pid: key.pid) == 1 && Self.stands(key, true, within: 1))
        WorkProbe.resume([key])
        #expect(Self.stands(key, false) && WorkProbe.holds([key]).isEmpty && WorkProbe.standing([key]).isEmpty)
        #expect(WorkProbe.pause([JobKey(pid: key.pid, started: Date(timeIntervalSince1970: 1))]).isEmpty, "another program of that number")
    }

    /// T174: a script's close keeps his pauses for the Steinra that comes back, whose they are then.
    @Test func whatIsLeftForTheNextSteinraStandsUntilItsWake() throws {
        let (job, key) = try Self.ping()
        defer { job.terminate() }
        try #require(WorkProbe.pause([key]) == [key])
        WorkProbe.leavePaused([key])
        #expect(WorkProbe.holds([key]).isEmpty && Self.stands(key, true), "nobody holds it, and it stands")
        WorkProbe.takeOver([key])
        #expect(WorkProbe.holds([key]) == [key] && Self.stands(key, true))
        WorkProbe.resume([key])
        #expect(Self.stands(key, false), "one wake, the old count is gone")
        WorkProbe.takeOver([key])
        #expect(WorkProbe.holds([key]).isEmpty && Self.stands(key, false), "one that runs again is not stopped anew")
        // A dead Steinra's list, of before Windows 11 or a kept one: woken by the count.
        #expect(WorkProbe.setPaused(true, [WorkProbe.process(key)]) == 1 && Self.stands(key, true))
        WorkProbe.wakeLeft([key])
        #expect(Self.stands(key, false))
    }

    @Test func aStoppedRunAsksTheRunningSteinraByItsStrip() throws {
        let name = "SteinraTestStrip-\(GetCurrentProcessId())"
        #expect(!OneSteinra.askToWake(7, stripClass: name), "no Steinra runs")
        let window = try #require(withWide(name) { name -> HWND? in
            var kind = WNDCLASSW()
            kind.lpfnWndProc = { DefWindowProcW($0, $1, $2, $3) }
            kind.lpszClassName = name
            guard RegisterClassW(&kind) != 0 else { return nil }
            return CreateWindowExW(0, name, nil, 0, 0, 0, 0, 0, nil, nil, nil, nil)
        })
        defer { DestroyWindow(window) }
        #expect(OneSteinra.askToWake(4321, stripClass: name))
        var message = MSG()
        let asked = withWide(OneSteinra.wakeMessage) { RegisterWindowMessageW($0) }
        #expect(PeekMessageW(&message, window, asked, asked, UINT(PM_REMOVE)) && message.wParam == 4321)
    }

    /// Where the app and the command use it.
    @Test func steinraHoldsItsPausesSo() throws {
        let app = GamerFramePressTests.sources, strip = try String(contentsOf: app.appendingPathComponent("Strip.swift"), encoding: .utf8)
        #expect(strip.contains("case wakeJobMessage:\n        wakeForItsStop(Int32(truncatingIfNeeded: wParam))\n"))
        let left = try #require(strip.range(of: "WorkProbe.leavePaused(kept.flatMap(\\.processes))")), saved = try #require(strip.range(of: "JobsFile.kept.save(kept)"))
        #expect(left.lowerBound < saved.lowerBound)
        #expect(try String(contentsOf: app.appendingPathComponent("main.swift"), encoding: .utf8).contains("ChangeWindowMessageFilterEx(stripWindow, wakeJobMessage, DWORD(MSGFLT_ALLOW), nil)"), "a Steinra run as administrator hears it")
        let start = try GamerFramePressTests.body("JobsControl.swift", of: "recoverJobs")
        #expect(start.contains("WorkProbe.wakeLeft(recovery.wake)") && start.contains("WorkProbe.takeOver(recovery.adopt.flatMap(\\.processes))") && !start.contains("WorkProbe.resume"))
        #expect(try GamerFramePressTests.body("JobsControl.swift", of: "wakeForItsStop").contains("$0.value.contains { $0.pid == pid }"))
        let command = try String(contentsOf: app.deletingLastPathComponent().appendingPathComponent("PulseGateWin/GateWin.swift"), encoding: .utf8)
        #expect(command.contains("WorkProbe.wake(job: child.job, pid: child.pid)\n                OneSteinra.askToWake(child.pid)\n"))
    }
}
