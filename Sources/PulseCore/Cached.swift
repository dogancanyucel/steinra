import Foundation

/// A value read again only after `every` seconds (or the per-call override). Used for the costly or slow-changing reads.
public struct Cached<T> {
    public let every: TimeInterval
    private var stored: (time: Date, value: T)?
    public init(every: TimeInterval) { self.every = every }

    /// A reading from the future (the clock was set back since) is read again: kept, it stood until the clock caught up
    /// — battery, disk and temperatures frozen for as long as the clock went back.
    public mutating func value(_ now: Date, every override: TimeInterval? = nil, read: () -> T) -> T {
        if let s = stored, case let age = now.timeIntervalSince(s.time), age >= 0, age < (override ?? every) { return s.value }
        let v = read()
        stored = (now, v)
        return v
    }
}
