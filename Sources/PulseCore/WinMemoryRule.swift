/// Windows' memory warning (T51), here so the rule (PulseWinProbes' `WinWarnings`) and the sentences that name its line (PulseText) read one number. Windows has no
/// pressure level: memory is "critical" while available memory (free + standby cache) is under a share of RAM, and that share hangs on whether Windows squeezes what
/// programs hold and do not use (`WinCompression`). Both measured on the 16 GB laptop (PLAN.md "T51 memory rule on Windows", "T286 the line with compression on"):
/// - It does not: Windows empties its cache first and writes nothing to the page file down to ~8 %; below 7 % it pages out, then thrashes (60-100k pages read back a second).
/// - It does: a full laptop rests at 5 to 6.5 % available and nothing suffers. 10.9 GB of programs' memory were used at full speed, a job of 1.5 GB beside a program of 8
///   took as long as alone, and by the 7 % line that was red: no agent's job started, and a running one could be paused for it. Programs that use more than RAM holds do
///   thrash (a round through their memory takes 15 times as long and more), and then under 3 % was available in every second of four runs.
/// Hard faults alone are no sign: a file read held 7,000 a second for 100 s with 6 GB available.
public enum WinMemoryRule {
    /// Where Windows does not squeeze, or nobody can say.
    public static let availableFloor = 0.07
    /// Where it does.
    public static let squeezedFloor = 0.04
    /// The thrash left up to 470 MB available, an amount and not a share: on a PC with 8 GB, 4 % would lie inside it, and memory that thrashes would be red now and then only.
    public static let squeezedLeast: UInt64 = 640 << 20

    /// The share of RAM under which available memory is critical.
    public static func floor(compression: WinCompression?, total: UInt64) -> Double {
        guard compression == .on else { return availableFloor }
        return min(availableFloor, max(squeezedFloor, Double(squeezedLeast) / Double(total)))
    }

    /// How long available memory must be under the line without a break, in seconds, before memory is red. A program that takes much at once leaves less for some five seconds,
    /// until Windows has made room; and a laptop whose 9 GB were all in use rested at 642 to 655 MB, its line at 645: red for one look and calm for the next.
    public static let lasts: Double = 10

    /// How long memory must not have been red before a small job starts in a full one (`Gate.startsInFull`), in seconds: one whose start strained it would be followed by the next.
    public static let calm: Double = 60

    /// As the sentences say it.
    public static func percent(_ floor: Double) -> Int { Int((floor * 100).rounded()) }

    /// Whether a reading asks anew if Windows squeezes: the first does, and later ones only where the two lines say different things, a minute after the last look, which
    /// walks the list of processes (a few milliseconds).
    /// - after: the seconds since that look; nil before the first.
    public static func looksAgain(after seconds: Double?, free: UInt64, total: UInt64) -> Bool {
        guard let seconds else { return true }
        return seconds >= 60 && Double(free) < availableFloor * Double(total)
    }

    /// How long available memory has been under the line, reading by reading.
    public struct Spell: Sendable, Equatable {
        /// Two readings further apart than this had a sleep of the PC between them (they come every 2 s, and strained memory holds Steinra up too).
        static let gap: Double = 60
        private var since: Double?, last: Double?
        public init() {}

        /// The seconds so far: 0 at the first reading under it, nil over it.
        /// - at: seconds on a clock that only goes forward.
        public mutating func take(_ short: Bool, at now: Double) -> Double? {
            guard short else { (since, last) = (nil, nil); return nil }
            if let last, now - last > Self.gap { since = nil }
            let began = since ?? now
            (since, last) = (began, now)
            return now - began
        }
    }
}
