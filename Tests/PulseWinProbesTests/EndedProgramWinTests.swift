import Foundation
import PulseGateKit
import Testing
import WinSDK
@testable import PulseCore
@testable import PulseWinProbes

/// T341 on a real program: `PulseUpdateTrial hang` gives its exit code and stays, one thread left, as Gatherfall's Unreal did for four hours (ExitProcess ends every other thread first, then the last one
/// hung in a DLL's own exit; the two states read the same on 2026-12-27: exit code there, not signalled, one thread).
@Suite struct EndedProgramWinTests {
    static func hang(_ seconds: Int, code: Int = 3) throws -> Process { try BoundPauseTests.start(BoundPauseTests.trial, ["hang", "\(seconds)", "\(code)"]) }

    static func until(_ seconds: Double, _ holds: () -> Bool) -> Bool { GateCommandWinTests.until(seconds, holds) }

    @Test func aProgramThatHangsInItsOwnExitHasEndedAndIsStillHere() throws {
        let job = try Self.hang(60), pid = job.processIdentifier, key = WorkProbe.key(pid)
        defer { _ = WorkProbe.end(key) }
        func row() -> WinProcess? { WorkProbe.read()?.first { $0.pid == pid } }
        try #require(Self.until(20) { row()?.hasEnded == true }, "it gave its exit code and stays on the list")
        let hung = try #require(row())
        #expect(!WorkProbe.isRunning(hung) && !WorkProbe.alive(key) && WorkProbe.isHere(hung), "ended, and still here")
        // Another start time is another program: neither question is answered for it.
        var stranger = hung
        stranger.started = hung.started?.addingTimeInterval(-60)
        #expect(!WorkProbe.isHere(stranger))
        // This very program and every other of the session that runs has not ended.
        let me = Int32(bitPattern: GetCurrentProcessId())
        #expect(WorkProbe.read()?.first { $0.pid == me }?.hasEnded == false)
        #expect(WorkProbe.isHere(try #require(WorkProbe.read()?.first { $0.pid == me })))
        // My jobs' Stop ends it (TerminateProcess): taskkill and Stop-Process leave such a one.
        #expect(WorkProbe.end([hung]) == 1 && Self.until(10) { !WorkProbe.isHere(hung) })
        #expect(row() == nil)
    }

    /// `steinra run` waited beside it for as long as it hung, its place at the gate kept. Now it comes back with the job's own exit code after half a minute, says what is left, and leaves it alone.
    @Test func steinraRunComesBackFromAJobThatHangsInItsExit() throws {
        let gate = GateCommandWinTests()
        defer { gate.cleanUp() }
        let steinra = GateCommandWinTests.StandIn(files: gate.files, reading: GateCommandWinTests.room)
        steinra.start()
        defer { steinra.stop() }
        try FileManager.default.createDirectory(at: gate.home, withIntermediateDirectories: true)
        let run = try gate.start(["run", "--name", "hangs", "--ram", "0.3", "--", BoundPauseTests.trial.path, "hang", "150", "7"])
        try #require(Self.until(GateCommandWinTests.started) { gate.files.requests().first?.child != nil }, "it runs")
        let asked = try #require(gate.files.requests().first), child = try #require(asked.child)
        defer { _ = WorkProbe.end(child) }
        // The client itself is watched: Foundation's Process runs on until everything it had started is gone, the program that hangs too.
        let client = try #require(WorkProbe.openSame(WorkProbe.process(asked.client), access: DWORD(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE)))
        defer { CloseHandle(client) }
        var code: DWORD = 0
        try #require(WaitForSingleObject(client, 90_000) == WAIT_OBJECT_0, "it waits for a program that will not go")
        let told = GetExitCodeProcess(client, &code)
        #expect(told && code == 7, "the job's own exit code: \(code)")
        // What is there now: the program holds the other end of the pipe.
        let said = run.stderr, done = gate.files.done(asked.id)
        #expect(said.contains("steinra: the job has ended (exit 7), but its program hangs in its own exit") && said.contains("(Get-Process -Id \(child.pid)).Kill()"), "\(said)")
        #expect(done?.exitCode == 7 && done?.stopped == nil && gate.files.requests().isEmpty, "\(String(describing: done))")
        // Nothing is ended by itself (hard rule).
        #expect(WorkProbe.isHere(WorkProbe.process(child)))
    }

    /// T343: `FitCheck` draws the card with a name of 32 letters in every language; a screen reader and the question hear it whole.
    @Test func aLongNameIsCutOnTheCardAlone() throws {
        let page = try MeasuringCopyTests.source("OverviewPage.swift")
        #expect(page.contains("shown.name = shortened(s.name) { p.width($0, 13, FW_NORMAL) <= inner * 0.2 }") && page.contains("spoken = SlowAction.quitStuck(s).title"))
        #expect(page.contains("target: .whySlowAction) { spoken })"))
        #expect(try MeasuringCopyTests.source("FitCheck.swift").contains(#"name: "UnrealEditor-Win64-DebugGame-Cmd","#))
        #expect(try ProcessEndsTests.body("StuckReporters.swift", "func quitStuck(").contains(#"title: tf(.jobsQuitTitle, ["app": s.name])"#))
    }

    /// The app target has no tests of its own: the bell and the Stop ask the right question.
    @Test func theBellAndTheStopKnowOneThatHangs() throws {
        #expect(try ProcessEndsTests.body("JobBell.swift", "func hearJobs(").contains("gone: jobBell.gone.union(jobControl.over)"))
        #expect(try ProcessEndsTests.body("JobsControl.swift", "func endJob(").contains("let live = tree.filter(WorkProbe.isHere)"))
    }
}
