import Foundation
import PulseCore
import WinSDK

/// How much the Recycle Bin of a drive still takes. Each drive's bin has a limit, and past it Windows deletes the oldest things in it for good, asks nobody and answers that all went
/// well: of fourteen files of 10 MB put into a bin of 102 MB with this app's own call the first four were gone (T329, measured on a disk of its own, 2026-12-26), while the page
/// said that what goes there can be put back. One thing bigger than the whole bin is another case: Windows asks before it deletes that one for good, and takes nothing else along.
public enum BinRoom {
    /// What is left when `need` more bytes do not fit beside what the bin holds; nil when they do, or when they are more than the whole bin, where Windows asks by itself.
    static func left(need: UInt64, held: UInt64, limit: UInt64) -> UInt64? {
        let room = limit > held ? limit - held : 0
        return need > room && need <= limit ? room : nil
    }

    /// Windows' own limit where it wrote none down: a tenth of the drive's first 40 GB and a twentieth of the rest (26,415 MB of the laptop's 487,345, where Windows wrote 26,418; 102 of 1,023).
    static func usualLimit(drive bytes: UInt64) -> UInt64 {
        let first: UInt64 = 40 << 30
        return min(bytes, first) / 10 + (bytes > first ? (bytes - first) / 20 : 0)
    }

    /// The bin's limit of the drive with this root ("C:\"): the user's setting (Recycle Bin, Properties), else what Windows takes. nil when the drive does not answer.
    static func limit(root: String) -> UInt64? {
        var name = [WCHAR](repeating: 0, count: 64)
        if withWide(root, { GetVolumeNameForVolumeMountPointW($0, &name, DWORD(name.count)) }) {
            let volume = String(decoding: name.prefix { $0 != 0 }, as: UTF16.self)
            if let open = volume.firstIndex(of: "{"), let close = volume.firstIndex(of: "}") {
                let key = "Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\BitBucket\\Volume\\" + volume[open...close]  // not words: a registry key
                var megabytes: DWORD = 0, size = DWORD(MemoryLayout<DWORD>.size)
                let status = withWide(key) { k in withWide("MaxCapacity") { RegGetValueW(HKEY_CURRENT_USER, k, $0, DWORD(RRF_RT_REG_DWORD), nil, &megabytes, &size) } }  // not words: a registry value
                if status == ERROR_SUCCESS, megabytes > 0 { return UInt64(megabytes) << 20 }
            }
        }
        var total = ULARGE_INTEGER()
        guard withWide(root, { GetDiskFreeSpaceExW($0, nil, &total, nil) }) else { return nil }
        return usualLimit(drive: total.QuadPart)
    }

    /// What the bin of one drive holds now, by Windows' count.
    static func held(root: String) -> UInt64? {
        var info = SHQUERYRBINFO()
        info.cbSize = DWORD(MemoryLayout<SHQUERYRBINFO>.size)
        guard withWide(root, { SHQueryRecycleBinW($0, &info) }) == S_OK else { return nil }
        return UInt64(max(0, info.i64Size))
    }

    static func root(of path: String) -> String? {
        var buffer = [WCHAR](repeating: 0, count: 300)
        guard withWide(path, { GetVolumePathNameW($0, &buffer, DWORD(buffer.count)) }) else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
    }

    /// What each bin held at its last reading, with what this app has put there since. Asked for each of Temp's 300 files anew, a bin of 1,250 things would take half a minute (117 ms each).
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: (held: UInt64, at: Date)] = [:]
    static let keeps: TimeInterval = 2

    /// The bin was emptied, or something else was done to it that the count does not know.
    static func forget() { lock.withLock { known = [:] } }

    /// Runs `move`, which puts `path` into the bin, only when it fits there; what goes is counted. Where the bin cannot be asked, Windows' own question before a thing is deleted
    /// for good stands alone, as before.
    static func put(_ path: String, limit readLimit: (String) -> UInt64? = { limit(root: $0) }, held readHeld: (String) -> UInt64? = { held(root: $0) }, now: Date = Date(),
                    _ move: () -> Refusal?) -> Refusal? {
        guard let root = root(of: path), let limit = readLimit(root) else { return move() }
        let kept = lock.withLock { known[root] }
        let fresh = kept.flatMap { now.timeIntervalSince($0.at) < keeps && now >= $0.at ? $0 : nil }
        guard let held = fresh?.held ?? readHeld(root) else { return move() }
        let isFolder = withWide(path) { GetFileAttributesW($0) } & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
        // By what the files say they are, never less than Windows counts: a compressed one takes less room in the bin.
        let need = DiskFolders.measure(path, isFolder: isFolder).bytes
        if let room = left(need: need, held: held, limit: limit) { return .recycleBinFull(room: room) }
        let why = move()
        // What did not go whole, and what Windows asked about, is not known to lie there or not: the bin is asked anew.
        lock.withLock { known[root] = why == nil && need <= limit ? (held + need, fresh?.at ?? now) : nil }
        return why
    }

    /// For the question before a clean-up: what is left when all that is ticked does not fit, drive by drive; the smallest where several are short. nil when everything fits.
    /// One thing bigger than its whole bin is left out: Windows asks about that one by itself. - emptied: the bin goes first, by his tick.
    public static func short(_ things: [(path: String, bytes: UInt64)], emptied: Bool) -> UInt64? {
        var drives: [String: [UInt64]] = [:]
        for thing in things { if let root = root(of: thing.path) { drives[root, default: []].append(thing.bytes) } }
        return drives.compactMap { root, sizes -> UInt64? in
            guard let limit = limit(root: root), let held = emptied ? 0 : held(root: root) else { return nil }
            return short(sizes, held: held, limit: limit)
        }.min()
    }

    static func short(_ sizes: [UInt64], held: UInt64, limit: UInt64) -> UInt64? {
        let room = limit > held ? limit - held : 0
        return sizes.filter { $0 <= limit }.reduce(0, +) > room ? room : nil
    }
}
