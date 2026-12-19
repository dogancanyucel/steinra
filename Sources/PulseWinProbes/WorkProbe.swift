// My jobs on Windows (T51): every process of this sign-in session with its parent, start time, CPU time, private bytes
// and whether all its threads are suspended - one NtQuerySystemInformation call - and, only where the rule asks, a
// process's working folder and arguments. Pause and Resume as Resource Monitor's "Suspend process" does them.
// Measured on the laptop: PLAN.md "T51 My jobs on Windows".
import Foundation
import PulseCore
import Synchronization
import WinSDK

/// ntdll's process calls, taken by name as SetupAPI's are (`HealthReadings.swift`): they are not in WinSDK's Swift module.
/// The signatures are the ones Process Hacker and Windows' own tools use; NtSuspendProcess / NtResumeProcess are what
/// Resource Monitor calls.
struct NtDll: @unchecked Sendable {
    typealias QuerySystem = @convention(c) (Int32, UnsafeMutableRawPointer?, ULONG, UnsafeMutablePointer<ULONG>?) -> LONG
    typealias QueryProcess = @convention(c) (HANDLE?, Int32, UnsafeMutableRawPointer?, ULONG, UnsafeMutablePointer<ULONG>?) -> LONG
    typealias ProcessCall = @convention(c) (HANDLE?) -> LONG
    let querySystem: QuerySystem
    let queryProcess: QueryProcess
    let suspend: ProcessCall
    let resume: ProcessCall

    static let shared: NtDll? = {
        guard let library = withWide("ntdll.dll", { GetModuleHandleW($0) }),
              let a = GetProcAddress(library, "NtQuerySystemInformation"),
              let b = GetProcAddress(library, "NtQueryInformationProcess"),
              let c = GetProcAddress(library, "NtSuspendProcess"),
              let d = GetProcAddress(library, "NtResumeProcess") else { return nil }
        return NtDll(querySystem: unsafeBitCast(a, to: QuerySystem.self), queryProcess: unsafeBitCast(b, to: QueryProcess.self),
                     suspend: unsafeBitCast(c, to: ProcessCall.self), resume: unsafeBitCast(d, to: ProcessCall.self))
    }()
}

public enum WorkProbe {
    /// SYSTEM_PROCESS_INFORMATION and SYSTEM_THREAD_INFORMATION on x64, read by offset (winternl.h hides these fields
    /// as Reserved): the layout every process tool uses. `processesMatchWindowsOwnList` checks it against Toolhelp.
    enum Layout {
        static let next = 0x00, threads = 0x04, createTime = 0x20, userTime = 0x28, kernelTime = 0x30
        static let pid = 0x50, parent = 0x58, session = 0x64, privateBytes = 0xC8, firstThread = 0x100
        static let threadSize = 0x50, threadState = 0x44, waitReason = 0x48
    }

    /// Every process in this sign-in session whose path Windows gives (other users' and services' are left out, as
    /// the Mac keeps to the owner's uid). nil when Windows does not answer (T108): an empty list would read as every
    /// job ended.
    public static func read() -> [WinProcess]? {
        var out: [WinProcess] = []
        var memo = paths.withLock { $0 }
        let answered = walk { pid, suspended, field in
            func signed(_ at: Int) -> Int64 { Int64(Int(bitPattern: field(at))) }
            let started = date(fromFileTime: signed(Layout.createTime))
            // A Windows process never execs another program, so its name cannot change: name 0. A refusal ("") is kept
            // too: a process Windows will not open for this user (an elevated one) refuses for its whole life.
            let path = started.map { memo.path(pid: pid, started: $0, name: 0) { imagePath(pid) } ?? "" } ?? imagePath(pid)
            guard !path.isEmpty else { return true }
            out.append(WinProcess(pid: pid, ppid: Int32(truncatingIfNeeded: field(Layout.parent)), path: path,
                                  cpuNanos: UInt64(signed(Layout.userTime) + signed(Layout.kernelTime)) * 100,
                                  bytes: UInt64(field(Layout.privateBytes)),
                                  started: started, isSuspended: suspended.all, isHeld: suspended.held))
            return true
        }
        guard answered else { return nil }
        memo.endRead()
        paths.withLock { $0 = memo }
        return out
    }

    /// Paths from the read before (`PathMemo`, the Mac's T145b): asking Windows each process's path every read made a
    /// read of 174 processes 9.6-13.2 ms, 4.4-7.2 ms with the memo (debug, 4 alternated pairs of 40 reads, T184,
    /// 2026-12-19). One memo for every reader (My jobs on the main thread, the minute's walk on its own); two
    /// reads at once each work on a copy and the later one's is kept.
    private static let paths = Mutex(PathMemo())

    /// How many paths the memo holds (tests).
    static var rememberedPaths: Int { paths.withLock { $0.count } }

    /// This session's processes with only their parent and start time: no path and no process handle, one system list
    /// (T117: read fresh at the one look where a GPU user is traced up to its gate job). nil when Windows does not answer.
    public static func links() -> [WinProcess]? {
        var out: [WinProcess] = []
        let answered = walk { pid, _, field in
            out.append(WinProcess(pid: pid, ppid: Int32(truncatingIfNeeded: field(Layout.parent)), path: "",
                                  started: date(fromFileTime: Int64(Int(bitPattern: field(Layout.createTime))))))
            return true
        }
        return answered ? out : nil
    }

    /// Of `pids`, the ones that may still run now: some thread runnable or none suspended yet (`WinThreads.judge`'s
    /// `held` is false). A pid not in this session's list has ended and is left out. One system list, no process handle.
    static func stillRunning(_ pids: Set<Int32>) -> Set<Int32> {
        var out: Set<Int32> = []
        walk { pid, suspended, _ in
            if pids.contains(pid), !suspended.held { out.insert(pid) }
            return true
        }
        return out
    }

    /// Walks the system's process list (this sign-in session's processes, pid over 4): each one's pid, what its threads
    /// say about a suspension (`WinThreads.judge`), and an 8-byte field reader; `visit` returns false to stop. False
    /// when Windows gave no list: the buffer is walked only after the call succeeded (before T108 any other failure
    /// walked unwritten memory).
    @discardableResult
    static func walk(_ visit: (Int32, (all: Bool, held: Bool), (Int) -> UInt) -> Bool) -> Bool {
        guard let nt = NtDll.shared else { return false }
        var size: ULONG = 512 * 1024
        var buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
        defer { buffer.deallocate() }
        var needed: ULONG = 0
        // STATUS_INFO_LENGTH_MISMATCH: grow and ask again (processes start between the two calls).
        var status = nt.querySystem(5, buffer, size, &needed)
        while status == LONG(bitPattern: 0xC000_0004) {
            buffer.deallocate()
            size = max(needed, size) + 64 * 1024
            buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
            status = nt.querySystem(5, buffer, size, &needed)
        }
        guard status >= 0 else { return false }   // NT_SUCCESS
        // Session 0 is Windows' services: a failed read left at 0 would list them as the owner's, with Pause and Stop on
        // their rows (T161; hard rule: never system processes). No session, no list - unknown, as a failed walk.
        var mySession: DWORD = 0
        guard ProcessIdToSessionId(GetCurrentProcessId(), &mySession) else { return false }
        var offset = 0
        while offset + Layout.firstThread <= Int(size) {
            let entry = buffer + offset
            func read<T>(_ at: Int, _: T.Type) -> T { entry.loadUnaligned(fromByteOffset: at, as: T.self) }
            let pid = Int32(truncatingIfNeeded: read(Layout.pid, UInt.self))
            if pid > 4, read(Layout.session, UInt32.self) == mySession {
                let threads = Int(read(Layout.threads, UInt32.self))
                let states = (0..<threads).map { t -> (state: UInt32, reason: UInt32) in
                    let base = Layout.firstThread + t * Layout.threadSize
                    return (read(base + Layout.threadState, UInt32.self), read(base + Layout.waitReason, UInt32.self))
                }
                if !visit(pid, WinThreads.judge(states), { read($0, UInt.self) }) { return true }
            }
            let next = Int(read(Layout.next, UInt32.self))
            if next == 0 { break }
            offset += next
        }
        return true
    }

    static func imagePath(_ pid: Int32) -> String {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(pid)) else { return "" }
        defer { CloseHandle(process) }
        return RunningPrograms.imagePath(process)
    }

    /// FILETIME ticks (100 ns since 1601) to a date; nil for 0 (a process Windows gives no start time).
    static func date(fromFileTime ticks: Int64) -> Date? {
        ticks > 0 ? Date(timeIntervalSince1970: Double(ticks - 116_444_736_000_000_000) / 10_000_000) : nil
    }

    /// The process's current folder, from its PEB (ProcessParameters at +0x20, CurrentDirectory's UNICODE_STRING at
    /// +0x38): readable for this user's processes without admin (measured). nil when Windows refuses.
    public static func folder(_ pid: Int32) -> String? {
        parameters(pid, access: 0) { _, at, readMemory in
            guard let header = readMemory(at + 0x38, 16) else { return nil }
            let length = Int(UInt16(header[0]) | UInt16(header[1]) << 8)
            guard length > 0, length < 65_536, let text = readMemory(word(header, 8), length) else { return nil }
            return text.withUnsafeBytes { String(decoding: $0.bindMemory(to: UInt16.self), as: UTF16.self) }
        } ?? nil
    }

    /// Whether the process reads its input from a pipe (the Mac's `ProcessProbe.readsPipe`, T183): `x | tail -1` in Git
    /// Bash or cmd. Its StandardInput handle (ProcessParameters +0x20) is copied here and its type asked - one file-type
    /// query, 50-230 us in all (measured 2026-12-19, 12 pipe readers). A background job's `tail -f log` reads NUL (a
    /// character device): no pipe. Never ask such a handle for its pipe's server or client process: that query waits
    /// for the reader's pending read and hung the probe (GetNamedPipeServerProcessId on a `findstr` in a cmd pipeline).
    public static func readsPipe(_ pid: Int32) -> Bool {
        parameters(pid, access: DWORD(PROCESS_DUP_HANDLE)) { process, at, readMemory in
            guard let input = readMemory(at + 0x20, 8).map({ word($0, 0) }), input != 0 else { return false }
            var mine: HANDLE?
            guard DuplicateHandle(process, HANDLE(bitPattern: input), GetCurrentProcess(), &mine, 0, false,
                                  DWORD(DUPLICATE_SAME_ACCESS)), let mine else { return false }
            defer { CloseHandle(mine) }
            return GetFileType(mine) == DWORD(FILE_TYPE_PIPE)
        } ?? false
    }

    /// Whether a program runs on a Cygwin runtime (`WinWork.find`'s `isCygwin`, T189): its folder holds msys-2.0.dll
    /// (Git Bash, MSYS2) or cygwin1.dll. One look per folder, kept: a few dozen program folders a session.
    public static func isCygwin(_ path: String) -> Bool { cygwinFolders.isCygwin(path) }
    private static let cygwinFolders = CygwinFolders()

    final class CygwinFolders: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: Bool] = [:]

        func isCygwin(_ path: String) -> Bool {
            guard let cut = path.lastIndex(where: { $0 == "\\" || $0 == "/" }) else { return false }
            let folder = String(path[..<cut]), key = folder.lowercased()
            lock.lock()
            defer { lock.unlock() }
            if let answer = known[key] { return answer }
            let answer = ["msys-2.0.dll", "cygwin1.dll"].contains { FileManager.default.fileExists(atPath: folder + "\\" + $0) }
            known[key] = answer
            return answer
        }
    }

    /// Opens the process for reading its memory (plus `access`), finds its RTL_USER_PROCESS_PARAMETERS through the PEB
    /// (ProcessParameters at +0x20) and hands `body` the process, that address and a memory reader; nil when Windows
    /// refuses (another user's process, or one that ended).
    private static func parameters<T>(_ pid: Int32, access: DWORD,
                                      _ body: (HANDLE, UInt, (UInt, Int) -> [UInt8]?) -> T) -> T? {
        guard let nt = NtDll.shared,
              let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ) | access, false, DWORD(pid)) else { return nil }
        defer { CloseHandle(process) }
        var basic = [UInt](repeating: 0, count: 6)  // PROCESS_BASIC_INFORMATION: PebBaseAddress is the second field
        guard nt.queryProcess(process, 0, &basic, ULONG(basic.count * 8), nil) == 0, basic[1] != 0 else { return nil }
        func readMemory(_ address: UInt, _ count: Int) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: count)
            var done: SIZE_T = 0
            guard ReadProcessMemory(process, UnsafeRawPointer(bitPattern: address), &bytes, SIZE_T(count), &done), done == count else { return nil }
            return bytes
        }
        guard let peb = readMemory(basic[1] + 0x20, 8) else { return nil }
        return body(process, word(peb, 0), readMemory)
    }

    private static func word(_ bytes: [UInt8], _ at: Int) -> UInt {
        bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt.self) }
    }

    /// The process's arguments, split as Windows splits them (CommandLineToArgvW); nil when Windows refuses.
    /// ProcessCommandLineInformation (60) answers with a UNICODE_STRING followed by its text.
    public static func arguments(_ pid: Int32) -> [String]? {
        guard let nt = NtDll.shared,
              let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(pid)) else { return nil }
        defer { CloseHandle(process) }
        var needed: ULONG = 0
        _ = nt.queryProcess(process, 60, nil, 0, &needed)
        guard needed > 16, needed < 1 << 20 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(needed), alignment: 8)
        defer { buffer.deallocate() }
        guard nt.queryProcess(process, 60, buffer, needed, &needed) == 0 else { return nil }
        let length = Int(buffer.loadUnaligned(as: UInt16.self)) / 2
        guard let text = buffer.loadUnaligned(fromByteOffset: 8, as: UnsafePointer<WCHAR>?.self) else { return nil }
        var line = Array(UnsafeBufferPointer(start: text, count: length))
        line.append(0)
        var count: Int32 = 0
        guard let argv = CommandLineToArgvW(line, &count) else { return nil }
        defer { LocalFree(argv) }
        return (0..<Int(count)).compactMap { argv[$0].map { String(decodingCString: $0, as: UTF16.self) } }
    }

    /// Pauses (true) or resumes (false) each process; the count Windows accepted. A process that ended, or whose pid
    /// now belongs to another process (a different start time), is skipped: a click never reaches a stranger.
    @discardableResult
    public static func setPaused(_ paused: Bool, _ processes: [WinProcess]) -> Int {
        let reached = apply(paused, processes)
        if paused { waitUntilStopped(Set(zip(processes, reached).filter(\.1).map(\.0.pid))) }
        return reached.filter { $0 }.count
    }

    /// Suspends or resumes each process without waiting; for each, whether Windows accepted it.
    static func apply(_ paused: Bool, _ processes: [WinProcess]) -> [Bool] {
        guard let nt = NtDll.shared else { return processes.map { _ in false } }
        return processes.map { p in
            guard let process = openSame(p, access: DWORD(PROCESS_SUSPEND_RESUME | PROCESS_QUERY_LIMITED_INFORMATION)) else { return false }
            defer { CloseHandle(process) }
            return (paused ? nt.suspend(process) : nt.resume(process)) == 0
        }
    }

    /// NtSuspendProcess returns before every thread has stopped (a thread running on another core stops when the
    /// suspension reaches it), so a read straight after could still call the job running and the conductor count it.
    /// One wait for every process paused together, until none has a runnable thread (`held`), 2 ms between looks, at
    /// most 100 ms in all: it runs on the UI thread. Before T173 each process waited alone until every thread read
    /// suspended, which a Git Bash process never does (its waiting threads keep their old wait reason), so each one
    /// spent 50 looks of a ~13 ms list: five Git Bash sleepers froze the window 4.0-4.2 s (measured 2026-12-19).
    static func waitUntilStopped(_ pids: Set<Int32>) {
        guard !pids.isEmpty else { return }
        let deadline = Date().addingTimeInterval(0.1)
        var left = pids
        while true {
            left = stillRunning(left)
            if left.isEmpty || Date() >= deadline { return }
            Sleep(2)
        }
    }

    /// A key as the probe's process (only pid and start time are read); a key without a start time reaches nothing.
    static func process(_ key: JobKey) -> WinProcess {
        WinProcess(pid: key.pid, ppid: 0, path: "", started: key.started > 0 ? Date(timeIntervalSince1970: key.started) : nil)
    }

    /// The run order's and the conductor's Pause: the keys Windows suspended.
    /// The keys are suspended first and waited for together (`waitUntilStopped`).
    public static func pause(_ keys: [JobKey]) -> [JobKey] {
        let paused = zip(keys, apply(true, keys.map(process))).filter(\.1).map(\.0)
        waitUntilStopped(Set(paused.map(\.pid)))
        return paused
    }

    public static func resume(_ keys: [JobKey]) { setPaused(false, keys.map(process)) }

    /// `steinra run`'s wake-up when its console stops it (the Mac's SIGCONT beside the signal, T93 d0ae9d4): Windows
    /// runs a Ctrl+C handler on a new thread even in a suspended process, but a handler that hands the stop to its main
    /// thread (Python, measured 2026-12-06) ends nothing while that thread is suspended. Each process in `job` (else
    /// `pid` alone) is resumed once - the conductor's or the owner's one pause; the pids come from the live job object,
    /// so none is a stranger, and a bare `pid` is the caller's own child, whose process handle it holds open - Windows
    /// does not hand that pid to another process while the handle lives (bug scan 2026-12-19). The count resumed.
    @discardableResult
    public static func wake(job: HANDLE?, pid: Int32) -> Int {
        guard let nt = NtDll.shared else { return 0 }
        var done = 0
        for member in job.flatMap(jobMembers) ?? [pid] {
            guard let process = OpenProcess(DWORD(PROCESS_SUSPEND_RESUME), false, DWORD(member)) else { continue }
            if nt.resume(process) == 0 { done += 1 }
            CloseHandle(process)
        }
        return done
    }

    /// The pids in a gate job's job object, opened by the name `steinra run` gave it (`GateJobObject`, T123); nil when
    /// there is none by that name (a job started by an older gate, or one that ended) or Windows does not answer.
    public static func gateJobMembers(_ pid: Int32) -> Set<Int32>? {
        // JOB_OBJECT_QUERY (0x0004): enough to list the members, nothing to change the job.
        guard let job = withWide(GateJobObject.name(pid: pid), { OpenJobObjectW(DWORD(0x0004), false, $0) }) else { return nil }
        defer { CloseHandle(job) }
        return jobMembers(job).map(Set.init)
    }

    /// The pids in a job object (JOBOBJECT_BASIC_PROCESS_ID_LIST: two counts, then one ULONG_PTR per process); nil when
    /// Windows does not answer. Room for 1,024 processes: a job past that is woken in part.
    static func jobMembers(_ job: HANDLE) -> [Int32]? {
        let slots = 1024
        let size = 2 * MemoryLayout<DWORD>.size + slots * MemoryLayout<ULONG_PTR>.size
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        guard QueryInformationJobObject(job, JobObjectBasicProcessIdList, buffer, DWORD(size), nil) else { return nil }
        let listed = Int(buffer.load(fromByteOffset: MemoryLayout<DWORD>.size, as: DWORD.self))
        return (0..<min(listed, slots)).map {
            Int32(truncatingIfNeeded: buffer.load(fromByteOffset: 2 * MemoryLayout<DWORD>.size + $0 * MemoryLayout<ULONG_PTR>.size,
                                                  as: ULONG_PTR.self))
        }
    }

    /// The conductor's slowing (the Mac's background mode, `taskpolicy -b`): Windows' efficiency mode as Task Manager
    /// sets it - the idle priority class and EcoQoS (execution-speed throttling: efficient cores, lower clocks), so the
    /// job still uses what is idle and gives way to everything else. Frees no memory. Returns the processes reached,
    /// each with the priority class it had.
    public static func slow(_ keys: [JobKey]) -> [SlowedProcess] {
        keys.compactMap { key in
            guard let handle = openSame(process(key), access: DWORD(PROCESS_SET_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION)) else { return nil }
            defer { CloseHandle(handle) }
            let before = GetPriorityClass(handle)
            guard before != 0, SetPriorityClass(handle, DWORD(IDLE_PRIORITY_CLASS)) else { return nil }
            _ = setEcoQoS(handle, on: true)
            return SlowedProcess(key: key, priority: UInt32(before))
        }
    }

    /// Back to full speed: the priority class it had, and EcoQoS handed back to Windows' own choice.
    public static func unslow(_ list: [SlowedProcess]) {
        for slowed in list {
            guard let handle = openSame(process(slowed.key), access: DWORD(PROCESS_SET_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION)) else { continue }
            SetPriorityClass(handle, DWORD(slowed.priority))
            _ = setEcoQoS(handle, on: nil)
            CloseHandle(handle)
        }
    }

    /// The priority class and whether EcoQoS is on, read back from Windows; nil when it refuses.
    public static func slowState(_ key: JobKey) -> (priority: UInt32, eco: Bool)? {
        guard let handle = openSame(process(key), access: DWORD(PROCESS_QUERY_LIMITED_INFORMATION)) else { return nil }
        defer { CloseHandle(handle) }
        // Windows refuses the read unless Version is filled in (measured: a zero Version fails, 1 answers).
        var state = PROCESS_POWER_THROTTLING_STATE(Version: 1, ControlMask: 0, StateMask: 0)
        guard GetProcessInformation(handle, ProcessPowerThrottling, &state, DWORD(MemoryLayout<PROCESS_POWER_THROTTLING_STATE>.size)) else { return nil }
        return (UInt32(GetPriorityClass(handle)), state.ControlMask & 1 != 0 && state.StateMask & 1 != 0)
    }

    /// on: true throttles, false asks for full speed, nil lets Windows decide (no mask): what the process had before
    /// Steinra cannot be read on every Windows 11 build, and a program that set EcoQoS itself sets it again.
    static func setEcoQoS(_ handle: HANDLE, on: Bool?) -> Bool {
        let speed: ULONG = 0x1  // PROCESS_POWER_THROTTLING_EXECUTION_SPEED
        var state = PROCESS_POWER_THROTTLING_STATE(Version: 1, ControlMask: on == nil ? 0 : speed, StateMask: on == true ? speed : 0)
        return SetProcessInformation(handle, ProcessPowerThrottling, &state, DWORD(MemoryLayout<PROCESS_POWER_THROTTLING_STATE>.size))
    }

    /// Ends each process at once (TerminateProcess), with the same start-time check; the count ended. A paused
    /// process ends as well. Used only after the owner's two confirmations.
    @discardableResult
    public static func end(_ processes: [WinProcess]) -> Int {
        var done = 0
        for p in processes {
            guard let process = openSame(p, access: DWORD(PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION)) else { continue }
            if TerminateProcess(process, 1) { done += 1 }
            CloseHandle(process)
        }
        return done
    }

    /// Ends the one process with this pid and start (a stuck crash reporter after the owner's yes, T145); false when it
    /// is gone, its pid now belongs to a newer process, or Windows refuses.
    public static func end(_ key: JobKey) -> Bool { end([process(key)]) == 1 }

    /// Stop's normal quit: `WM_CLOSE` to the windows of the processes that are still the ones read, by the same
    /// start-time check, so an id Windows gave a new process while the confirmation was open is never asked. The count
    /// of windows asked.
    @discardableResult
    public static func askToClose(_ processes: [WinProcess]) -> Int {
        ProgramControl.askToClose(pids: processes.compactMap { p in
            guard let process = openSame(p, access: DWORD(PROCESS_QUERY_LIMITED_INFORMATION)) else { return nil }
            CloseHandle(process)
            return UInt32(bitPattern: p.pid)
        })
    }

    /// Whether any of the processes owns a visible top-level window a normal close (WM_CLOSE) reaches. A job without
    /// one cannot be asked to stop: Ctrl+C sent through its console did not reach a background job Git Bash started
    /// (measured, PLAN.md "T51 My jobs on Windows").
    public static func windowed(_ pids: [Int32]) -> Bool {
        let set = Set(pids.map { UInt32(bitPattern: $0) })
        return TopWindows.read().contains { set.contains($0.pid) }
    }

    /// Whether the process is still running (it may have ended between the read and now).
    public static func isRunning(_ p: WinProcess) -> Bool {
        guard let process = openSame(p, access: DWORD(PROCESS_QUERY_LIMITED_INFORMATION)) else { return false }
        defer { CloseHandle(process) }
        var code: DWORD = 0
        return GetExitCodeProcess(process, &code) && code == DWORD(STILL_ACTIVE)
    }

    /// A handle to the process only if it is the one read: same pid and same start time (to the millisecond).
    static func openSame(_ p: WinProcess, access: DWORD) -> HANDLE? {
        guard let process = OpenProcess(access, false, DWORD(p.pid)) else { return nil }
        guard let expected = p.started, let now = started(process),
              abs(now.timeIntervalSince(expected)) < 0.001 else { CloseHandle(process); return nil }
        return process
    }

    /// When the process started, as the walk's CreateTime reads it; nil when Windows refuses.
    static func started(_ process: HANDLE) -> Date? {
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(process, &created, &exited, &kernel, &user) else { return nil }
        return date(fromFileTime: Int64(created.dwHighDateTime) << 32 | Int64(created.dwLowDateTime))
    }

    /// The gate's key for a process (its client, its job): pid and start time, the Mac's `ProcessProbe.started`.
    /// A process that ended or that Windows will not open gives a key without a start time, which matches nothing.
    public static func key(_ pid: Int32) -> JobKey {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(pid)) else {
            return JobKey(pid: pid, started: nil)
        }
        defer { CloseHandle(process) }
        return JobKey(pid: pid, started: started(process))
    }

    /// Whether the key's process still runs: same pid, same start time, not exited.
    public static func alive(_ key: JobKey) -> Bool { key.started > 0 && isRunning(process(key)) }
}
