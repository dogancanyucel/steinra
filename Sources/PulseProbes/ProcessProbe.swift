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
    ///   counts would otherwise grow. For those who read whose work a process is, so a build tool's daemon stands under the build it works for (`BuildDaemons`).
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
            let path = (hasBSD ? memo.path(pid: pid, started: Self.started(bsd), name: Self.name(bsd)) { askPath(pid) } : askPath(pid))
                // Its program's file is gone, as after an update of Steinra: the kernel still has the name. Without it a `steinra run`
                // from before stood on My jobs as the job "pid 4711", and paused there it froze its own grant (T205).
                ?? Self.program(pid) ?? "pid \(pid)"
            let ticks = ok ? info.ri_user_time + info.ri_system_time : 0, reaped = ok ? info.ri_child_user_time + info.ri_child_system_time : 0
            var row = ProcessRow(pid: pid, path: path, uid: hasBSD ? bsd.pbi_uid : short?.pbsi_uid ?? 0, footprint: ok ? info.ri_phys_footprint : 0,
                                   ppid: hasBSD ? Int32(bitPattern: bsd.pbi_ppid) : Int32(bitPattern: short?.pbsi_ppid ?? 0),
                                   cpuNanos: ticks * Self.timebase.numer / Self.timebase.denom,
                                   started: hasBSD ? Self.started(bsd) : nil, isStopped: hasBSD && bsd.pbi_status == UInt32(SSTOP),
                                   pgid: hasBSD ? Int32(bitPattern: bsd.pbi_pgid) : 0)
            row.reapedNanos = reaped * Self.timebase.numer / Self.timebase.denom
            if ok { row.written = info.ri_diskio_byteswritten }
            rows.append(row)
        }
        memo.endRead()
        paths.withLock { $0 = memo }
        return includeUnreadable ? BuildDaemons.lend(rows, myUID: getuid(), tool: Self.buildTool, links: Self.links) : rows
    }

    /// Which build tool's daemon a `java` program is; the same all its life, so it is asked once.
    private static func buildTool(_ key: JobKey) -> String? {
        if let known = buildTools.withLock({ $0[key] }) { return known.isEmpty ? nil : known }
        guard let words = arguments(key.pid) else { return nil }
        let tool = BuildHelpers.tool(arguments: words) ?? ""
        buildTools.withLock { if $0.count > 256 { $0 = [:] }; $0[key] = tool }
        return tool.isEmpty ? nil : tool
    }
    private static let buildTools = Mutex<[JobKey: String]>([:])

    /// The connections a program of his holds open now, by their ports alone; empty when it has none, or macOS does not say.
    static func links(_ pid: Int32) -> Set<BuildDaemons.Link> {
        var out = Set<BuildDaemons.Link>()
        for file in openFiles(pid) where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let wanted = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, wanted) == wanted, info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == Int32(TSI_S_ESTABLISHED) else { continue }
            out.insert(.init(own: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport), other: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_fport)))
        }
        return out
    }

    /// The files, pipes and connections a process has open; none when macOS does not say.
    private static func openFiles(_ pid: Int32) -> ArraySlice<proc_fdinfo> {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 32)
        let read = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * MemoryLayout<proc_fdinfo>.stride))
        return files.prefix(max(0, Int(read)) / MemoryLayout<proc_fdinfo>.stride)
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

    /// What a process runs: its executable's path, or its name alone once that file is gone. macOS gives no path then
    /// (measured 2026-12-22), and a `steinra run` may wait on while an update takes the copy it was started from away.
    static func program(_ pid: Int32) -> String? {
        if let path = path(pid) { return path }
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
    }

    static func started(_ bsd: proc_bsdinfo) -> Date {
        Date(timeIntervalSince1970: Double(bsd.pbi_start_tvsec) + Double(bsd.pbi_start_tvusec) / 1e6)
    }

    /// For whom macOS says a helper of its own works: the browser's process a video decoder decodes for (`JobHelpers`, T338). A private call, as the sensors': gone, nothing is said and
    /// a job counts as before.
    public static func worksFor(_ pid: Int32) -> Int32? { responsible.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil } }
    private static let responsible: (@convention(c) (Int32) -> Int32)? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: (@convention(c) (Int32) -> Int32).self) }

    /// Whether the process stands still now (Ctrl-Z, a pause): asked of the kernel, not of the last list, which may be hours old.
    public static func isStopped(_ pid: Int32) -> Bool { bsd(pid)?.pbi_status == UInt32(SSTOP) }

    /// Whether the process a key names still runs: its pid is there with the same start, not a newer process that took
    /// the pid. The one check for the gate, My jobs' buttons and MCP's cancel_job.
    public static func alive(_ key: JobKey) -> Bool { started(key.pid).map { JobKey(pid: key.pid, started: $0) == key } ?? false }

    /// `alive`, for one who may not be allowed to look (T354). In Claude Code's sandbox macOS shows a command no program but its own: Steinra read as gone, was "opened" three times over, and the
    /// job was refused. What is there and hidden answers a signal of nothing with "not permitted", what is gone with "no such process".
    public static func mayRun(_ key: JobKey) -> Bool {
        if let started = started(key.pid) { return JobKey(pid: key.pid, started: started) == key }
        return isHidden(key.pid)
    }
    static func isHidden(_ pid: Int32, signal: (Int32) -> Int32 = { kill($0, 0) == 0 ? 0 : errno }) -> Bool { pid > 0 && signal(pid) == EPERM }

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
    public static func arguments(_ pid: Int32) -> [String]? { strings(pid)?.arguments }

    /// What a process says itself of who started it (`StartedBy`); nil when macOS does not show its environment. The chat's ids alone are taken out of
    /// that, and kept while Steinra runs: a process has the same one all its life. 0.15 ms each (2026-12-23), a few jobs a read.
    public static func startedBy(_ key: JobKey) -> StartedBy? {
        if let known = said.withLock({ $0[key] }) { return known }
        // Hidden now is not hidden for good: a shell becomes the program it runs (`exec`).
        guard let read = strings(key.pid).flatMap({ StartedBy(environment: $0.environment()) }) else { return nil }
        said.withLock { if $0.count > 256 { $0 = [:] }; $0[key] = read }
        return read
    }
    private static let said = Mutex<[JobKey: StartedBy]>([:])

    /// What a process was started with. - environment: read from the same bytes, only when it is asked for.
    private static func strings(_ pid: Int32) -> (arguments: [String], environment: () -> [String])? {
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
        guard args.count == argc else { return nil }
        let end = i, bytes = buffer, count = size
        return (args, {
            var out: [String] = [], i = end
            // A program that names itself leaves its arguments' room empty behind them.
            while i < count, bytes[i] == 0 { i += 1 }
            while i < count, bytes[i] != 0 {
                let start = i
                while i < count, bytes[i] != 0 { i += 1 }
                out.append(String(decoding: bytes[start..<i], as: UTF8.self))
                i += 1
            }
            return out
        })
    }

    /// What one process has used of the processor by now; nil when it is gone, or not his.
    public static func cpuNanos(_ pid: Int32) -> UInt64? {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } } == 0
        return ok ? (info.ri_user_time + info.ri_system_time) * timebase.numer / timebase.denom : nil
    }

    /// Whether a program of his has a file open in one of these folders; nil when macOS gives no list of programs. Told by the files themselves, so also of a program
    /// whose arguments nobody can read: the 8,600 open files of 836 programs take 11 to 30 ms (T252).
    public static func hasOpenFile(under folders: [String]) -> Bool? {
        let within = folders.map { DiskProbe.realPath($0) + "/" }
        return eachOpenFile { _, path in within.contains(where: path.hasPrefix) }
    }

    /// What this user's programs work with below a folder: each file they have open there, the folder each works in and the program file it runs from, with the
    /// program's name (T256); nil when the list of programs cannot be read. Paths are written under `base` as it was given.
    public static func used(below base: String) -> [(program: String, path: String)]? {
        let real = DiskProbe.realPath(base) + "/"
        var found: [(pid: Int32, path: String)] = []
        guard eachOpenFile({ pid, path in if path.hasPrefix(real) { found.append((pid, path)) }; return false }) != nil, let pids = ownPIDs() else { return nil }
        for pid in pids { found += [cwd(pid), path(pid)].compactMap { $0 }.filter { $0.hasPrefix(real) }.map { (pid, $0) } }
        return found.map { (path($0.pid).map(DiskRules.processName) ?? "pid \($0.pid)", base + "/" + $0.path.dropFirst(real.count)) }
    }

    /// This user's processes; nil when macOS gives no list.
    private static func ownPIDs() -> [Int32]? {
        let room = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard room > 0 else { return nil }
        var pids = [Int32](repeating: 0, count: Int(room) / MemoryLayout<Int32>.size + 64)
        let listed = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard listed > 0 else { return nil }
        return pids.prefix(Int(listed) / MemoryLayout<Int32>.size).filter { $0 > 0 }
    }

    /// Every file this user's processes have open, until `isEnough` says so: whether it did; nil when macOS gives no list of them.
    private static func eachOpenFile(_ isEnough: (Int32, String) -> Bool) -> Bool? {
        guard let pids = ownPIDs() else { return nil }
        for pid in pids {
            for file in openFiles(pid) where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                let wanted = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, wanted) == wanted else { continue }
                let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if isEnough(pid, path) { return true }
            }
        }
        return false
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

    /// Whether a process's input is a terminal (Terminal's, tmux's): someone types into it. False when it cannot be read.
    public static func atTerminal(_ pid: Int32) -> Bool {
        var info = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, 0, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return false }
        return withUnsafeBytes(of: info.pvip.vip_path) { $0.starts(with: "/dev/tty".utf8) }
    }

    /// Whether a process stands in front of its terminal and that gives it every key as it is pressed, not whole lines: somebody talks to it (an agent, an
    /// editor, a prompt that waits for y). Told by the terminal's own settings, asked by its name as `stty -f` asks: nothing is read from it (T236).
    public static func readsKeys(_ pid: Int32) -> Bool {
        guard let own = bsd(pid), own.e_tpgid > 0, own.e_tpgid == own.pbi_pgid, let name = terminalName(own.e_tdev) else { return false }
        let terminal = open(name, O_RDONLY | O_NOCTTY | O_NONBLOCK)
        guard terminal >= 0 else { return false }
        defer { close(terminal) }
        var settings = termios()
        return tcgetattr(terminal, &settings) == 0 && settings.c_lflag & tcflag_t(ICANON) == 0
    }

    /// "/dev/ttys003". macOS goes through all of /dev for it, 0.9 ms (2026-12-23), and a terminal keeps its name: asked once each.
    private static func terminalName(_ device: UInt32) -> String? {
        if let known = terminals.withLock({ $0[device] }) { return known }
        var name = [CChar](repeating: 0, count: 64)
        guard devname_r(dev_t(bitPattern: device), S_IFCHR, &name, Int32(name.count)) != nil else { return nil }
        let path = "/dev/" + String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        terminals.withLock { $0[device] = path }
        return path
    }
    private static let terminals = Mutex<[UInt32: String]>([:])

    public func isElectron(appPath: String) -> Bool {
        if let v = electronCache.withLock({ $0[appPath] }) { return v }
        let v = FileManager.default.fileExists(atPath: appPath + "/Contents/Frameworks/Electron Framework.framework")
        electronCache.withLock { $0[appPath] = v }
        return v
    }
}
