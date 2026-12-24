import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T205: what My jobs asks the kernel about processes that are there, tried on processes of the test's own.
@Suite struct LiveProcessTests {
    let folder = TestFolder("live-process")
    init() throws { try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true) }

    func start(_ program: URL) throws -> Process {
        let process = Process()
        (process.executableURL, process.arguments) = (program, ["30"])
        try process.run()
        return process
    }

    /// `steinra status` said PAUSED of a job that ran, by a list hours old.
    @Test func whetherAProcessStandsStillIsAskedOfTheKernel() throws {
        let sleep = try start(URL(fileURLWithPath: "/bin/sleep")), pid = sleep.processIdentifier
        defer { kill(pid, SIGKILL) }
        func becomes(_ stopped: Bool) -> Bool { soon { ProcessProbe.isStopped(pid) == stopped } }
        #expect(!ProcessProbe.isStopped(pid))
        kill(pid, SIGSTOP)
        #expect(becomes(true))
        kill(pid, SIGCONT)
        #expect(becomes(false) && !ProcessProbe.isStopped(999_999))
    }

    /// After an update the file of a `steinra run` from before is gone: a Steinra that started since knew it as "pid 4711", a job.
    @Test func aGateClientWhoseFileIsGoneIsStillTheGatesClient() throws {
        let copy = folder.url.appendingPathComponent("steinra")
        // macOS looks a new program over in its first 0.1 to 0.3 s and ends it when its file goes meanwhile (26 of 30, measured
        // 2026-12-22); one that ran longer lives on. A loaded Mac takes longer, so a program that was ended is started again.
        var client: Process?
        for wait: UInt32 in [400_000, 1_000_000, 3_000_000, 15_000_000] {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: copy)
            try #require(Subprocess.run("/usr/bin/codesign", ["--force", "--sign", "-", copy.path], timeout: 60).succeeded)
            let started = try start(copy)
            usleep(wait)
            try FileManager.default.removeItem(at: copy)
            usleep(100_000)
            if ProcessProbe.bsd(started.processIdentifier) != nil { client = started; break }
        }
        let pid = try #require(client, "macOS ended the program each time").processIdentifier
        defer { kill(pid, SIGKILL) }
        let row = try #require(ProcessProbe().read(includeUnreadable: true)?.first { $0.pid == pid })
        #expect(row.path == "steinra" && ActiveWork.isRelay(row.path), "\(row.path)")
    }

    /// The session waits while its subagents write: it is at work.
    @Test func aSessionIsAtWorkWhileItsSubagentsWrite() throws {
        let transcript = folder.url.appendingPathComponent("abc.jsonl"), agents = folder.url.appendingPathComponent("abc/subagents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: transcript)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -600)], ofItemAtPath: transcript.path)
        #expect(try #require(TranscriptWatch.written(transcript)).timeIntervalSinceNow < -500, "nobody writes")
        try Data("{}".utf8).write(to: agents.appendingPathComponent("a.jsonl"))
        #expect(try #require(TranscriptWatch.written(transcript)).timeIntervalSinceNow > -60)
        // A workflow's agents write one folder deeper (T206).
        let other = folder.url.appendingPathComponent("flow.jsonl"), flow = folder.url.appendingPathComponent("flow/subagents/workflows/wf_1")
        try FileManager.default.createDirectory(at: flow, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: other)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -600)], ofItemAtPath: other.path)
        #expect(try #require(TranscriptWatch.written(other)).timeIntervalSinceNow < -500)
        try Data("{}".utf8).write(to: flow.appendingPathComponent("a.jsonl"))
        #expect(try #require(TranscriptWatch.written(other)).timeIntervalSinceNow > -60)
    }

    @Test func heavyRunIsKnownByItsArguments() {
        #expect(JobsProbe.isHeavyRun(["Python", "-I", "/Users/o/.claude/hooks/heavy_run.py", "run"]))
        #expect(!JobsProbe.isHeavyRun(["python3", "train.py"]) && !JobsProbe.isHeavyRun(nil))
    }

    /// T281: what a shell has waited for stands on its own row, as macOS counts it.
    @Test func whatAShellHasWaitedForIsRead() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "i=0; while [ $i -lt 300000 ]; do i=$((i+1)); done & wait; sleep 40"]
        try p.run()
        defer { kill(p.processIdentifier, SIGKILL) }
        var row: ProcessRow?
        soon {
            row = ProcessProbe.shared.read()?.first { $0.pid == p.processIdentifier }
            return row?.reapedNanos ?? 0 > 0
        }
        let read = try #require(row)
        #expect(read.reapedNanos > 50_000_000 && read.reapedNanos > read.cpuNanos, "the loop's time, not the shell's own")
    }
}
