import Foundation

/// A worker's answer on its way to the window's thread, the newest one only. Two reads may end in either order: the older one, landing last,
/// replaced the newer and was then dropped for its age, so neither was ever shown (History's groups, T202; the Crashes page, whose "Reading"
/// also held Steinra's own update back, T223).
public final class NewestInbox<Answer: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: (generation: Int, answer: Answer)?
    private var newest = Int.min

    public init() {}

    /// - generation: the read's number, larger for a later one.
    public func put(_ generation: Int, _ answer: Answer) {
        lock.withLock {
            guard generation >= newest else { return }
            newest = generation
            held = (generation, answer)
        }
    }

    public func take() -> (generation: Int, answer: Answer)? {
        lock.withLock { defer { held = nil }; return held }
    }
}
