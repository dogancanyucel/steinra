import Darwin
import Foundation
import PulseCore
import Synchronization

/// Every process's memory footprint through libproc. Returns nothing inside the App Sandbox (measured 2026-11-12: 0 pids),
/// which is why RAM per app is a direct-distribution feature. Root-owned processes cannot be read without root; their
/// memory is reported as the remainder (`unreadable` in `Grouper.summarize`).
public final class ProcessProbe: Sendable {
    /// One for the app's readers (the sampler, My jobs, the order and conductor), so they share `paths`.
    public static let shared = ProcessProbe()
    /// Outer .app path → whether it bundles Electron. Bounded by the number of apps on the Mac, checked once each.
    private let electronCache = Mutex<[String: Bool]>([:])
    /// Paths from the last read (`PathMemo`). Two reads at once each work on a copy; the later one's is kept.
    private let paths = Mutex(PathMemo())
    /// rusage CPU times are Mach ticks, not nanoseconds, on Apple silicon (1 tick = 125/3 ns on M-series).
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return (UInt64(max(t.numer, 1)), UInt64(max(t.denom, 1)))
    }()

    public init() {}

    /// - includeUnreadable: also return root-owned processes, with footprint and CPU 0, for their parent links only
    ///   (`ActiveWork` walks a Terminal tab's shell up through the root `login`). Off for RAM per app, whose process
    ///   counts would otherwise grow.
    /// - Returns: nil when macOS gives no list: unknown, never "nothing runs" — read as empty, My jobs dropped its run order
    ///   and Clean up disk ticked a running app's cache (the laptop's 2c4d06ef, ported T123). A failed second call
    ///   returned -1, and `prefix(-1)` traps.
    public func read(includeUnreadable: Bool = false) -> [ProcessRow]? {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(n) + 32)
        let got = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard got > 0 else { return nil }
        var rows: [ProcessRow] = []
        rows.reserveCapacity(got)
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        var memo = paths.withLock { $0 }
        func askPath(_ pid: Int32) -> String? {
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            return len > 0 ? String(decoding: pathBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
        }
        for pid in pids.prefix(got) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            } == 0
            guard ok || includeUnreadable else { memo.keep(pid: pid); continue }  // root process: counted in the remainder
            var bsd = proc_bsdinfo()
            let hasBSD = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0
            // macOS keeps the full record of root's processes from us, not the short one: without its parent, the root `login`
            // of every Terminal tab (and of screen) read as having none, and no job under it was listed (T149, 2026-12-19).
            let short = hasBSD ? nil : Self.shortBSD(pid)
            // The start tells one process from a newer one with its pid; without it the path is asked every time.
            let path = (hasBSD ? memo.path(pid: pid, started: Self.started(bsd), name: Self.name(bsd)) { askPath(pid) } : askPath(pid)) ?? "pid \(pid)"
            let ticks = ok ? info.ri_user_time + info.ri_system_time : 0
            rows.append(ProcessRow(pid: pid, path: path, uid: hasBSD ? bsd.pbi_uid : short?.pbsi_uid ?? 0, footprint: ok ? info.ri_phys_footprint : 0,
                                   ppid: hasBSD ? Int32(bitPattern: bsd.pbi_ppid) : Int32(bitPattern: short?.pbsi_ppid ?? 0),
                                   cpuNanos: ticks * Self.timebase.numer / Self.timebase.denom,
                                   started: hasBSD ? Self.started(bsd) : nil, isStopped: hasBSD && bsd.pbi_status == UInt32(SSTOP),
                                   pgid: hasBSD ? Int32(bitPattern: bsd.pbi_pgid) : 0))
        }
        memo.endRead()
        paths.withLock { $0 = memo }
        return rows
    }

    /// The kernel's name of the process (its first 16 bytes), as a number to compare.
    private static func name(_ bsd: proc_bsdinfo) -> UInt64 {
        withUnsafeBytes(of: bsd.pbi_comm) { b in
            b.loadUnaligned(fromByteOffset: 0, as: UInt64.self) &* 31 &+ b.loadUnaligned(fromByteOffset: 8, as: UInt64.self)
        }
    }

    static func bsd(_ pid: Int32) -> proc_bsdinfo? {
        var bsd = proc_bsdinfo()
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? bsd : nil
    }

    private static func shortBSD(_ pid: Int32) -> proc_bsdshortinfo? {
        var short = proc_bsdshortinfo()
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &short, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0 ? short : nil
    }

    static func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
    }

    static func started(_ bsd: proc_bsdinfo) -> Date {
        Date(timeIntervalSince1970: Double(bsd.pbi_start_tvsec) + Double(bsd.pbi_start_tvusec) / 1e6)
    }

    /// Whether the process a key names still runs: its pid is there with the same start, not a newer process that took
    /// the pid. The one check for the gate, My jobs' buttons and MCP's cancel_job.
    public static func alive(_ key: JobKey) -> Bool { started(key.pid).map { JobKey(pid: key.pid, started: $0) == key } ?? false }

    /// One process's start, read the same way as `read()` so a `JobKey` made from a row matches; nil when it is gone.
    public static func started(_ pid: Int32) -> Date? {
        bsd(pid).map(started)
    }

    /// The parent's pid, or nil when the process is gone (T95: a GPU user is traced up to the gate job it runs under).
    public static func parent(_ pid: Int32) -> Int32? {
        bsd(pid).map { Int32(bitPattern: $0.pbi_ppid) }
    }

    /// A process's working folder; nil when it cannot be read (another user's process, or it exited).
    public static func cwd(_ pid: Int32) -> String? {
        var v = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
        let path = withUnsafeBytes(of: v.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    /// A process's arguments (argv, without the environment); nil when they cannot be read (another user's process,
    /// or it exited). Asked only for an interpreter that started a command, to name the agent by its script.
    public static func arguments(_ pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        // Layout: argc, the executable's path, padding NULs, then argc NUL-terminated arguments.
        let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = MemoryLayout<Int32>.size
        while i < size, buffer[i] != 0 { i += 1 }
        while i < size, buffer[i] == 0 { i += 1 }
        var args: [String] = []
        while args.count < argc, i < size {
            let start = i
            while i < size, buffer[i] != 0 { i += 1 }
            args.append(String(decoding: buffer[start..<i], as: UTF8.self))
            i += 1
        }
        return args.count == argc ? args : nil
    }

    /// The pipes a process reads and writes. Two jobs of one script (`a & b`) share shell and process group as a
    /// pipeline (`a | b`) does, so nothing else tells them apart (measured 2026-12-19).
    public static func pipes(_ pid: Int32) -> PipeEnds? {
        PipeEnds(input: pipe(pid, fd: 0)?.own, output: pipe(pid, fd: 1)?.peer)
    }

    /// The pipe a process holds at `fd` (0 its input, 1 its output); nil when that is no pipe.
    private static func pipe(_ pid: Int32, fd: Int32) -> (own: UInt64, peer: UInt64)? {
        var info = pipe_fdinfo()
        let size = Int32(MemoryLayout<pipe_fdinfo>.size)
        guard proc_pidfdinfo(pid, fd, PROC_PIDFDPIPEINFO, &info, size) == size else { return nil }
        return (info.pipeinfo.pipe_handle, info.pipeinfo.pipe_peerhandle)
    }

    public func isElectron(appPath: String) -> Bool {
        if let v = electronCache.withLock({ $0[appPath] }) { return v }
        let v = FileManager.default.fileExists(atPath: appPath + "/Contents/Frameworks/Electron Framework.framework")
        electronCache.withLock { $0[appPath] = v }
        return v
    }
}
