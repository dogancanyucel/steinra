import Darwin
import Foundation
import PulseCore

/// Every process's memory footprint through libproc. Returns nothing inside the App Sandbox (measured 2026-11-12: 0 pids),
/// which is why RAM per app is a direct-distribution feature. Root-owned processes cannot be read without root; their
/// memory is reported as the remainder (`unreadable` in `Grouper.summarize`).
public final class ProcessProbe {
    /// Outer .app path → whether it bundles Electron. Bounded by the number of apps on the Mac, checked once each.
    private var electronCache: [String: Bool] = [:]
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
        for pid in pids.prefix(got) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            } == 0
            guard ok || includeUnreadable else { continue }  // root process: counted in the remainder
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let path = len > 0 ? String(decoding: pathBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : "pid \(pid)"
            var bsd = proc_bsdinfo()
            let hasBSD = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0
            let ticks = ok ? info.ri_user_time + info.ri_system_time : 0
            rows.append(ProcessRow(pid: pid, path: path, uid: hasBSD ? bsd.pbi_uid : 0, footprint: ok ? info.ri_phys_footprint : 0,
                                   ppid: hasBSD ? Int32(bitPattern: bsd.pbi_ppid) : 0,
                                   cpuNanos: ticks * Self.timebase.numer / Self.timebase.denom,
                                   started: hasBSD ? Self.started(bsd) : nil, isStopped: hasBSD && bsd.pbi_status == UInt32(SSTOP)))
        }
        return rows
    }

    static func started(_ bsd: proc_bsdinfo) -> Date {
        Date(timeIntervalSince1970: Double(bsd.pbi_start_tvsec) + Double(bsd.pbi_start_tvusec) / 1e6)
    }

    /// Whether the process a key names still runs: its pid is there with the same start, not a newer process that took
    /// the pid. The one check for the gate, My jobs' buttons and MCP's cancel_job.
    public static func alive(_ key: JobKey) -> Bool { started(key.pid).map { JobKey(pid: key.pid, started: $0) == key } ?? false }

    /// One process's start, read the same way as `read()` so a `JobKey` made from a row matches; nil when it is gone.
    public static func started(_ pid: Int32) -> Date? {
        var bsd = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return started(bsd)
    }

    /// The parent's pid, or nil when the process is gone (T95: a GPU user is traced up to the gate job it runs under).
    public static func parent(_ pid: Int32) -> Int32? {
        var bsd = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return Int32(bitPattern: bsd.pbi_ppid)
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

    public func isElectron(appPath: String) -> Bool {
        if let v = electronCache[appPath] { return v }
        let v = FileManager.default.fileExists(atPath: appPath + "/Contents/Frameworks/Electron Framework.framework")
        electronCache[appPath] = v
        return v
    }
}
