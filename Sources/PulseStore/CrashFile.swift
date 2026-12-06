import Foundation
import PulseCore

/// Windows' `crashes.json` (T86), read and written by one caller at a time (T113 part 9). Steinra's start reads the
/// event log on one thread and an opened Crashes page on another (`--page crashes` starts both at once): each read the
/// file, merged and saved, so a save made from a read taken before the page's seen-save put the dot back at the next
/// start. One update = one read of the file, the merge, the seen list and one save, under one lock; the event log is
/// read before it (about 110 ms), outside the lock. The Mac's `CrashProbe` is an actor, which gives it the same order.
public final class CrashFile: @unchecked Sendable {
    public let store: StoredJSON<Crashes.Log>
    private let lock = NSLock()

    public init(store: StoredJSON<Crashes.Log>) { self.store = store }

    /// The stored list with what the event log holds now (`found`; nil = the log could not be queried, the stored list
    /// stands and the page says so); `thenSeen` when the page shows it. The list returned is the one to show even when
    /// the save fails: a crash just found is listed, and the next read finds it again while Windows keeps its event.
    public func update(found: [Crashes.Record]?, thenSeen: Bool, now: Date = Date()) -> (log: Crashes.Log, readable: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let old = store.current()
        var log = found.map { Crashes.merge(old, found: $0, now: now) } ?? old
        if thenSeen { log = Crashes.markSeen(log) }
        // Unsaved, the dot comes back at the next start and goes at the next visit: nothing is lost.
        if log != old { try? store.save(log) }
        return (log, found != nil)
    }
}
