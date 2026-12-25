/// Windows' memory warning (T51, T286), here so the rule (PulseWinProbes' `WinWarnings`) and the sentences that name its line (PulseText) read one number. Windows has no
/// pressure level. Memory is "critical" while it is full, less than 7 % of RAM available (free + standby cache), and strains: within the last ten seconds Windows read back
/// 5,000 pages a second or more from the disk, or came down to less than 150 MB. Measured on the 16 GB laptop (PLAN.md "T51 memory rule on Windows", "T286 the line with
/// compression on"):
/// - Down to ~8 % available Windows empties its cache first and writes nothing to the page file. Under it, how much is available says nothing of how memory fares: a program of
///   12.7 GB that used 1.5 of them ran as fast as ever at 225 to 483 MB available, and needed 160 times as long, at 72 to 205 MB, once it used them all.
/// - Neither sign alone. A file read held 7,000 pages a second for 100 s with 6 GB available; and memory that packs well strains in Windows' compressed store and hardly reads
///   the disk. Of the ten runs recorded on 2026-12-24 the five that were only full never showed either, and the five that strained did within five seconds.
public enum WinMemoryRule {
    public static let availableFloor = 0.07
    /// The seconds a strain is judged over.
    public static let span: Double = 10
    /// Pages of 4 KB read back a second, on the average of `span`. The most a memory that was only full read: 2,565.
    public static let strainPages: Double = 5_000
    /// Available at one reading within `span`. The least a memory that was only full had: 225 MB.
    public static let strainLeast: UInt64 = 150 << 20

    /// How long memory must not have been red before a small job starts in a full one (`Gate.startsInFull`), in seconds: one whose start strained it would be followed by the next.
    public static let calm: Double = 60

    /// Whether a reading asks anew if Windows squeezes: the first does, and later ones only while memory is full, a minute after the last look, which walks the list of processes
    /// (a few milliseconds).
    /// - after: the seconds since that look; nil before the first.
    public static func looksAgain(after seconds: Double?, free: UInt64, total: UInt64) -> Bool {
        guard let seconds else { return true }
        return seconds >= 60 && Double(free) < availableFloor * Double(total)
    }

    /// The readings of the last `span` seconds, by which a memory that strains is told from one that is only full.
    public struct Strain: Sendable, Equatable {
        private struct Look: Sendable, Equatable {
            /// The time its pages were counted over: since the reading before it.
            var from: Double, at: Double
            var available: UInt64, pages: Double?
        }
        private var looks: [Look] = [], last: Double?
        public init() {}

        /// One reading, and whether memory strains as of it; nil where Windows did not say what it reads back and nothing else shows it.
        /// - readBack: pages a second since the reading before. - at: seconds on a clock that only goes forward. Strained memory holds Steinra up too: a reading that comes late
        ///   counts for all the time since the one before it.
        public mutating func take(available: UInt64, readBack: Double?, at now: Double) -> Bool? {
            let from = last ?? now
            last = now
            looks = looks.filter { now - $0.at <= WinMemoryRule.span } + [Look(from: from, at: now, available: available, pages: readBack.map { $0 * (now - from) })]
            if looks.contains(where: { $0.available < WinMemoryRule.strainLeast }) { return true }
            let known = looks.filter { $0.pages != nil }
            guard !known.isEmpty else { return nil }
            let seconds = known.reduce(0) { $0 + $1.at - $1.from }
            // Two seconds of a program's start are no strain.
            return seconds >= 0.8 * WinMemoryRule.span && known.reduce(0) { $0 + ($1.pages ?? 0) } >= WinMemoryRule.strainPages * seconds
        }
    }
}
