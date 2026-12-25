import Foundation
import os
import PulseCore

/// T138: the whole-SSD view's reading side. `volume` reads the volumes' own sizes (instant); `measure` walks the data
/// volume once, on the owner's press, and only reads: it opens no file, only folders, and never one `SSDRules.closed`
/// or `SSDRules.cloud` names. Swift, not Rust: the walk is system calls (38.7 s of system time against 1.1 s of user
/// time on one thread, 2026-12-15), which no language makes shorter; eight threads did (110 s -> 50 s for 4.6 million
/// files), and getattrlistbulk did not (50.3 s).
public enum SSDProbe {
    static var log: Logger { Logger(subsystem: ThisApp.bundleID, category: "disk") }

    /// The startup SSD's container, free space and the data and VM volumes' used sizes; nil when a volume cannot be read.
    public static func volume() -> SSDVolume? {
        // statfs gives every APFS volume the container's blocks: each read 863 GB used here, the VM volume too, so swap
        // showed 863 GB and macOS 0 (2026-12-15). A volume's own use is ATTR_VOL_SPACEUSED, what df prints.
        var s = statfs()
        guard statfs(SSDRules.dataRoot, &s) == 0, let data = spaceUsed(SSDRules.dataRoot) else { return nil }
        let b = UInt64(s.f_bsize)
        let free = UInt64(s.f_bavail) * b
        // Free for important use counts what macOS would purge.
        let important = SystemProbe.importantFree((try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage) ?? 0
        return SSDVolume(capacity: UInt64(s.f_blocks) * b, free: free, dataUsed: data,
                         swapUsed: spaceUsed("/System/Volumes/VM") ?? 0, purgeable: important > free ? important - free : nil)
    }

    /// One APFS volume's own used bytes (`ATTR_VOL_SPACEUSED`); nil when it cannot be read.
    static func spaceUsed(_ path: String) -> UInt64? {
        var al = attrlist()
        al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        al.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        var buf = [UInt8](repeating: 0, count: 64)
        let r = buf.withUnsafeMutableBytes { getattrlist(path, &al, $0.baseAddress, $0.count, 0) }
        guard r == 0 else { return nil }
        // The reply: its own length (UInt32), then the space used (off_t).
        return buf.withUnsafeBytes { UInt64(bitPattern: $0.loadUnaligned(fromByteOffset: 4, as: Int64.self)) }
    }

    /// Whether Steinra has Full Disk Access: macOS's own privacy database opens only with it. Opening it never asks the
    /// owner anything; nil when the answer is not readable (the file missing).
    public static func fullDiskAccess() -> Bool? {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return errno == EPERM || errno == EACCES ? false : nil
    }

    /// The home's folders a program may read only after macOS has asked him.
    static let guardedFolders = ["Desktop", "Documents", "Downloads"]  // not words: folders' names on disk

    /// The home's folders macOS lets Steinra open although Full Disk Access is off (`SSDRules.closedFolders`). Asked this way macOS answers
    /// without a question to the owner; the call is private, as the sensors' are, and where it is missing no folder counts as open.
    public static func grantedFolders(preflight: (String) -> Int32? = askTCC) -> Set<String> {
        Set(guardedFolders.filter { preflight("kTCCServiceSystemPolicy\($0)Folder") == 0 })
    }

    /// `TCCAccessPreflight`: 0 allowed, 1 refused, 2 never asked.
    public static func askTCC(_ service: String) -> Int32? {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
        guard let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY), let symbol = dlsym(framework, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: Preflight.self)(service as CFString, nil)
    }

    /// The opening of System Settings › Privacy & Security › Full Disk Access.
    public static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// Walks the data volume with `width` threads and counts each file's allocated size toward its row (`SSDRules.row`);
    /// a hard-linked file counts once, and what clones share counts once (T301). Stays on the data volume (simulator runtimes and other mounted images are their
    /// own volumes). `progress` gets the files counted so far, from any thread, about once a second.
    /// - granted: `grantedFolders`.
    /// `root`: the volume's folder; tests pass a made-up tree, whose paths then read as the data volume's.
    public static func measure(home: String = NSHomeDirectory(), fullDiskAccess: Bool, granted: Set<String> = [], width: Int = 8,
                               root: String = SSDRules.dataRoot,
                               progress: @escaping @Sendable (Int) -> Void = { _ in }) -> SSDMeasure {
        let start = Date()
        var rs = stat()
        guard lstat(root, &rs) == 0 else { return SSDMeasure(bytes: [:]) }
        let walk = Walk(root: root, dev: rs.st_dev, home: home, closed: SSDRules.closed(home: home, fullDiskAccess: fullDiskAccess, granted: granted),
                        cloud: SSDRules.cloud(home: home),
                        decisions: SSDRules.decisionFolders(home: home), progress: progress)
        walk.queue = [("/", .system(.otherSystem))]
        let group = DispatchGroup()
        for _ in 0..<max(1, width) {
            group.enter()
            Thread { walk.work(); group.leave() }.start()
        }
        group.wait()
        let m = SSDMeasure(bytes: walk.bytes, needsAccess: walk.needsAccess, partly: walk.partly.subtracting(walk.needsAccess),
                           files: walk.files, seconds: Date().timeIntervalSince(start))
        log.notice("""
            whole SSD: \(m.files) files, \(m.bytes.values.reduce(0, +)) bytes, \(m.needsAccess.count) closed, \
            \(m.partly.count) partly unread, access \(fullDiskAccess), \(m.seconds, format: .fixed(precision: 1)) s
            """)
        return m
    }

    /// A smaller file is not asked what it shares: 3 of 4 million files, and little of the space.
    static let cloneFloor: UInt64 = 64 << 10

    /// What a file holds alone, and the number of its clone family; nil where the volume does not say (T301): the frozen copies of a game looked like 59 GB and held 13,
    /// so 84 GB that only macOS opens read "Not attributed: 6.1 GB" (2026-12-25). A clone that was changed
    /// since has a number of its own (measured): what it still shares counts again, and what no folder shows is at least what is said.
    /// - folder: an open one. The file itself is not opened.
    static func cloneShare(_ folder: Int32, _ name: String) -> (alone: UInt64, family: UInt64)? {
        var al = attrlist()
        al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        al.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID)
        return withUnsafeTemporaryAllocation(byteCount: 32, alignment: 8) { buf in
            guard getattrlistat(folder, name, &al, buf.baseAddress!, buf.count, UInt(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0,
                  buf.loadUnaligned(as: UInt32.self) >= 20 else { return nil }
            // The reply: its own length (UInt32), then the two in the order of their bits.
            return (UInt64(max(0, buf.loadUnaligned(fromByteOffset: 4, as: Int64.self))), buf.loadUnaligned(fromByteOffset: 12, as: UInt64.self))
        }
    }

    /// One walk's shared state: a queue of folders (data-volume paths) with their rows, and the totals.
    private final class Walk: @unchecked Sendable {
        let root: String, dev: dev_t, home: String, closed: Set<String>, cloud: Set<String>, decisions: Set<String>
        let progress: @Sendable (Int) -> Void
        let lock = NSCondition()
        var queue: [(String, SSDRow)] = []
        var busy = 0
        var bytes: [SSDRow: UInt64] = [:]
        var needsAccess: Set<SSDRow> = []
        var partly: Set<SSDRow> = []
        var files = 0
        var linked: Set<ino_t> = []
        /// What of each clone family has been counted, by the number APFS gives the family.
        var cloned: [UInt64: UInt64] = [:]
        var reported = Date()

        init(root: String, dev: dev_t, home: String, closed: Set<String>, cloud: Set<String>, decisions: Set<String>,
             progress: @escaping @Sendable (Int) -> Void) {
            self.root = root; self.dev = dev; self.home = home; self.closed = closed; self.cloud = cloud; self.decisions = decisions
            self.progress = progress
        }

        func work() {
            while true {
                lock.lock()
                while queue.isEmpty && busy > 0 { lock.wait() }
                guard let (path, row) = queue.popLast() else { lock.broadcast(); lock.unlock(); return }
                busy += 1
                lock.unlock()
                let found = list(path, row: row)
                lock.lock()
                busy -= 1
                queue.append(contentsOf: found.folders)
                for (r, b) in found.bytes { bytes[r, default: 0] += b }
                needsAccess.formUnion(found.closed)
                if found.unread { partly.insert(row) }
                files += found.files
                for (r, ino, b) in found.links where linked.insert(ino).inserted { bytes[r, default: 0] += b }
                for (r, family, b) in found.clones where b > cloned[family, default: 0] {
                    bytes[r, default: 0] += b - cloned[family, default: 0]
                    cloned[family] = b
                }
                let now = Date()
                let report = now.timeIntervalSince(reported) >= 1
                if report { reported = now }
                let count = files
                lock.broadcast()
                lock.unlock()
                if report { progress(count) }
            }
        }

        private struct Found {
            var folders: [(String, SSDRow)] = []
            var bytes: [SSDRow: UInt64] = [:]
            var links: [(SSDRow, ino_t, UInt64)] = []
            /// What a file shares with its clones, by family.
            var clones: [(SSDRow, UInt64, UInt64)] = []
            var closed: Set<SSDRow> = []
            var files = 0
            var unread = false
        }

        /// One folder's entries: files counted, folders handed back. Opens the folder, never a file.
        private func list(_ path: String, row: SSDRow) -> Found {
            var f = Found()
            let full = root + (path == "/" ? "" : path)
            guard let dir = opendir(full) else { f.unread = true; return f }
            defer { closedir(dir) }
            let fd = dirfd(dir)
            let decide = decisions.contains(path)
            while let e = readdir(dir) {
                let name = withUnsafeBytes(of: e.pointee.d_name) { raw in
                    String(decoding: raw.prefix(Int(e.pointee.d_namlen)), as: UTF8.self)
                }
                if name == "." || name == ".." { continue }
                var st = stat()
                guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { f.unread = true; continue }
                guard st.st_dev == dev else { continue }
                let child = path == "/" ? "/" + name : path + "/" + name
                let r = decide ? SSDRules.row(of: child, parent: row, home: home) : row
                if (st.st_mode & S_IFMT) == S_IFDIR {
                    if closed.contains(child) { f.closed.insert(r); continue }
                    if cloud.contains(child) { continue }
                    f.bytes[r, default: 0] += UInt64(st.st_blocks) * 512
                    f.folders.append((child, r))
                } else {
                    f.files += 1
                    let size = UInt64(st.st_blocks) * 512
                    let isFile = (st.st_mode & S_IFMT) == S_IFREG
                    if isFile, st.st_nlink > 1 { f.links.append((r, st.st_ino, size)); continue }
                    var own = size
                    if isFile, size >= SSDProbe.cloneFloor, let (alone, family) = SSDProbe.cloneShare(fd, name), alone < size {
                        own = alone
                        f.clones.append((r, family, size - alone))
                    }
                    f.bytes[r, default: 0] += own
                }
            }
            return f
        }
    }
}
