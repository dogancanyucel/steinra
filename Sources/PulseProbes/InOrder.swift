import Foundation
import Synchronization

/// Runs background jobs one after another, in the order they were asked for. Two saves of the same file started on
/// their own tasks may land in any order, and the older value can end up on disk: My jobs saved its paused list that
/// way, so after a crash the file could miss the last job paused and leave it frozen (change scan, 2026-11-14).
@MainActor public final class InOrder {
    private var last: Task<Void, Never>?

    public init() {}

    public func run(_ work: @escaping @Sendable () async -> Void) {
        let previous = last
        last = Task.detached(priority: .utility) {
            await previous?.value
            await work()
        }
    }

    /// Waits until everything asked for so far has run.
    public func drain() async { await last?.value }
}

/// The last save wins: once `last` has run, a save still queued does nothing. At quit the queue is not waited for, and a
/// save asked for earlier could land on the final list and leave a paused job on no list (2026-12-20).
public final class LastSave: Sendable {
    private let closed = Mutex(false)
    public init() {}

    public func save(_ work: () -> Void) { closed.withLock { if !$0 { work() } } }

    public func last(_ work: () -> Void) {
        closed.withLock {
            $0 = true
            work()
        }
    }
}
