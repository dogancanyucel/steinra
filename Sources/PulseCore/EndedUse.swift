import Foundation

/// The processor time no two reads of the list tell: of programs that came and went between them, and of those still there that began since. A build's compilers live a second or
/// two, so `make -j8` read as idle in My jobs, to the gate and to the conductor while it filled the Mac (T281, the laptop's 69bc339b). macOS adds a program's whole time to the
/// one that started it, once that has waited for it (`ProcessRow.reapedNanos`).
public enum EndedUse {
    /// By process, in nanoseconds, since the read before.
    /// - before: that read's rows, taken at `then`. What a program had used by then was counted while it ran: it is taken off the nearest process above it that still runs, where
    ///   its time has gone.
    public static func since(_ before: [ProcessRow], at then: Date, now rows: [ProcessRow]) -> [Int32: UInt64] {
        guard !before.isEmpty else { return [:] }
        let was = Dictionary(before.map { (JobKey($0), $0) }, uniquingKeysWith: { a, _ in a }), byPID = Dictionary(before.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let living = Set(rows.map(JobKey.init))
        var counted: [Int32: UInt64] = [:]
        // A daemon lent to a build is launchd's own: its time goes there, and with it that of what it had started.
        for r in before where !living.contains(JobKey(r)) && !r.isLent {
            var above = byPID[r.ppid]
            for _ in 0..<ActiveWork.depth {  // bounded, like every walk up the tree
                guard let a = above, !living.contains(JobKey(a)) else { break }
                above = a.isLent ? nil : byPID[a.ppid]
            }
            if let a = above, living.contains(JobKey(a)) { counted[a.pid, default: 0] += r.cpuNanos + r.reapedNanos }
        }
        var out: [Int32: UInt64] = [:]
        for r in rows {
            if let last = was[JobKey(r)] {
                let had = last.reapedNanos + (counted[r.pid] ?? 0)
                if r.reapedNanos > had { out[r.pid] = r.reapedNanos - had }
            } else if let started = r.started, started > then, r.cpuNanos + r.reapedNanos > 0 {
                out[r.pid] = r.cpuNanos + r.reapedNanos
            }
        }
        return out
    }
}
