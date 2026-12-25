import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T300: Windows says of a process Steinra holds open that it has ended; nothing is read for it.
@Suite struct ProcessEndsTests {
    /// A real program that runs until its input closes.
    static func start() throws -> (process: Process, input: Pipe, key: JobKey) {
        let p = Process(), input = Pipe()
        p.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\findstr.exe")
        p.arguments = ["x"]
        (p.standardInput, p.standardOutput) = (input, FileHandle.nullDevice)
        try p.run()
        return (p, input, WorkProbe.key(Int32(p.processIdentifier)))
    }

    @Test func aProcessIsToldAsEndedOnceItHas() throws {
        let one = try Self.start(), other = try Self.start(), ends = ProcessEnds()
        defer { for x in [one, other] where x.process.isRunning { x.process.terminate() } }
        ends.watch([one.key, other.key])
        #expect(ends.watched == [one.key, other.key] && ends.ended.isEmpty)
        try one.input.fileHandleForWriting.close()
        one.process.waitUntilExit()
        #expect(ends.ended == [one.key] && ends.ended == [one.key], "until it is no longer asked about")
        ends.watch([other.key])
        #expect(ends.watched == [other.key] && ends.ended.isEmpty)
        ends.watch([])
        #expect(ends.watched.isEmpty)
    }

    /// The number alone is another program's by tomorrow; and one that Windows does not let be opened is no end.
    @Test func onlyTheVeryProcessIsWatched() throws {
        let one = try Self.start(), ends = ProcessEnds()
        defer { one.process.terminate() }
        let stranger = JobKey(pid: one.key.pid, started: Date(timeIntervalSince1970: one.key.started - 60)), unread = JobKey(pid: one.key.pid, started: nil)
        ends.watch([stranger, unread, JobKey(pid: 4, started: Date()), JobKey(pid: -8, started: Date())])
        #expect(ends.watched.isEmpty && ends.ended.isEmpty)
    }

    /// Each handle is given back: held for good, every job of the day would leave its process standing in Windows' tables.
    @Test func whatIsNoLongerWatchedIsLetGo() throws {
        let one = try Self.start()
        defer { one.process.terminate() }
        func handles() -> DWORD { var n: DWORD = 0; GetProcessHandleCount(GetCurrentProcess(), &n); return n }
        let before = handles()
        for _ in 0..<200 {
            let ends = ProcessEnds()
            ends.watch([one.key])
            ends.watch([])
            ends.watch([one.key])
        }
        #expect(handles() < before + 100, "400 were opened: the other suites open some of their own meanwhile")
    }

    // MARK: the app's half, read from its sources (it has no test module)

    static func body(_ file: String, _ head: String) throws -> Substring { try MeasuringCopyTests.window(try MeasuringCopyTests.source(file), from: head, to: "\n}\n") }

    @Test func theListIsReadAtAnEndAndForNewJobsWithTheWindowClosed() throws {
        let tick = try Self.body("JobsControl.swift", "func tickJobs() {"), wants = try Self.body("JobBell.swift", "func bellWantsList(")
        #expect(tick.contains("bell = bellWantsList(now: Date())") && tick.contains("|| pressing || bell\n"))
        #expect(wants.contains("guard !measuringCopy, let pace = jobSound.pace else { return false }") && wants.contains("jobBell.gone.formUnion(ended)"))
        #expect(wants.contains("return !ended.isEmpty || jobBell.owedSince != nil || !(jobReadAt?.isWithin(pace, of: now) ?? false)"))
        // Judged before what he asked to stop is forgotten, on the list just read.
        let read = try Self.body("JobsControl.swift", "func readJobs() {")
        #expect(MeasuringCopyTests.before("jobControl.observe(processes: processes,", "hearJobs(now: now)", in: read) && MeasuringCopyTests.before("hearJobs(now: now)", "jobsAsked = jobsAsked.filter", in: read))
    }

    @Test func whatHeOrItsAgentStoppedIsNotHeard() throws {
        let hear = try Self.body("JobBell.swift", "func hearJobs(")
        #expect(hear.contains("$0.kind.joinsOrder && !$0.isOwnersEditor && !$0.isOpenEditor && !$0.isTalk"))
        #expect(hear.contains("isStopped: { key in jobsAsked[key] != nil || record(key).map { $0.stopped == true || $0.byOwner == true || $0.waitEnd != nil } ?? false })"))
        #expect(hear.contains("guard !measuringCopy, let shortest = jobSound.shortest else {"), "his Steinra rings, not a copy beside it")
        // A job without a window is ended at once: its Stop hushes the bell where every Stop of his passes.
        #expect(try Self.body("GateKeeper.swift", "func tellGateHeStops(_ processes: [JobKey]").contains("if !takeBack { jobBell.ends.hush(at: Date()) }"))
    }

    @Test func theSoundIsWindowsOwnAndHisChoiceIsKept() throws {
        let ring = try Self.body("JobBell.swift", "func ringJobBell() {"), pick = try Self.body("JobBell.swift", "func pickJobSound(")
        #expect(ring.contains("SND_ASYNC") && ring.contains("SND_SYSTEM"), "the window never waits for it")
        #expect(ring.contains("chimes.wav") && FileManager.default.fileExists(atPath: "C:\\Windows\\Media\\chimes.wav"))
        #expect(pick.contains("Settings.write(JobSound.key, choices[index].rawValue)") && pick.contains("if choices[index] != .off { ringJobBell() }"))
        #expect(try Self.body("SettingsPage.swift", "func drawSettings(").contains("drawJobSoundCard(p, x: pad, y: y, w: w, parts: &parts)"))
    }
}
