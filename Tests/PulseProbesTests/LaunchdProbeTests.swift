import Darwin
import Foundation
import Synchronization
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T149: a job left behind by its session and a login item both have launchd as parent.
@Suite(.serialized) struct LaunchdProbeTests {
    /// A `tail` whose shell ended, so launchd is its parent, as after `nohup x &` in a session that closed.
    /// - detached: in a login session of its own (perl's setsid), as `render-run.sh` starts its jobs.
    static func orphan(detached: Bool) throws -> Int32 {
        let shell = Process(), out = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        let job = detached ? "perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /usr/bin/tail -f /dev/null" : "/usr/bin/tail -f /dev/null"
        shell.arguments = ["-c", "\(job) >/dev/null 2>&1 </dev/null & echo $!"]
        shell.standardOutput = out
        try shell.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        Subprocess.waitForExit(shell, seconds: 5)
        let pid = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        for _ in 0..<100 where ProcessProbe.parent(pid) != 1 || ProcessProbe.path(pid) != "/usr/bin/tail" { usleep(20_000) }
        return pid
    }

    @Test func aJobWhoseShellEndedIsLeftBehindAndLaunchdsOwnAreNot() throws {
        for detached in [false, true] {
            let pid = try Self.orphan(detached: detached)
            defer { kill(pid, SIGKILL) }
            #expect(ProcessProbe.parent(pid) == 1, "set up")
            #expect(LaunchdProbe().says(JobKey(pid: pid, started: ProcessProbe.started(pid))) == (detached ? .detached : .leftBehind))
        }
        let rows = try #require(ProcessProbe().read())
        let agent = try #require(rows.first { $0.path == "/usr/sbin/cfprefsd" && $0.ppid == 1 })
        #expect(LaunchdProbe().says(JobKey(agent)) == .launchdJob)
    }

    /// From the real process list to the row on the page.
    @Test func aJobLeftBehindIsListed() throws {
        let pid = try Self.orphan(detached: false)
        defer { kill(pid, SIGKILL) }
        let rows = try #require(ProcessProbe().read(includeUnreadable: true))
        let work = ActiveWork.find(rows, previous: [:], interval: 0, myUID: getuid(), now: Date().addingTimeInterval(60),
                                   underLaunchd: LaunchdProbe.shared.says, cwd: { _ in nil }, arguments: ProcessProbe.arguments)
        let job = try #require(work.first { $0.pid == pid })
        #expect(job.isLeftBehind && job.name == "tail" && job.kind == .command)
    }

    @Test func launchdIsReadOnceForWhatItAlreadyCoversAndAgainForANewerProcess() {
        let reads = Mutex(0)
        let probe = LaunchdProbe { reads.withLock { $0 += 1 }; return [501, 502] }
        let before = Date().addingTimeInterval(-60), later = Date().addingTimeInterval(60)
        #expect(probe.says(JobKey(pid: 501, started: before)) == .launchdJob)
        #expect(probe.says(JobKey(pid: 502, started: before)) == .launchdJob)
        #expect(reads.withLock { $0 } == 1)
        #expect(probe.says(JobKey(pid: 501, started: later)) == .launchdJob, "another process with the pid")
        #expect(reads.withLock { $0 } == 2)
        _ = probe.says(JobKey(pid: 501, started: later))
        #expect(reads.withLock { $0 } == 2, "known")
    }

    @Test func noListIsUnknownAndAskedAgain() {
        let answer = Mutex<Set<Int32>?>(nil)
        let probe = LaunchdProbe { answer.withLock { $0 } }
        let key = JobKey(pid: getpid(), started: Date().addingTimeInterval(-60))
        #expect(probe.says(key) == nil)
        answer.withLock { $0 = [getpid()] }
        #expect(probe.says(key) == .launchdJob)
    }
}
