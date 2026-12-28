// My jobs on Windows (T51): every process of this sign-in session with its parent, start time, CPU time, its own memory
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
    typealias CreateState = @convention(c) (UnsafeMutablePointer<HANDLE?>?, ULONG, UnsafeMutableRawPointer?, HANDLE?, UInt64) -> LONG
    typealias ChangeState = @convention(c) (HANDLE?, HANDLE?, Int32, UnsafeMutableRawPointer?, SIZE_T, UInt64) -> LONG
    let querySystem: QuerySystem
    let queryProcess: QueryProcess
    let suspend: ProcessCall
    let resume: ProcessCall
    /// NtCreateProcessStateChange and NtChangeProcessState: Windows 11 has them, nil before it (`WorkProbe.bind`).
    let createState: CreateState?, changeState: ChangeState?

    static let shared: NtDll? = {
        guard let library = withWide("ntdll.dll", { GetModuleHandleW($0) }),
              let a = GetProcAddress(library, "NtQuerySystemInformation"),
              let b = GetProcAddress(library, "NtQueryInformationProcess"),
              let c = GetProcAddress(library, "NtSuspendProcess"),
              let d = GetProcAddress(library, "NtResumeProcess") else { return nil }
        return NtDll(querySystem: unsafeBitCast(a, to: QuerySystem.self), queryProcess: unsafeBitCast(b, to: QueryProcess.self),
                     suspend: unsafeBitCast(c, to: ProcessCall.self), resume: unsafeBitCast(d, to: ProcessCall.self),
                     createState: GetProcAddress(library, "NtCreateProcessStateChange").map { unsafeBitCast($0, to: CreateState.self) },
                     changeState: GetProcAddress(library, "NtChangeProcessState").map { unsafeBitCast($0, to: ChangeState.self) })
    }()
}

public enum WorkProbe {
    /// SYSTEM_PROCESS_INFORMATION and SYSTEM_THREAD_INFORMATION on x64, read by offset (winternl.h hides these fields
    /// as Reserved): the layout every process tool uses. `processesMatchWindowsOwnList` checks it against Toolhelp.
    enum Layout {
        static let next = 0x00, threads = 0x04, ownInMemory = 0x08, createTime = 0x20, userTime = 0x28, kernelTime = 0x30
        static let inMemory = 0x90
        static let nameLength = 0x38, name = 0x40
        static let pid = 0x50, parent = 0x58, session = 0x64, readBytes = 0xE8, writtenBytes = 0xF0, firstThread = 0x100
        static let threadSize = 0x50, threadState = 0x44, waitReason = 0x48
    }

    /// Every process in this sign-in session whose path Windows gives (other users' and services' are left out, as
    /// the Mac keeps to the owner's uid). nil when Windows does not answer (T108): an empty list would read as every
    /// job ended.
    /// - closed: gets those of the session whose path Windows refuses (one run as administrator), by the file name the system's list has.
    public static func read(closed: (WinProcess) -> Void = { _ in }) -> [WinProcess]? {
        var out: [WinProcess] = []
        var memo = paths.withLock { $0 }
        let answered = walk { pid, suspended, field in
            func signed(_ at: Int) -> Int64 { Int64(Int(bitPattern: field(at))) }
            let started = date(fromFileTime: signed(Layout.createTime))
            // A Windows process never execs another program, so its name cannot change: name 0. A refusal ("") is kept
            // too: a process Windows will not open for this user (an elevated one) refuses for its whole life.
            let path = started.map { memo.path(pid: pid, started: $0, name: 0) { imagePath(pid) } ?? "" } ?? imagePath(pid)
            var row = WinProcess(pid: pid, ppid: Int32(truncatingIfNeeded: field(Layout.parent)), path: path.isEmpty ? imageName(field) : path,
                                 cpuNanos: UInt64(signed(Layout.userTime) + signed(Layout.kernelTime)) * 100,
                                 bytes: UInt64(field(Layout.ownInMemory)),
                                 started: started, isSuspended: suspended.all, isHeld: suspended.held)
            (row.written, row.read) = (UInt64(field(Layout.writtenBytes)), UInt64(field(Layout.readBytes)))
            row.hasEnded = hasEnded(pid)
            if path.isEmpty { closed(row) } else { out.append(row) }
            return true
        }
        guard answered else { return nil }
        memo.endRead()
        paths.withLock { $0 = memo }
        readOrders(&out)
        var ends: [Int32: Set<BuildDaemons.Link>]?
        return BuildDaemons.lend(out, tool: buildTool) { pid in
            let known = ends ?? connections()
            ends = known
            return known[pid] ?? []
        }
    }

    /// Whether the program of this number has given its exit code (`WinProcess.hasEnded`). Asked of each one at each read, 0.2 ms for 160 of them (2026-12-27): the list itself does not say,
    /// and to go by the one thread that is left would miss a program with a second one stuck in a driver.
    static func hasEnded(_ pid: Int32) -> Bool {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else { return false }
        defer { CloseHandle(process) }
        var code: DWORD = 0
        return GetExitCodeProcess(process, &code) && code != DWORD(STILL_ACTIVE)
    }

    /// A UNICODE_STRING whose text lies in the same answer, valid during the walk.
    private static func imageName(_ field: (Int) -> UInt) -> String {
        let length = Int(field(Layout.nameLength) & 0xFFFF)
        guard length > 0, let text = UnsafeRawPointer(bitPattern: field(Layout.name)) else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: text, count: length).bindMemory(to: UInt16.self), as: UTF16.self)
    }

    /// Which build tool's daemon a `java` program is; the same all its life, so it is asked once (T303).
    static func buildTool(_ key: JobKey) -> String? {
        if let known = buildTools.withLock({ $0[key] }) { return known.isEmpty ? nil : known }
        guard let words = arguments(key.pid) else { return nil }
        let tool = BuildHelpers.tool(arguments: words) ?? ""
        buildTools.withLock { if $0.count > 256 { $0 = [:] }; $0[key] = tool }
        return tool.isEmpty ? nil : tool
    }
    private static let buildTools = Mutex<[JobKey: String]>([:])

    /// The open connections of every program, by their ports alone: Windows names the process at each end in one call for IPv4 and one for IPv6. Asked only while a build tool's daemon
    /// runs. Empty when Windows does not say.
    static func connections() -> [Int32: Set<BuildDaemons.Link>] {
        guard let ask = tcpTable else { return [:] }
        var out: [Int32: Set<BuildDaemons.Link>] = [:]
        // MIB_TCPROW_OWNER_PID and MIB_TCP6ROW_OWNER_PID, by offset: a count, then the rows.
        for (family, row, state, own, other, owner) in [(ULONG(AF_INET), 24, 0, 8, 16, 20), (ULONG(AF_INET6), 56, 48, 20, 44, 52)] {
            var size: DWORD = 0
            _ = ask(nil, &size, false, family, 4, 0)  // TCP_TABLE_OWNER_PID_CONNECTIONS
            // The table grows between the two calls: asked again with more room, a few times at most.
            for _ in 0..<4 where size > 0 && size < 1 << 24 {
                size += DWORD(16 * row)
                let table = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
                defer { table.deallocate() }
                let answer = ask(table, &size, false, family, 4, 0)
                if answer == DWORD(ERROR_INSUFFICIENT_BUFFER) { continue }
                guard answer == DWORD(NO_ERROR) else { break }
                for i in 0..<Int(table.load(as: DWORD.self)) {
                    let at = table + 4 + i * row
                    func word(_ offset: Int) -> UInt32 { (at + offset).loadUnaligned(as: UInt32.self) }
                    func port(_ offset: Int) -> UInt16 { UInt16(truncatingIfNeeded: word(offset)).byteSwapped }
                    guard word(state) == 5 else { continue }  // MIB_TCP_STATE_ESTAB
                    out[Int32(bitPattern: word(owner)), default: []].insert(.init(own: port(own), other: port(other)))
                }
                break
            }
        }
        return out
    }

    private typealias TCPTable = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<DWORD>?, WindowsBool, ULONG, Int32, ULONG) -> DWORD
    /// iphlpapi's GetExtendedTcpTable, taken by name as ntdll's calls are.
    private static let tcpTable: TCPTable? = {
        guard let library = withWide("iphlpapi.dll", { LoadLibraryExW($0, nil, DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32)) }), let call = GetProcAddress(library, "GetExtendedTcpTable") else { return nil }
        return unsafeBitCast(call, to: TCPTable.self)
    }()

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
        guard answered else { return nil }
        readOrders(&out)
        return out
    }

    /// The start numbers (`WinProcess.order`), kept from read to read: a process keeps its own for life, so each is asked for once. Asked only of
    /// a pair that looked wrong by the clock (T205), a stranger that looked right after the clock had gone back was taken for the parent (T223).
    private static let orders = Mutex<[JobKey: UInt64]>([:])
    static func readOrders(_ list: inout [WinProcess]) {
        let known = orders.withLock { $0 }, now = number(&list, known: known) { order(of: $0) }
        orders.withLock { $0 = now }
    }

    /// Fills the numbers in from the ones known, asking for the rest; gives back what the next read knows.
    static func number(_ list: inout [WinProcess], known: [JobKey: UInt64], ask: (Int32) -> UInt64?) -> [JobKey: UInt64] {
        var now: [JobKey: UInt64] = [:]
        for i in list.indices {
            let key = JobKey(pid: list[i].pid, started: list[i].started)
            guard let number = known[key] ?? ask(list[i].pid) else { continue }
            list[i].order = number
            now[key] = number
        }
        return now
    }

    /// ProcessSequenceNumber (class 92; every process of the session answered without admin and in the order of its start, 2026-12-22).
    static func order(of pid: Int32) -> UInt64? {
        guard let nt = NtDll.shared, let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else { return nil }
        defer { CloseHandle(process) }
        var number: UInt64 = 0, got: ULONG = 0
        return nt.queryProcess(process, 92, &number, ULONG(MemoryLayout<UInt64>.size), &got) == 0 && number > 0 ? number : nil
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
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else { return "" }
        defer { CloseHandle(process) }
        return RunningPrograms.imagePath(process)
    }

    /// FILETIME ticks (100 ns since 1601) to a date; nil for 0 (a process Windows gives no start time).
    static func date(fromFileTime ticks: Int64) -> Date? {
        ticks > 0 ? Date(timeIntervalSince1970: Double(ticks - 116_444_736_000_000_000) / 10_000_000) : nil
    }

    /// The process's current folder, from its PEB (CurrentDirectory's UNICODE_STRING in its parameters): readable for
    /// this user's processes without admin (measured). nil when Windows refuses.
    public static func folder(_ pid: Int32) -> String? {
        parameters(pid, access: 0) { _, at, readMemory in
            guard let place = at.field(at.currentDirectory), let header = readMemory(place, at.pointer * 2) else { return nil }
            let length = Int(UInt16(header[0]) | UInt16(header[1]) << 8)
            guard length > 0, length < 65_536, let text = readMemory(at.word(header, at.pointer), length) else { return nil }
            return text.withUnsafeBytes { String(decoding: $0.bindMemory(to: UInt16.self), as: UTF16.self) }
        } ?? nil
    }

    /// What a process says itself of who started it (`StartedBy`, T229): its environment lies beside its folder. The chat's ids alone are taken out of it, and kept
    /// while the process lives, for they never change. nil when Windows refuses, or nothing of an environment is there.
    public static func startedBy(_ key: JobKey) -> StartedBy? {
        if let known = said.withLock({ $0[key] }) { return known }
        guard let read = environment(key.pid).flatMap(said(in:)) else { return nil }
        said.withLock { if $0.count > 512 { $0 = [:] }; $0[key] = read }
        return read
    }
    private static let said = Mutex<[JobKey: StartedBy]>([:])

    /// The line the watchdog around a process was given to run (`BG_GUARD_CMD`, bg_guard.py), by which its render-run is found (T306): what bash hands on to a Windows program lies in that
    /// one's own block. Read once: it never changes.
    public static func guardLine(_ pid: Int32) -> String? {
        let key = key(pid)
        if let known = guardLines.withLock({ $0[key] }) { return known.isEmpty ? nil : known }
        guard let all = environment(pid) else { return nil }
        let line = all.first { $0.hasPrefix("BG_GUARD_CMD=") }.map { String($0.dropFirst(13)) } ?? ""
        guardLines.withLock { if $0.count > 512 { $0 = [:] }; $0[key] = line }
        return line.isEmpty ? nil : line
    }
    private static let guardLines = Mutex<[JobKey: String]>([:])

    /// A program that Git Bash starts is handed its environment by the Cygwin runtime and not by Windows, whose block then holds PATH, MSYSTEM and three more
    /// (measured 2026-12-23): that says nothing, and never "no chat". Read as that, an `rsync` or a `make` of a chat had no row on My jobs.
    static func said(in environment: [String]) -> StartedBy? {
        let said = StartedBy(environment: environment)
        return said == .noChat && !environment.contains { $0.uppercased().hasPrefix("USERPROFILE=") } ? nil : said  // not words: a variable every whole one has
    }

    /// "NAME=value" each, as they stand in the process now.
    static func environment(_ pid: Int32) -> [String]? {
        parameters(pid, access: 0) { _, at, readMemory -> [String]? in
            func pointer(_ offset: UInt) -> UInt? { at.field(offset).flatMap { readMemory($0, at.pointer) }.map { at.word($0, 0) } }
            guard let start = pointer(at.environment), start != 0, let size = pointer(at.environmentSize), size >= 4, size < 1 << 22,
                  let block = readMemory(start, Int(size) & ~1) else { return nil }
            return lines(block)
        } ?? nil
    }

    /// Up to the empty one that ends them: what lies behind it is left over from before a variable was taken out.
    static func lines(_ block: [UInt8]) -> [String] {
        block.withUnsafeBytes { raw in
            raw.bindMemory(to: UInt16.self).split(separator: 0, omittingEmptySubsequences: false).prefix { !$0.isEmpty }.map { String(decoding: $0, as: UTF16.self) }
        }
    }

    /// Whether the process reads its input from a pipe (the Mac's `ProcessProbe.readsPipe`, T183): `x | tail -1` in Git
    /// Bash or cmd. Its StandardInput handle (ProcessParameters +0x20) is copied here and its type asked - one file-type
    /// query, 50-230 us in all (measured 2026-12-19, 12 pipe readers). A background job's `tail -f log` reads NUL (a
    /// character device): no pipe. Never ask such a handle for its pipe's server or client process: that query waits
    /// for the reader's pending read and hung the probe (GetNamedPipeServerProcessId on a `findstr` in a cmd pipeline).
    public static func readsPipe(_ pid: Int32) -> Bool {
        parameters(pid, access: DWORD(PROCESS_DUP_HANDLE)) { process, at, readMemory in
            guard let place = at.field(at.standardInput), let input = readMemory(place, at.pointer).map({ at.word($0, 0) }),
                  input != 0 else { return false }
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

    /// Where a process's RTL_USER_PROCESS_PARAMETERS sit and how they are laid out: 8-byte pointers for a 64-bit
    /// program, 4-byte ones for a 32-bit program (WOW64), whose own copy hangs off its 32-bit PEB.
    struct Parameters {
        let address: UInt
        /// 8 or 4.
        let pointer: Int
        var standardInput: UInt { pointer == 8 ? 0x20 : 0x18 }
        var currentDirectory: UInt { pointer == 8 ? 0x38 : 0x24 }
        /// The environment's address, and its size in bytes.
        var environment: UInt { pointer == 8 ? 0x80 : 0x48 }
        var environmentSize: UInt { pointer == 8 ? 0x3F0 : 0x290 }
        /// The address of the field at `offset`; nil past user-mode memory. `address` comes from the process's own PEB,
        /// which it can write: a plain `+` on 0xFFFF_FFFF_FFFF_FFF0 trapped and ended Steinra on every read (T202).
        func field(_ offset: UInt) -> UInt? {
            let (sum, overflow) = address.addingReportingOverflow(offset)
            return overflow || sum > (pointer == 8 ? 0x7FFF_FFFF_FFFF : 0xFFFF_FFFF) ? nil : sum
        }
        func word(_ bytes: [UInt8], _ at: Int) -> UInt {
            pointer == 8 ? WorkProbe.word(bytes, at) : UInt(bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) })
        }
    }

    /// Opens the process for reading its memory (plus `access`), finds its parameters through its PEB
    /// (ProcessParameters at +0x20, or at +0x10 of a 32-bit program's 32-bit PEB) and hands `body` the process, them and
    /// a memory reader; nil when Windows refuses (another user's process, or one that ended). A 32-bit program's 64-bit
    /// PEB holds a copy Windows set up before it ran: Windows' `py.exe` launcher read `C:\WINDOWS\` there while it worked
    /// in a session's folder, so its job lost its session (measured 2026-12-20, T188).
    private static func parameters<T>(_ pid: Int32, access: DWORD,
                                      _ body: (HANDLE, Parameters, (UInt, Int) -> [UInt8]?) -> T) -> T? {
        guard let nt = NtDll.shared,
              let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ) | access, false, DWORD(bitPattern: pid)) else { return nil }
        defer { CloseHandle(process) }
        func readMemory(_ address: UInt, _ count: Int) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: count)
            var done: SIZE_T = 0
            guard ReadProcessMemory(process, UnsafeRawPointer(bitPattern: address), &bytes, SIZE_T(count), &done), done == count else { return nil }
            return bytes
        }
        var peb32: UInt = 0  // ProcessWow64Information (26): the 32-bit PEB's address, 0 for a 64-bit program
        if nt.queryProcess(process, 26, &peb32, ULONG(MemoryLayout<UInt>.size), nil) == 0, peb32 != 0 {
            guard let at = readMemory(peb32 + 0x10, 4) else { return nil }
            let narrow = Parameters(address: 0, pointer: 4)
            return body(process, Parameters(address: narrow.word(at, 0), pointer: 4), readMemory)
        }
        var basic = [UInt](repeating: 0, count: 6)  // PROCESS_BASIC_INFORMATION: PebBaseAddress is the second field
        guard nt.queryProcess(process, 0, &basic, ULONG(basic.count * 8), nil) == 0, basic[1] != 0 else { return nil }
        guard let peb = readMemory(basic[1] + 0x20, 8) else { return nil }
        return body(process, Parameters(address: word(peb, 0), pointer: 8), readMemory)
    }

    private static func word(_ bytes: [UInt8], _ at: Int) -> UInt {
        bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt.self) }
    }

    /// The process's arguments, split as Windows splits them (CommandLineToArgvW); nil when Windows refuses.
    /// ProcessCommandLineInformation (60) answers with a UNICODE_STRING followed by its text.
    public static func arguments(_ pid: Int32) -> [String]? {
        guard let nt = NtDll.shared,
              let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else { return nil }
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

    /// The owner's, the run order's and the conductor's Pause: the keys that stand now. Each ends with Steinra (`bind`), or before Windows 11 waits for its next start.
    /// The keys are suspended first and waited for together (`waitUntilStopped`).
    public static func pause(_ keys: [JobKey]) -> [JobKey] {
        let paused = keys.filter { bind($0) || apply(true, [process($0)])[0] }
        waitUntilStopped(Set(paused.map(\.pid)))
        return paused
    }

    public static func resume(_ keys: [JobKey]) { setPaused(false, keys.filter { !unbind($0) }.map(process)) }

    // MARK: - A pause that ends with the program that made it (T278, the Mac's T275)

    /// This program's pauses by process, each a state-change object of Windows': what it paused runs again once its handle is closed, by this program or by its end, however it ended (1 ms after
    /// a kill, measured 2026-12-24). NtSuspendProcess outlives its caller, and a job Steinra had paused stood still from Task Manager's End task until the next start. No watcher
    /// beside Steinra is needed for it, as on the Mac. NtResumeProcess does nothing to such a pause: only this program ends it (`OneSteinra.askToWake`).
    private static let bound = Mutex<[JobKey: UInt]>([:])

    /// The ones of these this program holds so.
    static func holds(_ keys: [JobKey]) -> [JobKey] { bound.withLock { held in keys.filter { held[$0] != nil } } }

    /// false before Windows 11 and where Windows refuses: the caller pauses by the count then.
    private static func bind(_ key: JobKey) -> Bool {
        // A second object on it would need a second end.
        if !holds([key]).isEmpty { return true }
        guard let nt = NtDll.shared, let create = nt.createState, let change = nt.changeState,
              let process = openSame(process(key), access: DWORD(PROCESS_SUSPEND_RESUME | PROCESS_SET_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION)) else { return false }
        defer { CloseHandle(process) }
        var state: HANDLE?
        // PROCESS_STATE_ALL_ACCESS, and ProcessStateChangeSuspend. Without attributes no program Steinra starts takes the handle along and keeps the pause alive.
        guard create(&state, 0x001F_0001, nil, process, 0) == 0, let state else { return false }
        guard change(state, process, 0, nil, 0, 0) == 0 else { CloseHandle(state); return false }
        bound.withLock { $0[key] = UInt(bitPattern: state) }
        return true
    }

    /// false when this program does not hold it so.
    private static func unbind(_ key: JobKey) -> Bool {
        guard let state = bound.withLock({ $0.removeValue(forKey: key) }) else { return false }
        CloseHandle(HANDLE(bitPattern: state))
        return true
    }

    /// Steinra closes and leaves these paused for the one that comes back in a moment (T174): by the count, which needs nobody to live.
    public static func leavePaused(_ keys: [JobKey]) {
        for key in holds(keys) where apply(true, [process(key)])[0] { _ = unbind(key) }
    }

    /// What the Steinra before this one left so is this one's, and ends with it. One that something else woke meanwhile stays awake.
    public static func takeOver(_ keys: [JobKey]) {
        for key in standing(keys) where bind(key) { _ = apply(false, [process(key)]) }
    }

    /// The ones of these that stand still now; all of them while Windows gives no list.
    static func standing(_ keys: [JobKey]) -> [JobKey] {
        let running = stillRunning(Set(keys.map(\.pid)))
        return keys.filter { !running.contains($0.pid) }
    }

    /// What a dead Steinra's list names. On Windows 11 it runs again already, and one wake too many would start a thread that a program holds back itself.
    public static func wakeLeft(_ keys: [JobKey]) { resume(standing(keys)) }

    /// `steinra run`'s wake-up when its console stops it (the Mac's SIGCONT beside the signal, T93 d0ae9d4): Windows
    /// runs a Ctrl+C handler on a new thread even in a suspended process, but a handler that hands the stop to its main
    /// thread (Python, measured 2026-12-06) ends nothing while that thread is suspended. Each process in `job` (else
    /// `pid` alone) is resumed once - the conductor's or the owner's one pause; the pids come from the live job object,
    /// so none is a stranger, and a bare `pid` is the caller's own child, whose process handle it holds open - Windows
    /// does not hand that pid to another process while the handle lives (bug scan 2026-12-19). The count resumed.
    /// A pause Steinra holds (`bind`) it does not reach: the caller asks Steinra too (`OneSteinra.askToWake`).
    @discardableResult
    public static func wake(job: HANDLE?, pid: Int32) -> Int {
        guard let nt = NtDll.shared else { return 0 }
        var done = 0
        for member in job.flatMap(jobMembers) ?? [pid] {
            guard let process = OpenProcess(DWORD(PROCESS_SUSPEND_RESUME), false, DWORD(bitPattern: member)) else { continue }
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

    /// What everything that ever ran in a gate job's job object has used of the processor, in nanoseconds: what has ended counts too, which no list of processes shows (T277). nil when
    /// there is no job object by that name.
    public static func gateJobCPU(_ pid: Int32) -> UInt64? {
        guard let job = withWide(GateJobObject.name(pid: pid), { OpenJobObjectW(DWORD(0x0004), false, $0) }) else { return nil }
        defer { CloseHandle(job) }
        var account = JOBOBJECT_BASIC_ACCOUNTING_INFORMATION()
        guard QueryInformationJobObject(job, JobObjectBasicAccountingInformation, &account, DWORD(MemoryLayout<JOBOBJECT_BASIC_ACCOUNTING_INFORMATION>.size), nil) else { return nil }
        return UInt64(max(0, account.TotalUserTime.QuadPart + account.TotalKernelTime.QuadPart)) * 100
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

    /// What everything in a job object holds of the PC's memory now (T276): the part of each program that is its own and, once, the largest part one of them shares, for a file
    /// mapped into memory, such as a model's, stands in no program's own. Its private bytes are what Windows has promised it, used or not: an Unreal run that had asked 4 GB was
    /// promised 7.9 and took 1.2 to 3.9 of the free memory (2026-12-24). nil when Windows does not say.
    public static func inMemory(job: HANDLE) -> UInt64? {
        guard let members = jobMembers(job).map(Set.init) else { return nil }
        var parts: [(own: UInt64, all: UInt64)] = []
        let answered = walk { pid, _, field in
            if members.contains(pid) { parts.append((UInt64(field(Layout.ownInMemory)), UInt64(field(Layout.inMemory)))) }
            return true
        }
        return answered && !parts.isEmpty ? inMemory(parts) : nil
    }

    /// The same for each of these gate jobs, by the job's own process, in one look at Windows' list (T318): what one still has to take is kept for it (`Gate.Running.stillGrows`).
    /// Left out: one whose job object is not there, or of which nothing runs any more.
    public static func inMemory(gateJobs pids: [Int32]) -> [Int32: UInt64] {
        let members = Dictionary(pids.compactMap { pid in gateJobMembers(pid).map { (pid, $0) } }, uniquingKeysWith: { a, _ in a })
        guard !members.isEmpty else { return [:] }
        let all = members.values.reduce(into: Set<Int32>()) { $0.formUnion($1) }
        var parts: [Int32: (own: UInt64, all: UInt64)] = [:]
        let answered = walk { pid, _, field in
            if all.contains(pid) { parts[pid] = (UInt64(field(Layout.ownInMemory)), UInt64(field(Layout.inMemory))) }
            return true
        }
        guard answered else { return [:] }
        return members.compactMapValues { m in
            let own = m.compactMap { parts[$0] }
            return own.isEmpty ? nil : inMemory(own)
        }
    }

    static func inMemory(_ parts: [(own: UInt64, all: UInt64)]) -> UInt64 {
        parts.reduce(0) { $0 + $1.own } + (parts.map { $0.all > $0.own ? $0.all - $0.own : 0 }.max() ?? 0)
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

    /// Back to full speed where it runs idle now: a slowed job's heirs (`JobHands.free`), none of which Steinra slowed itself.
    public static func free(_ list: [SlowedProcess]) {
        unslow(list.filter { slowState($0.key)?.priority == UInt32(IDLE_PRIORITY_CLASS) })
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

    /// The ones of these that run at idle priority now (`JobHands.idle`).
    public static func idle(_ keys: [JobKey]) -> [JobKey] { keys.filter { slowState($0)?.priority == UInt32(IDLE_PRIORITY_CLASS) } }

    /// His Desktop, Documents and Downloads, wherever they lie and whatever they are called (`FirstProject.choices`).
    public static func personalFolders() -> [String] {
        var ids = [FOLDERID_Desktop, FOLDERID_Documents, FOLDERID_Downloads]
        return ids.indices.compactMap { HealthReadings.knownFolder(&ids[$0]) }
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

    /// Ends a job and everything under it, and gives back what still runs a second later, outermost first. One that ended by itself between
    /// the read and the end counted as one that would not, and a job that was gone was told as running on (T217).
    /// nil: Windows gave no list, or the job is not in it.
    /// - never: Steinra itself, which a job's own `steinra run` may have opened: ended with the job, what it holds paused stood still (T223).
    public static func endTree(_ key: JobKey, wait: TimeInterval = 1, never: Set<Int32> = OneSteinra.running()) -> [WinProcess]? {
        guard let list = read(), list.contains(where: { $0.pid == key.pid && isSame($0, key) }) else { return nil }
        let tree = Set(WinWork.tree(of: key.pid, in: list, never: never)), job = list.filter { tree.contains($0.pid) }
        let left = endAll(job.reversed(), wait: wait)
        return left.filter { $0.pid == key.pid } + left.filter { $0.pid != key.pid }
    }

    /// Ends these, given leaves first, and gives back what still runs a moment later: TerminateProcess returns before the process is gone, and
    /// one that left by itself between the read and the end is no refusal (T217; My jobs' own Stop counted those as out of reach: T223).
    public static func endAll(_ processes: [WinProcess], wait: TimeInterval = 1) -> [WinProcess] {
        end(processes)
        return settled(within: wait) { processes.filter(isRunning) }
    }

    /// Asks what is left every 20 ms, until nothing is or the time is up.
    static func settled<T>(within seconds: Double, _ left: () -> [T]) -> [T] {
        let start = GetTickCount64(), limit = ULONGLONG(seconds * 1000)
        while true {
            let now = left()
            if now.isEmpty || GetTickCount64() - start >= limit { return now }
            Sleep(20)
        }
    }
    private static func isSame(_ p: WinProcess, _ key: JobKey) -> Bool { abs((p.started?.timeIntervalSince1970 ?? 0) - key.started) < 0.001 }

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

    /// The processes with a window of their own on the taskbar. A console's window belongs to its console: Windows names the program in it.
    public static func windowOwners() -> Set<Int32> {
        Set(TopWindows.read().filter { TopWindows.className($0.handle) != "ConsoleWindowClass" }.map { Int32(bitPattern: $0.pid) })  // not words: a window class
    }

    /// Whether Windows still has the process: true also of one that has given its exit code and hangs on its way out, which `isRunning` calls ended (T341).
    public static func isHere(_ p: WinProcess) -> Bool {
        guard let process = openSame(p, access: DWORD(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE)) else { return false }
        defer { CloseHandle(process) }
        return WaitForSingleObject(process, 0) == DWORD(WAIT_TIMEOUT)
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
        // `bitPattern`: a pid is read from files any program can write, and a negative one ended Steinra at every look (T205).
        guard let process = OpenProcess(access, false, DWORD(bitPattern: p.pid)) else { return nil }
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
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else {
            return JobKey(pid: pid, started: nil)
        }
        defer { CloseHandle(process) }
        return JobKey(pid: pid, started: started(process))
    }

    /// Whether the key's process still runs: same pid, same start time, not exited.
    /// One Windows will not open for this user (a client in an administrator's terminal) is asked of the system's list: taken for gone, its
    /// job left the line at the first look (T205).
    public static func alive(_ key: JobKey) -> Bool {
        guard key.pid > 0, key.started > 0 else { return false }
        if isRunning(process(key)) { return true }
        if let open = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: key.pid)) {
            CloseHandle(open)
            return false
        }
        return GetLastError() == DWORD(ERROR_ACCESS_DENIED) && isListed(key, in: links() ?? [])
    }

    static func isListed(_ key: JobKey, in list: [WinProcess]) -> Bool {
        list.contains { $0.pid == key.pid && abs(($0.started?.timeIntervalSince1970 ?? 0) - key.started) < 0.001 }
    }
}
