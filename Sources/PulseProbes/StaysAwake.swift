import Foundation
import PulseCore

/// Keeps macOS from putting Steinra to the back while agents' jobs run or wait (T354). App Nap takes an app whose window nobody sees down to the lowest priority there is, and Steinra's stood at 4 while
/// it shared out the memory of the whole Mac: beside 24 busy programs one process list took 6 s there and 41 ms as usual (2026-12-29), its looks hung for up to four minutes, and jobs were
/// told that no Steinra ran. With no job it naps as any app does.
@MainActor public final class StaysAwake {
    private var held: (any NSObjectProtocol)?
    private let begin: () -> any NSObjectProtocol, end: (any NSObjectProtocol) -> Void

    /// The Mac itself may still go to sleep when nobody uses it: that is his setting, not Steinra's.
    public init(begin: @escaping () -> any NSObjectProtocol = { ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Jobs of the agents run or wait") },  // not words: read in macOS's own lists
                end: @escaping (any NSObjectProtocol) -> Void = { ProcessInfo.processInfo.endActivity($0) }) { self.begin = begin; self.end = end }

    /// Whether a look left work: a job that runs, or one that waits for its turn. One set for a later time is none until then: it would keep Steinra awake all night.
    public nonisolated static func hasWork(_ state: GateState) -> Bool {
        !state.running.isEmpty || state.waiting.contains { if case .timed? = $0.wait { false } else { true } }
    }

    public func set(_ hasJobs: Bool) {
        if hasJobs { if held == nil { held = begin() } } else if let was = held { held = nil; end(was) }
    }
}
