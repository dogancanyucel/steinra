import Foundation

/// A read that asks macOS about other programs, waited for a while only (T346). One such question can hang: on 2026-12-28 the gate's look stood for 4 min at 03:09 and for 19 s at 10:04 while it
/// read the process list, and every waiting job with it; beside 200 busy programs the same read took a tenth of a second, so it was no want of the processor. Nothing can break off
/// a question to the kernel: whoever asked goes on without the answer, and until it is there no second one is asked, or each look would leave a thread behind.
@MainActor public final class PatientRead {
    /// A read that has passed its limit and is not back: since when it runs.
    public private(set) var hangsSince: Date?
    private var runs = 0, isOut = false
    /// Told once a read has passed its limit, and once it is back, with the seconds it took.
    private let hangs: () -> Void, back: (TimeInterval) -> Void

    public init(hangs: @escaping () -> Void = {}, back: @escaping (TimeInterval) -> Void = { _ in }) { self.hangs = hangs; self.back = back }

    /// - Returns: what `work` read; nil when it is not back within `limit`, and at once while an earlier one still hangs.
    public func run<T: Sendable>(within limit: Duration, _ work: @escaping @MainActor () async -> T) async -> T? {
        guard !isOut else { return nil }
        let began = Date()
        (isOut, runs) = (true, runs + 1)
        let run = runs, answer = Answer<T>()
        return await withCheckedContinuation { waiter in
            answer.waiter = waiter
            let limitPassed = Task {
                // A clock that stands while the Mac sleeps: a read it fell asleep over is no read that hangs.
                guard (try? await Task.sleep(for: limit, clock: .suspending)) != nil, isOut, runs == run else { return }
                hangsSince = began
                hangs()
                answer.give(nil)
            }
            Task {
                let read = await work()
                limitPassed.cancel()
                isOut = false
                if hangsSince != nil { hangsSince = nil; back(Date().timeIntervalSince(began)) }
                answer.give(read)
            }
        }
    }

    /// The first of the two answers is the one given.
    @MainActor private final class Answer<T: Sendable> {
        var waiter: CheckedContinuation<T?, Never>?
        func give(_ value: T?) { waiter?.resume(returning: value); waiter = nil }
    }
}
