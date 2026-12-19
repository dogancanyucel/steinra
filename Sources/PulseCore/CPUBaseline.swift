import Foundation

/// The CPU times My jobs measures a row's CPU % against (T165). Two process reads can come milliseconds apart (the game
/// frame's read, then the strip's tick in the same refresh): against the read just before, Windows' ~15.6 ms CPU-time
/// ticks make a job read 0 % or several hundred %, and the hot-chip rule eases off by that number. So a read is measured
/// against the newest earlier read at least `minInterval` old. A pid whose start time changed is a new process, never
/// measured against the old one's time (a reused pid read as busy).
public struct CPUBaseline: Sendable {
    public static let minInterval: TimeInterval = 1

    private struct Read: Sendable {
        var at: Date
        var times: [Int32: (started: Date?, nanos: UInt64)]
    }
    /// Oldest first; a few seconds' worth.
    private var reads: [Read] = []

    public init() {}

    /// The earlier CPU times to measure `processes` against at `now`, and the seconds between; nil before a read old
    /// enough.
    public func base(for processes: [WinProcess], now: Date) -> (previous: [Int32: UInt64], interval: TimeInterval)? {
        guard let read = reads.last(where: { now.timeIntervalSince($0.at) >= Self.minInterval }) else { return nil }
        var previous: [Int32: UInt64] = [:]
        for p in processes {
            if let t = read.times[p.pid], t.started == p.started { previous[p.pid] = t.nanos }
        }
        return (previous, now.timeIntervalSince(read.at))
    }

    public mutating func add(_ processes: [WinProcess], at now: Date) {
        let times = Dictionary(processes.map { ($0.pid, (started: $0.started, nanos: $0.cpuNanos)) }, uniquingKeysWith: { a, _ in a })
        reads.append(Read(at: now, times: times))
        // Keep the newest read old enough to measure against, and everything after it.
        if let keep = reads.lastIndex(where: { now.timeIntervalSince($0.at) >= Self.minInterval }) {
            reads.removeFirst(keep)
        }
    }
}
