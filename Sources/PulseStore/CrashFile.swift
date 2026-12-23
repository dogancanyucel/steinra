import Foundation
import PulseCore

/// `crashes.json` (Windows T86, Mac T81), read and written by one caller at a time (T113 part 9). Steinra's start reads the
/// event log on one thread and an opened Crashes page on another (`--page crashes` starts both at once): each read the
/// file, merged and saved, so a save made from a read taken before the page's seen-save put the dot back at the next
/// start. One update = one read of the file, the merge, the seen list and one save, under one lock; the event log is
/// read before it (about 110 ms), outside the lock. The Mac's `CrashProbe` goes through it too (T124): its two steps
/// (save, then read the file again for the seen list) showed a list without the crash just found when the save failed.
public final class CrashFile: @unchecked Sendable {
    public let store: StoredJSON<Crashes.Log>
    private let lock = NSLock()

    public init(store: StoredJSON<Crashes.Log>) { self.store = store }

    /// The stored list with what the event log holds now (`found`; nil = the log could not be queried, the stored list
    /// stands and the page says so); `thenSeen` when the page shows it. The list returned is the one to show even when
    /// the save fails: a crash just found is listed, and the next read finds it again while the system keeps its report.
    /// `added` counts the crashes new to the stored list; `saveError` is the failed save, for the caller's log.
    public func update(found: [Crashes.Record]?, thenSeen: Bool, now: Date = Date())
        -> (log: Crashes.Log, readable: Bool, added: Int, saveError: (any Error)?) {
        lock.lock()
        defer { lock.unlock() }
        // A held file is merged as empty and never saved over (T202, G8-4: the stored crashes the event log no longer
        // holds, and the seen marks, were lost).
        let stored = store.forUpdate()
        let old = stored ?? store.fresh
        var log = found.map { Crashes.merge(old, found: $0, now: now) } ?? old
        if thenSeen { log = Crashes.markSeen(log) }
        let added = Set(log.records.map(\.id)).subtracting(old.records.map(\.id)).count
        // Unsaved, the dot comes back at the next start and goes at the next visit: nothing is lost.
        var saveError: (any Error)?
        if log != old {
            if stored == nil {
                saveError = CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: store.url.path])
            } else {
                do { try store.save(log) } catch { saveError = error }
            }
        }
        return (log, found != nil, added, saveError)
    }
}
