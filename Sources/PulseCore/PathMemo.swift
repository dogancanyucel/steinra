import Foundation

/// Each process's executable path from the read before, by pid, start and the kernel's short name, which the read has
/// anyway: a process changes its path only when it execs another program, and its name with it (`zsh -c "exec python …"`
/// keeps pid and start, T148: remembered as zsh, that job was never listed). A process younger than
/// `settles` is asked again: macOS's `/usr/bin/git` becomes Xcode's git, name and all, in its first moments. Asking macOS for every path took 2.2 of a process-list read's 5.5 ms (1,163 processes, T145b, 2026-12-19). A pid a newer
/// process took has another start, so it is asked again.
public struct PathMemo: Sendable {
    struct Entry: Sendable {
        var started: Date
        var name: UInt64
        var path: String
    }

    public static let settles: TimeInterval = 2
    private var known: [Int32: Entry] = [:]
    private var seen: [Int32: Entry] = [:]

    public init() {}

    /// The path the same process had at the last read; otherwise `read`'s answer, remembered unless nil (a process that
    /// ended mid-read, or one macOS will not name).
    public mutating func path(pid: Int32, started: Date, name: UInt64, now: Date = Date(), read: () -> String?) -> String? {
        if let e = known[pid], e.started == started, e.name == name {
            seen[pid] = e
            return e.path
        }
        guard let path = read() else { return nil }
        // Dated ahead of now (the clock was set back): asked each time rather than remembered wrong.
        if now.timeIntervalSince(started) >= Self.settles { seen[pid] = Entry(started: started, name: name, path: path) }
        return path
    }

    /// A process the read listed but did not name (the sampler's read skips root's processes): its path stays for the
    /// next read that names it. Forgotten, My jobs' read asked again for every root process after each sampler read.
    public mutating func keep(pid: Int32) {
        if let e = known[pid] { seen[pid] = e }
    }

    /// Ends a read: only the processes it listed are kept, so the memo never outgrows the process list.
    public mutating func endRead() {
        known = seen
        seen = [:]
        seen.reserveCapacity(known.count)
    }

    public var count: Int { known.count }
}
