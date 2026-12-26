import Darwin
import Foundation
import Synchronization
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T149: a job left behind by its session and a login item both have launchd as parent.
@Suite(.serialized) struct LaunchdProbeTests {
    /// A quiet program whose shell ended, so launchd is its parent, as after `nohup x &` in a session that closed.
    /// - detached: in a login session of its own (perl's setsid), as `render-run.sh` starts its jobs.
    static func orphan(detached: Bool) throws -> Int32 {
        let shell = Process(), out = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        let job = detached ? "perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/wait4path /no-such-path" : "/bin/wait4path /no-such-path"
        shell.arguments = ["-c", "\(job) >/dev/null 2>&1 </dev/null & echo $!"]
        shell.standardOutput = out
        try shell.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        Subprocess.waitForExit(shell, seconds: 60)
        let pid = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        soon { ProcessProbe.parent(pid) == 1 && ProcessProbe.path(pid) == "/bin/wait4path" }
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
        #expect(job.isLeftBehind && job.name == "wait4path" && job.kind == .command)
    }

    /// T206: a daemon's state was guessed from the processes: "daemon" for most of them, and a bash launchd had started made another job
    /// run. launchd names the system's jobs to anybody.
    @Test func everyDaemonsStateIsLaunchdsOwn() throws {
        let system = try #require(LaunchdProbe.jobs(system: true)), mine = try #require(LaunchdProbe.jobs(system: false))
        let pid = try #require(system["com.apple.opendirectoryd"] ?? nil)
        #expect(ProcessProbe.path(pid) == "/usr/libexec/opendirectoryd" && mine["com.apple.opendirectoryd"] == nil)
        #expect(system.count > 100 && system.values.contains { $0 == nil } && mine["com.apple.cfprefsd.xpc.agent"] != nil)
        let entries = BackgroundProbe.read(), daemons = entries.filter { $0.item.domain.isDaemon }
        #expect(!daemons.isEmpty && !entries.contains { $0.state == .unknown })
        #expect(daemons.first { $0.item.label == "com.apple.opendirectoryd" }?.state.isRunning == true)
        let again = try #require(LaunchdProbe.jobs(system: true))
        for d in daemons where d.state.isRunning { #expect(system[d.item.label] ?? nil != nil || again[d.item.label] ?? nil != nil, "\(d.item.label)") }
    }

    /// The names nobody may stop are names of this Mac's jobs: Apple renames them, and a name that fits nothing protects nothing.
    @Test func theProtectedNamesAreJobsOfThisMac() {
        let here = Set(BackgroundProbe.items().map(\.label)), names = BackgroundPolicy.untouchable
        let gone = names.filter { name in !here.contains(name) && !["agent", "daemon", "system", "reloaded"].contains { here.contains(name + "." + $0) } }
        if #available(macOS 26, *) { #expect(gone == BackgroundPolicy.retired, "in this macOS under another name?") }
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

    /// T196: with the clock set back an hour after launchd's list was read, a job launchd started since read as left behind by
    /// a session, for good.
    @Test func aClockSetBackDoesNotKeepAnOldList() {
        let wall = Mutex(Date(timeIntervalSince1970: 1_800_000_000)), start = ContinuousClock.now, past = Mutex(0.0)
        let pids = Mutex<Set<Int32>>([501])
        let probe = LaunchdProbe(list: { pids.withLock { $0 } }, now: { wall.withLock { $0 } }, steady: { start + .seconds(past.withLock { $0 }) })
        #expect(probe.says(JobKey(pid: 501, started: wall.withLock { $0 }.addingTimeInterval(-60))) == .launchdJob)
        past.withLock { $0 = 120 }
        wall.withLock { $0 = $0.addingTimeInterval(120 - 3600) }
        pids.withLock { $0 = [501, 502] }
        #expect(probe.says(JobKey(pid: 502, started: wall.withLock { $0 }.addingTimeInterval(-10))) == .launchdJob)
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
