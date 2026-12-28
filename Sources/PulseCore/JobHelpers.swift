import Foundation

/// What macOS's own helpers hold for a job (T338): its video decoder is one of launchd's children, on nobody's account. Twice on the morning of 2026-12-27 a job known for 4.3 GB
/// took 7 more there, was let in beside three editors, and 3 GB went to the SSD within a minute; a film's render had held 10.6 there (T271).
public enum JobHelpers {
    /// Less is what any program's helper holds: not worth asking macOS for whom it works.
    static let least: UInt64 = 100 << 20

    /// The bytes held by helpers, by the process they work for. - worksFor: whom macOS names for one; itself, or nil where it says nothing.
    public static func bytes(_ rows: [ProcessRow], worksFor: (Int32) -> Int32?) -> [Int32: UInt64] {
        rows.reduce(into: [:]) { sum, r in
            guard r.ppid == 1, r.footprint >= least, r.path.hasPrefix("/System/"), r.path.contains(".xpc/"), let client = worksFor(r.pid), client != r.pid, client > 1 else { return }
            sum[client, default: 0] += r.footprint
        }
    }

    /// What these processes hold, their helpers' part with it.
    static func held(_ tree: [ProcessRow], _ helpers: [Int32: UInt64]) -> UInt64 { tree.reduce(0) { $0 + $1.footprint + (helpers[$1.pid] ?? 0) } }
}
