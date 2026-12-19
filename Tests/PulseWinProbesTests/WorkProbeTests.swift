import Foundation
@testable import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// My jobs' readings on this machine (T51): the raw process walk against Windows' own Toolhelp list, and Pause, Resume,
/// folder and arguments on a throwaway busy PowerShell.
@Suite(.serialized) struct WorkProbeTests {
    /// The offsets read from SYSTEM_PROCESS_INFORMATION give this process its own pid, its Toolhelp parent, its path, a
    /// start time in the past and CPU time used: a wrong offset breaks one of them.
    @Test func processesMatchWindowsOwnList() throws {
        let me = Int32(GetCurrentProcessId())
        let row = try #require(WorkProbe.read()?.first { $0.pid == me })
        let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0)
        defer { CloseHandle(snapshot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        var parent: Int32?
        var more = Process32FirstW(snapshot, &entry)
        while more {
            if Int32(entry.th32ProcessID) == me { parent = Int32(entry.th32ParentProcessID) }
            more = Process32NextW(snapshot, &entry)
        }
        #expect(row.ppid == parent)
        #expect(row.path.lowercased().hasSuffix(".exe"))
        #expect(row.started.map { $0 < Date() && $0 > Date().addingTimeInterval(-3600) } == true)
        #expect(row.cpuNanos > 0)
        #expect(row.bytes > 1 << 20)
        #expect(!row.isSuspended)
    }

    /// T184: a read keeps each settled process's path (`PathMemo`), and the path a later read gives from it is the one
    /// Windows gives when asked again.
    @Test func aReadRemembersPathsWindowsStillGives() throws {
        _ = try #require(WorkProbe.read())
        let rows = try #require(WorkProbe.read())
        let settled = rows.filter { ($0.started.map { Date().timeIntervalSince($0) } ?? 0) >= PathMemo.settles + 1 }
        #expect(settled.count > 20)
        #expect(WorkProbe.rememberedPaths >= settled.count)
        let asked = settled.filter { !WorkProbe.imagePath($0.pid).isEmpty }
        #expect(asked.count > 20)
        #expect(asked.allSatisfy { WorkProbe.imagePath($0.pid) == $0.path })
    }

    /// T117: the path-free list gives this process the same parent and start time as the full read, with no path.
    @Test func linksGiveTheParentAndStartOfTheFullRead() throws {
        let me = Int32(GetCurrentProcessId())
        let full = try #require(WorkProbe.read()?.first { $0.pid == me })
        let link = try #require(WorkProbe.links()?.first { $0.pid == me })
        #expect(link.ppid == full.ppid && link.ppid > 0)
        #expect(link.started == full.started && link.started != nil)
        #expect(link.path.isEmpty)
    }

    @Test func pauseResumeFolderAndArgumentsOnABusyChild() throws {
        let folder = FileManager.default.temporaryDirectory
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        child.arguments = ["-NoProfile", "-Command", "while($true){$x++}"]
        child.currentDirectoryURL = folder
        try child.run()
        defer { child.terminate() }
        let pid = child.processIdentifier
        Sleep(1500)
        func row() -> WinProcess? { WorkProbe.read()?.first { $0.pid == pid } }
        let read0 = try #require(row())
        #expect(!read0.isSuspended)
        // Another start time is another process that got the pid: nothing reaches it.
        var stranger = read0
        stranger.started = read0.started?.addingTimeInterval(-60)
        #expect(WorkProbe.setPaused(true, [stranger]) == 0)
        #expect(WorkProbe.end([stranger]) == 0)
        #expect(WorkProbe.setPaused(true, [read0]) == 1)
        #expect(row()?.isSuspended == true)
        let cpu = row()?.cpuNanos ?? 0
        Sleep(500)
        #expect(row()?.cpuNanos == cpu)  // paused: no CPU time at all
        #expect(WorkProbe.setPaused(false, [read0]) == 1)
        #expect(row()?.isSuspended == false)
        #expect(WorkProbe.isRunning(read0))
        let read = try #require(WorkProbe.folder(pid))
        let native = folder.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? ""
        #expect(WinWork.normalisedFolder(read) == WinWork.normalisedFolder(native))
        #expect(WorkProbe.arguments(pid)?.dropFirst().map { $0 } == ["-NoProfile", "-Command", "while($true){$x++}"])
        // The conductor's slowing: efficiency mode on another process of this user, without admin, and given back.
        let key = JobKey(pid: read0.pid, started: read0.started)
        let before = try #require(WorkProbe.slowState(key))
        let strangerKey = JobKey(pid: pid, started: stranger.started)
        #expect(WorkProbe.slow([strangerKey]).isEmpty)
        let slowed = WorkProbe.slow([key])
        #expect(slowed == [SlowedProcess(key: key, priority: before.priority)])
        #expect(WorkProbe.slowState(key)?.priority == UInt32(IDLE_PRIORITY_CLASS))
        #expect(WorkProbe.slowState(key)?.eco == true)
        WorkProbe.unslow(slowed)
        #expect(WorkProbe.slowState(key)?.priority == before.priority)
        #expect(WorkProbe.slowState(key)?.eco == false)
        #expect(WorkProbe.pause([key]) == [key])
        #expect(row()?.isSuspended == true)
        WorkProbe.resume([key])
        #expect(row()?.isSuspended == false)
        // Ends a paused process too.
        WorkProbe.setPaused(true, [read0])
        #expect(WorkProbe.end([read0]) == 1)
        Sleep(300)
        #expect(!WorkProbe.isRunning(read0))
    }

    /// T173: a pause runs on the UI thread, so Git Bash processes - whose waiting threads never all read suspended -
    /// cost one bounded wait together, not 50 looks each (three took ~2.4 s before), and each is held when it returns.
    @Test func pausingGitBashJobsWaitsOnceAndHoldsThem() throws {
        let bash = "C:\\Program Files\\Git\\usr\\bin\\bash.exe"
        try #require(FileManager.default.fileExists(atPath: bash), "Git for Windows is on this machine")
        let job = try #require(CreateJobObjectW(nil, nil))
        var limit = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
        limit.BasicLimitInformation.LimitFlags = DWORD(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
        try #require(SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limit,
                                             DWORD(MemoryLayout<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>.size)))
        defer { CloseHandle(job) }  // ends the sleepers too: they are forked after joining
        let shells = try (0..<3).map { _ -> Process in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bash)
            p.arguments = ["-c", "/usr/bin/sleep 1; /usr/bin/sleep 30; echo done"]
            // An inherited output pipe kept the test runner waiting for the sleeper (measured: 10 min).
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            let h = try #require(OpenProcess(DWORD(PROCESS_SET_QUOTA | PROCESS_TERMINATE), false, DWORD(p.processIdentifier)))
            defer { CloseHandle(h) }
            try #require(AssignProcessToJobObject(job, h))
            return p
        }
        Sleep(2500)
        let rows = try #require(WorkProbe.read())
        let keys = shells.map { p in JobKey(pid: p.processIdentifier, started: rows.first { $0.pid == p.processIdentifier }?.started) }
        try #require(keys.allSatisfy { $0.started > 0 }, "each shell is still waiting on its sleeper")
        let start = Date()
        #expect(WorkProbe.pause(keys) == keys)
        let took = Date().timeIntervalSince(start)
        #expect(took < 0.5, "one bounded wait, took \(took) s")
        let after = try #require(WorkProbe.read())
        #expect(keys.map { k in after.first { $0.pid == k.pid }?.isHeld } == [true, true, true])
        WorkProbe.resume(keys)
    }

    /// T183: a filter in a Git Bash pipeline and one in a cmd pipeline read a pipe; the commands writing to them and the
    /// shells, whose input is NUL, do not. Each answer is a handle copy and one file-type query, never a wait on the
    /// reader (a pipe's server-process query hung on a reading `findstr`, 2026-12-19).
    @Test func aPipelinesReaderReadsAPipeAndItsWriterDoesNot() throws {
        let bash = "C:\\Program Files\\Git\\usr\\bin\\bash.exe"
        try #require(FileManager.default.fileExists(atPath: bash), "Git for Windows is on this machine")
        let job = try #require(CreateJobObjectW(nil, nil))
        var limit = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
        limit.BasicLimitInformation.LimitFlags = DWORD(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
        try #require(SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limit,
                                             DWORD(MemoryLayout<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>.size)))
        defer { CloseHandle(job) }  // ends the pipelines too: they start after joining
        // cmd started on its own: from this bash its `//c` reached cmd unconverted and cmd ended at once.
        let shells = [(bash, ["-c", "/usr/bin/sleep 1; /usr/bin/sleep 30 | /usr/bin/tail -1"]),
                      ("C:\\Windows\\System32\\cmd.exe", ["/c", "ping -n 2 127.0.0.1 >nul & ping -n 30 127.0.0.1 | findstr zz"])]
        let started = try shells.map { path, arguments -> Process in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = arguments
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            let h = try #require(OpenProcess(DWORD(PROCESS_SET_QUOTA | PROCESS_TERMINATE), false, DWORD(p.processIdentifier)))
            defer { CloseHandle(h) }
            try #require(AssignProcessToJobObject(job, h))
            return p
        }
        // By the job, not the parent chain: a Git Bash program a pipeline forks has a parent that already exited. Looked
        // for until all four run (Git Bash's forks took over 3 s while the rest of the suite ran beside them).
        let names = ["tail.exe", "findstr.exe", "sleep.exe", "ping.exe"]
        var found: [String: Int32] = [:]
        let deadline = Date().addingTimeInterval(15)
        while found.count < names.count, Date() < deadline {
            Sleep(250)
            let members = Set(WorkProbe.jobMembers(job) ?? [])
            for row in WorkProbe.read() ?? [] where members.contains(row.pid) && names.contains(WinWork.exe(row.path)) {
                found[WinWork.exe(row.path)] = row.pid
            }
        }
        let seen = (WorkProbe.read() ?? []).filter { Set(WorkProbe.jobMembers(job) ?? []).contains($0.pid) }.map { WinWork.exe($0.path) }
        func pid(_ name: String) throws -> Int32 { try #require(found[name], "\(name) runs; the job holds \(seen)") }
        let (tail, findstr, sleep, ping) = (try pid("tail.exe"), try pid("findstr.exe"), try pid("sleep.exe"), try pid("ping.exe"))
        let start = Date()
        #expect(WorkProbe.readsPipe(tail) && WorkProbe.readsPipe(findstr))
        #expect(!WorkProbe.readsPipe(sleep) && !WorkProbe.readsPipe(ping) && !started.contains { WorkProbe.readsPipe($0.processIdentifier) })
        let took = Date().timeIntervalSince(start)
        #expect(took < 0.25, "six looks, took \(took) s")
        #expect(!WorkProbe.readsPipe(99_999_999), "gone: no pipe")
    }

    /// T189: what `WinWork.find` needs to place a Git Bash program whose forked parent exited - its parent really gone,
    /// its folder the one its shell was in (Cygwin keeps Windows' current folder in step), and its runtime told apart
    /// from a Windows program by its folder's DLL.
    @Test func aGitBashBackgroundJobHasAGoneParentAndItsShellsFolder() throws {
        let bash = "C:\\Program Files\\Git\\usr\\bin\\bash.exe"
        try #require(FileManager.default.fileExists(atPath: bash), "Git for Windows is on this machine")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t189-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let job = try #require(CreateJobObjectW(nil, nil))
        var limit = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
        limit.BasicLimitInformation.LimitFlags = DWORD(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
        try #require(SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limit,
                                             DWORD(MemoryLayout<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>.size)))
        defer { CloseHandle(job) }  // ends the tail too: it starts after the shell joined
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bash)
        p.currentDirectoryURL = folder
        p.arguments = ["-c", "/usr/bin/sleep 1; : > log; /usr/bin/tail -f log > /dev/null & wait"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        let h = try #require(OpenProcess(DWORD(PROCESS_SET_QUOTA | PROCESS_TERMINATE), false, DWORD(p.processIdentifier)))
        try #require(AssignProcessToJobObject(job, h))
        CloseHandle(h)
        var tail: WinProcess?
        let deadline = Date().addingTimeInterval(15)
        while tail == nil, Date() < deadline {
            Sleep(250)
            let members = Set(WorkProbe.jobMembers(job) ?? [])
            tail = (WorkProbe.read() ?? []).first { members.contains($0.pid) && WinWork.exe($0.path) == "tail.exe" }
        }
        let found = try #require(tail, "tail -f runs")
        let all = WorkProbe.read() ?? []
        #expect(WinWork.parent(of: found, in: Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })) == nil,
                "the bash forked for it has exited")
        #expect(WinWork.normalisedFolder(try #require(WorkProbe.folder(found.pid))) == WinWork.normalisedFolder(folder.path))
        #expect(WorkProbe.isCygwin(found.path) && WorkProbe.isCygwin(bash))
        #expect(!WorkProbe.isCygwin("C:\\Windows\\System32\\cmd.exe") && !WorkProbe.isCygwin("cmd.exe"))
    }

    /// The Mac's T93 on Windows: `steinra run` stopped from its console wakes every process of its job, paused as the
    /// conductor pauses a tree, so each can answer the stop; without a job object only the job's own process.
    @Test func wakeResumesEveryProcessOfAPausedJob() throws {
        func busy() throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
            p.arguments = ["-NoProfile", "-Command", "while($true){$x++}"]
            try p.run()
            return p
        }
        let a = try busy(), b = try busy(), alone = try busy()
        defer { a.terminate(); b.terminate(); alone.terminate() }
        let job = try #require(CreateJobObjectW(nil, nil))
        defer { CloseHandle(job) }
        for p in [a, b] {
            let h = try #require(OpenProcess(DWORD(PROCESS_SET_QUOTA | PROCESS_TERMINATE), false, DWORD(p.processIdentifier)))
            defer { CloseHandle(h) }
            try #require(AssignProcessToJobObject(job, h), "the child joined the job")
        }
        Sleep(1000)
        let rows = try #require(WorkProbe.read())
        let keys = [a, b, alone].map { p in JobKey(pid: p.processIdentifier, started: rows.first { $0.pid == p.processIdentifier }?.started) }
        #expect(WorkProbe.pause(keys) == keys)
        func suspended(_ p: Process) -> Bool? { WorkProbe.read()?.first { $0.pid == p.processIdentifier }?.isSuspended }
        // The pause holds before any wake: otherwise the wake below proves nothing.
        #expect([a, b, alone].map(suspended) == [true, true, true])
        #expect(WorkProbe.jobMembers(job).map(Set.init) == [a.processIdentifier, b.processIdentifier])
        #expect(WorkProbe.wake(job: job, pid: a.processIdentifier) == 2)
        #expect(suspended(a) == false)
        #expect(suspended(b) == false)
        #expect(suspended(alone) == true, "a process outside the job stays paused")
        #expect(WorkProbe.wake(job: nil, pid: alone.processIdentifier) == 1)
        #expect(suspended(alone) == false)
    }
}
