import Foundation

/// Lists whose loss leaves the owner's jobs stopped or slowed (Windows' held.json, slowed.json): a file a start could
/// not read is never overwritten (W9, 2026-12-20). The read is asked again while another program holds the file; still
/// held, the file is left as it is and remembered: each save first reads it again, hands a list that now reads to
/// `late` (the caller wakes what it names) and only then writes; while it is still held the save writes nothing, so
/// the next start reads it as any crash's list. A file that reads but does not decode is moved to `<name>.bad`, as on
/// the Mac (`StoredJSON.current`): waiting cannot mend it.
public final class UnreadLists: @unchecked Sendable {
    private let lock = NSLock()
    private var unread: Set<URL> = []

    public init() {}

    /// Whether a start could not read this file and no save has read it since.
    public func holds(_ url: URL) -> Bool { lock.withLock { unread.contains(url) } }

    /// What the file holds, or its `fresh` when it is missing, held or broken.
    /// Held or broken is decided by the one read that failed (T202, G8-3): asked again, a file let go in between read
    /// as broken, and a good held.json went to `.bad` - the processes a dead Steinra paused were never woken.
    /// One asked again later and read is unread no more: whoever asked holds what it says.
    public func current<V>(_ file: StoredJSON<V>, tries: Int, wait: TimeInterval) -> V {
        let read = file.read(tries: tries, wait: wait)
        if case .unreadable = read {
            lock.withLock { _ = unread.insert(file.url) }
            return file.fresh
        }
        lock.withLock { _ = unread.remove(file.url) }
        switch read {
        case .missing, .unreadable: return file.fresh
        case .data(let data):
            if let v = file.decoded(data) { return v }
            file.setAside()
            return file.fresh
        }
    }

    /// Throws without writing while a file left unread is still held, so its list is never replaced.
    public func save<V>(_ value: V, to file: StoredJSON<V>, late: (V) -> Void) throws {
        if lock.withLock({ unread.contains(file.url) }) {
            switch file.read() {
            case .data(let data):
                if let old = file.decoded(data) { late(old) } else { file.setAside() }
            case .missing: break
            case .unreadable:
                throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: file.url.path])
            }
            lock.withLock { _ = unread.remove(file.url) }
        }
        try file.save(value)
    }
}
