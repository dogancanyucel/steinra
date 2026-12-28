import Foundation
@testable import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// My jobs' readings on this machine (T51): the raw process walk against Windows' own Toolhelp list, and Pause, Resume,
/// folder and arguments on a throwaway busy PowerShell.
@Suite(.serialized) struct WorkProbeTests {
    /// T303: a build's client and its daemon are the two ends of one connection. Both ends of this one are this process's.
    @Test func windowsNamesBothEndsOfAConnection() async throws {
        let server = try WinTestServer { _ in Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".utf8) }, me = Int32(bitPattern: GetCurrentProcessId())
        var place = sockaddr_in()
        place.sin_family = ADDRESS_FAMILY(AF_INET)
        place.sin_addr.S_un.S_addr = UInt32(0x7F00_0001).bigEndian
        place.sin_port = server.port.bigEndian
        let client = socket(AF_INET, SOCK_STREAM, 0)
        defer { closesocket(client) }
        let joined = withUnsafePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(client, $0, Int32(MemoryLayout<sockaddr_in>.size)) } }
        try #require(joined == 0)
        let mine = WorkProbe.connections()[me] ?? [], out = try #require(mine.first { $0.other == server.port })
        #expect(mine.contains(.init(own: server.port, other: out.own)), "the server's end of it: \(mine)")
        #expect(WorkProbe.connections()[4_242_424] == nil)
    }

    /// Told by its arguments, which are read once: it is that daemon for all its life.
    @Test func aBuildToolsDaemonIsKnownByWhatItRuns() throws {
        func start(_ word: String) throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\findstr.exe")
            p.arguments = [word]
            (p.standardInput, p.standardOutput) = (Pipe(), FileHandle.nullDevice)
            try p.run()
            return p
        }
        let daemon = try start("org.gradle.launcher.daemon.bootstrap.GradleDaemon"), other = try start("GradleDaemon")
        defer { daemon.terminate(); other.terminate() }
        let key = WorkProbe.key(Int32(daemon.processIdentifier))
        #expect(WorkProbe.buildTool(key) == "Gradle" && WorkProbe.buildTool(key) == "Gradle")
        #expect(WorkProbe.buildTool(WorkProbe.key(Int32(other.processIdentifier))) == nil)
    }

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
        // A client writes its key into the gate's file as it reads it of itself: to the last digit the one the list has (T223, G3-1).
        let written = try JSONDecoder().decode(JobKey.self, from: JSONEncoder().encode(WorkProbe.key(me)))
        #expect(written == JobKey(pid: me, started: row.started))
    }

    /// T308: csrss runs in every sign-in and opens for no user: left out of the rows, and handed over by its name with what it wrote.
    @Test func aProgramWindowsDoesNotOpenIsHandedOverByItsName() throws {
        var closed: [WinProcess] = []
        let rows = try #require(WorkProbe.read(closed: { closed.append($0) }))
        let one = try #require(closed.first { $0.path == "csrss.exe" }, "\(closed.map(\.path))")
        #expect(one.started != nil && one.read > 0 && !rows.contains { $0.pid == one.pid })
        #expect(closed.allSatisfy { !$0.path.isEmpty && !$0.path.contains("\\") } && rows.allSatisfy { $0.path.contains("\\") })
    }

    /// T308: Windows counts with a program's writes what it puts into a file and what it hands on through a pipe, which the other end has read then (`WinDiskWriters`).
    @Test func aRowSaysWhatWasWrittenAndRead() throws {
        let me = Int32(GetCurrentProcessId()), size = 24 << 20
        func row(_ pid: Int32) throws -> WinProcess { try #require(WorkProbe.read()?.first { $0.pid == pid }) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("written-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try row(me)
        try Data(count: size).write(to: file)
        let after = try row(me)
        #expect(after.written >= before.written + UInt64(size), "a file")
        // cmd's own `type`, whose output this test reads; then it waits for a line.
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        p.arguments = ["/d", "/c", "type", file.path.replacingOccurrences(of: "/", with: "\\"), "&", "set", "/p", "x="]
        (p.standardInput, p.standardOutput, p.standardError) = (input, output, FileHandle.nullDevice)
        try p.run()
        defer { try? input.fileHandleForWriting.close(); if p.isRunning { p.terminate() } }
        var got = 0
        while got < size, case let part = output.fileHandleForReading.availableData, !part.isEmpty { got += part.count }
        try #require(got >= size)
        let typed = try row(Int32(p.processIdentifier)), read = try row(me)
        #expect(typed.written >= UInt64(size) && typed.read >= UInt64(size), "through the pipe: \(typed.written), from the file: \(typed.read)")
        #expect(typed.written < 2 * UInt64(size), "nothing twice")
        #expect(read.read >= after.read + UInt64(size), "and this end has read it")
    }

    /// T276: My jobs says of a program what Free up memory and Task Manager say. Half a gigabyte Windows has promised this very process, and no one has touched, is none of it.
    @Test func aRowsMemoryIsWhatLiesInMemory() throws {
        let me = Int32(GetCurrentProcessId())
        func mine() throws -> UInt64 { try #require(WorkProbe.read()?.first { $0.pid == me }).bytes }
        let before = try mine(), size = SIZE_T(512 << 20)
        let block = try #require(VirtualAlloc(nil, size, DWORD(MEM_COMMIT | MEM_RESERVE), DWORD(PAGE_READWRITE)))
        defer { VirtualFree(block, 0, DWORD(MEM_RELEASE)) }
        // Other tests of this process run beside it.
        #expect(try mine() < before + 384 << 20, "promised, not used")
        for at in stride(from: 0, to: Int(size), by: 4096) { block.storeBytes(of: 1, toByteOffset: at, as: UInt8.self) }
        #expect(try mine() > 400 << 20, "used")
    }

    /// T276: what a job holds of the memory is counted by two offsets more: this process's own against what Windows says of it by its documented call. A file two programs share counts once.
    @Test func whatAProcessHoldsInMemoryIsWindowsOwnNumber() throws {
        var counters = PROCESS_MEMORY_COUNTERS()
        counters.cb = DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS>.size)
        var own: UInt64 = 0, all: UInt64 = 0
        #expect(WorkProbe.walk { pid, _, field in
            guard pid == Int32(GetCurrentProcessId()) else { return true }
            (own, all) = (UInt64(field(WorkProbe.Layout.ownInMemory)), UInt64(field(WorkProbe.Layout.inMemory)))
            return false
        })
        try #require(K32GetProcessMemoryInfo(GetCurrentProcess(), &counters, counters.cb))
        let said = UInt64(counters.WorkingSetSize)
        #expect(all > said / 2 && all < said * 2, "\(all) read, \(said) said")
        #expect(own > 1 << 20 && own < all, "\(own) of \(all)")
        #expect(WorkProbe.inMemory([(own: 100, all: 5_100), (own: 200, all: 5_200), (own: 30, all: 40)]) == 5_330, "the model both read is there once")
        #expect(WorkProbe.inMemory([]) == 0 && WorkProbe.inMemory([(own: 9, all: 7)]) == 9, "read at two moments, the part may pass the whole")
    }

    /// T318: a gate job's whole tree by the job's own process, as its `steinra run` counts it, for what Steinra keeps for it.
    @Test func aGateJobsMemoryIsReadByItsOwnProcess() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        p.arguments = ["/c", "ping -n 30 127.0.0.1 >nul"]
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        defer { p.terminate() }
        let pid = p.processIdentifier, key = WorkProbe.key(pid)
        defer { _ = WorkProbe.endTree(key) }
        #expect(WorkProbe.inMemory(gateJobs: [pid]).isEmpty, "no job object of the gate's")
        let job = try #require(withWide(GateJobObject.name(pid: pid)) { CreateJobObjectW(nil, $0) })
        defer { CloseHandle(job) }
        let process = try #require(OpenProcess(DWORD(PROCESS_SET_QUOTA | PROCESS_TERMINATE), false, DWORD(bitPattern: pid)))
        defer { CloseHandle(process) }
        try #require(AssignProcessToJobObject(job, process))
        // Two looks at two moments, and a program that starts grows between them: 2.1 MB and 7.3 on a full PC (2026-12-26). Compared once they agree; a wrong count never does.
        var all: [Int32: UInt64] = [:], one: UInt64 = 0, own: UInt64 = 0
        for _ in 0..<50 {
            all = WorkProbe.inMemory(gateJobs: [pid, 4])
            (one, own) = (try #require(all[pid]), try #require(WorkProbe.inMemory(job: job)))
            if one > own / 2 && one < own * 2 { break }
            Sleep(100)
        }
        #expect(all.count == 1 && one > 256 << 10 && one < 64 << 20, "\(all)")
        #expect(one > own / 2 && one < own * 2, "\(one) here, \(own) as its client counts")
        #expect(WorkProbe.inMemory(gateJobs: []).isEmpty)
    }

    /// T229: a process's own word of who started it, of a 64-bit program and a 32-bit one, and of this very process against what it knows of itself.
    @Test func aProcessSaysWhichChatStartedIt() throws {
        let mine = try #require(WorkProbe.environment(Int32(GetCurrentProcessId())))
        let known = ProcessInfo.processInfo.environment
        // Counted first: a red line prints what it compared, and an environment may hold a key.
        let missing = known.filter { !mine.contains($0.key + "=" + $0.value) }.count
        #expect(missing == 0 && known.count > 5, "\(known.count) known, \(mine.count) read")
        #expect(WorkProbe.lines(Array("A=1\0B=2\0\0CLAUDE_CODE_SESSION_ID=old\0".utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }) == ["A=1", "B=2"], "behind the end")
        for (folder, chat) in [("System32", true), ("SysWOW64", true), ("System32", false)] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "C:\\Windows\\\(folder)\\cmd.exe")
            p.arguments = ["/c", "ping -n 30 127.0.0.1 >nul"]
            p.environment = known.filter { !$0.key.hasPrefix("CLAUDE") }.merging(chat ? ["CLAUDE_CODE_SESSION_ID": "s-1", "CLAUDE_CODE_HOST_SESSION_ID": "h-1"] : [:]) { $1 }
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            defer { p.terminate() }
            let key = WorkProbe.key(p.processIdentifier)
            #expect(WorkProbe.startedBy(key) == (chat ? .chat(["s-1", "h-1"]) : .noChat), "\(folder)")
            _ = WorkProbe.endTree(key)
        }
        #expect(WorkProbe.startedBy(JobKey(pid: 4, started: Date())) == nil, "Windows' own does not say")
    }

    /// T229: what Windows holds for a program that Git Bash started, as measured: not "no chat", or the row of every `tail` and `make` of a chat was gone.
    @Test func aGitBashProgramDoesNotSayWhoStartedIt() {
        let stub = ["MSYSTEM=MINGW64", "PATH=C:/x", "SYSTEMDRIVE=C:", "SYSTEMROOT=C:/Windows", "WINDIR=C:/Windows"]
        #expect(WorkProbe.said(in: stub) == nil)
        #expect(WorkProbe.said(in: stub + ["UserProfile=C:/Users/me"]) == .noChat)
        #expect(WorkProbe.said(in: stub + ["CLAUDE_CODE_SESSION_ID=s"]) == .chat(["s"]) && WorkProbe.said(in: []) == nil)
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
        // One that has ended since says nothing; and an install moves the gate's running command aside, whose path is then another (red once beside one, 2026-12-24).
        let moved = asked.map { (was: $0.path, now: WorkProbe.imagePath($0.pid)) }.filter { !$0.now.isEmpty && $0.now != $0.was && !$0.now.contains("steinra-old-gate") }
        #expect(moved.isEmpty, "\(moved.map { $0.was + " -> " + $0.now })")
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

    /// T205: Windows numbers every start; that, not the clock, says which of two processes came first.
    @Test func aStartsNumberTellsAReusedPidFromAClockSetBack() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\PING.EXE")
        child.arguments = ["-n", "20", "127.0.0.1"]
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        defer { child.terminate() }
        let me = Int32(bitPattern: GetCurrentProcessId()), pid = child.processIdentifier
        let mine = try #require(WorkProbe.order(of: me)), its = try #require(WorkProbe.order(of: pid))
        #expect(mine < its)
        // As after a clock set back: this process seems the younger one.
        let now = Date()
        var list = [WinProcess(pid: me, ppid: 0, path: "a", started: now + 3600), WinProcess(pid: pid, ppid: me, path: "b", started: now)]
        WorkProbe.readOrders(&list)
        #expect(list.map(\.order) == [mine, its])
        #expect(WinWork.tree(of: me, in: list) == [me, pid])
        let all = try #require(WorkProbe.read())
        #expect(all.first { $0.pid == pid }?.order == its && all.filter { $0.order != nil }.count > all.count / 2)
        // Asked once for its life; a process that took the pid is asked anew.
        var asked: [Int32] = [], two = [WinProcess(pid: 8, ppid: 0, path: "a", started: now), WinProcess(pid: 12, ppid: 0, path: "b", started: now)]
        let kept = WorkProbe.number(&two, known: [:]) { asked.append($0); return UInt64($0) }
        two[1].started = now + 1
        let next = WorkProbe.number(&two, known: kept) { asked.append($0); return 99 }
        #expect(asked == [8, 12, 12] && two.map(\.order) == [8, 99] && next.count == 2)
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
        /// `setPaused` waits 0.1 s at most; with every core taken a busy thread stops later than that (a render beside the suite, 2026-12-22).
        func stops() -> Bool {
            for _ in 0..<200 {
                if row()?.isSuspended == true { return true }
                Sleep(50)
            }
            return false
        }
        let read0 = try #require(row())
        #expect(!read0.isSuspended)
        // Another start time is another process that got the pid: nothing reaches it.
        var stranger = read0
        stranger.started = read0.started?.addingTimeInterval(-60)
        #expect(WorkProbe.setPaused(true, [stranger]) == 0)
        #expect(WorkProbe.end([stranger]) == 0)
        #expect(WorkProbe.setPaused(true, [read0]) == 1)
        #expect(stops())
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
        #expect(stops())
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
        #expect(WorkProbe.pause(keys) == keys)
        // The wait alone is timed, the part T173 bounded: it ends at 100 ms plus one look even if a process never reads
        // as stopped. The whole pause, Windows' own suspending included, once took 4.5 s in a full parallel suite beside
        // a render, and passed alone three times at 90 % CPU (2026-12-20); suspending is not this test's to time.
        let start = Date()
        WorkProbe.waitUntilStopped(Set(keys.map(\.pid)))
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

    /// A 32-bit program's folder and input come from its own 32-bit PEB: the 64-bit PEB's copy read `C:\WINDOWS\` for
    /// Windows' 32-bit `py.exe` working in a session's folder, so `WinWork.find` gave its job no session (measured
    /// 2026-12-20, T188). SysWOW64's PING and findstr are 32-bit on every 64-bit Windows.
    @Test func aThirtyTwoBitProgramsFolderAndInputAreItsOwn() throws {
        let wow = "C:\\Windows\\SysWOW64\\"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t188-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func start(_ name: String, _ arguments: [String], input: Any) throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: wow + name)
            p.arguments = arguments
            p.currentDirectoryURL = folder
            p.standardInput = input
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            return p
        }
        let feed = Pipe()
        let ping = try start("PING.EXE", ["-n", "30", "127.0.0.1"], input: FileHandle.nullDevice)
        let findstr = try start("findstr.exe", ["zz"], input: feed)
        defer { ping.terminate(); findstr.terminate() }
        Sleep(500)
        let native = folder.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? ""
        for p in [ping, findstr] {
            #expect(WinWork.normalisedFolder(try #require(WorkProbe.folder(p.processIdentifier))) == WinWork.normalisedFolder(native))
        }
        #expect(WorkProbe.readsPipe(findstr.processIdentifier) && !WorkProbe.readsPipe(ping.processIdentifier))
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
        // It ends right after it has started the program: a first look under load came in between (T223).
        var forked: WinProcess?, looked = false
        repeat {
            if let all = WorkProbe.read() {  // no list from Windows says nothing of who has gone (T223, G3-8)
                looked = true
                forked = WinWork.parent(of: found, in: Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }))
            }
            if forked != nil || !looked { Sleep(100) }
        } while (forked != nil || !looked) && Date() < deadline
        #expect(looked && forked == nil, "the bash forked for it has exited")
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
        // Until each is at its loop: a PowerShell still starting on a loaded laptop was not held by the pause (T254's last red round, after a second's wait).
        let pids = Set([a, b, alone].map(\.processIdentifier)), deadline = Date().addingTimeInterval(60)
        var rows = try #require(WorkProbe.read())
        while rows.filter({ pids.contains($0.pid) && $0.cpuNanos > 1_500_000_000 }).count < 3, Date() < deadline {
            Sleep(200)
            rows = try #require(WorkProbe.read())
        }
        let keys = [a, b, alone].map { p in JobKey(pid: p.processIdentifier, started: rows.first { $0.pid == p.processIdentifier }?.started) }
        // By the count, as before Windows 11 and by another tool; a pause Steinra holds only Steinra ends (`BoundPauseTests`).
        #expect(WorkProbe.setPaused(true, keys.map(WorkProbe.process)) == 3)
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
