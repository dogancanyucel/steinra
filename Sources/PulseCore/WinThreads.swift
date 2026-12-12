import Foundation

/// What a process's threads say about a suspension (T124), from each thread's KTHREAD_STATE and KWAIT_REASON as the
/// system process list gives them.
public enum WinThreads {
    /// KTHREAD_STATE Waiting and KWAIT_REASON Suspended.
    public static let waiting: UInt32 = 5, suspended: UInt32 = 5
    /// Ready, Running, Standby, Transition, DeferredReady: a thread that runs or is about to - never one of a
    /// suspended process.
    static let runnable: Set<UInt32> = [1, 2, 3, 6, 7]

    /// - all: every thread waits suspended - paused by anyone (Resource Monitor, a debugger, Steinra), what a row shows.
    /// - held: some thread waits suspended and none can run. A thread already blocked in a long wait when its process
    ///   was suspended keeps its old wait reason (laptop 2026-12-12: a Git Bash root read 3 of 5 threads Suspended
    ///   while Steinra held it), so `all` alone took Steinra's own pause for someone else's wake-up and dropped it.
    public static func judge(_ threads: [(state: UInt32, reason: UInt32)]) -> (all: Bool, held: Bool) {
        let suspendedOnes = threads.filter { $0.state == waiting && $0.reason == suspended }.count
        let anyRunnable = threads.contains { runnable.contains($0.state) }
        return (!threads.isEmpty && suspendedOnes == threads.count, suspendedOnes > 0 && !anyRunnable)
    }
}
