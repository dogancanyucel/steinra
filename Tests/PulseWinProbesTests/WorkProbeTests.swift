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
        #expect(WorkProbe.jobMembers(job).map(Set.init) == [a.processIdentifier, b.processIdentifier])
        #expect(WorkProbe.wake(job: job, pid: a.processIdentifier) == 2)
        #expect(suspended(a) == false)
        #expect(suspended(b) == false)
        #expect(suspended(alone) == true, "a process outside the job stays paused")
        #expect(WorkProbe.wake(job: nil, pid: alone.processIdentifier) == 1)
        #expect(suspended(alone) == false)
    }
}
