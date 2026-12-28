import Foundation

/// The graphics card's own memory, for the gate (T357). On 2026-12-28 at 05:13 two jobs that stood side by side wanted more of it than the laptop's card has, and Windows ended in a
/// blue screen (0x116, "insufficient resources"): one game's two windows and the desktop held 2.1 of its 4 GB, another game took up to 3.4 beside them where Windows had 2.8 to give it.
/// Free memory and a GPU at 24 % had let it start; neither says how full the card is. It is no loss of time either: on the full card a picture took 52 to 201 ms instead of 15, so two
/// jobs that do not fit there together end sooner one after the other.
public struct CardMemory: Codable, Sendable, Equatable {
    public var total: UInt64
    /// What nobody holds now.
    public var free: UInt64
    public init(total: UInt64, free: UInt64) { self.total = total; self.free = free }

    /// Whoever holds less is not on the card: a console, a program's one plain window.
    public static let least: UInt64 = 128 << 20

    /// What a running job of the gate's holds of it.
    public struct Use: Sendable, Equatable {
        /// - now: at this look. - most: so far. - expected: what it comes to by the earlier runs; nil where nobody knows.
        public var now: UInt64, most: UInt64, expected: UInt64?
        public init(now: UInt64, most: UInt64, expected: UInt64? = nil) { self.now = now; self.most = most; self.expected = expected }
        public var comesTo: UInt64 { max(now, most, expected ?? 0) }
        /// Kept for it as long as it runs, unlike memory (`Gate.growsFor`): a suite opens its windows at any time, the game of that morning its second one after minutes.
        public var stillTakes: UInt64 { comesTo - now }
    }

    /// What a job is counted with here.
    /// - asked: with `--gpu`. Of such a one nobody has seen yet, the latest of its project's say how much, for a project draws with one engine; else it is the whole card, for the unknown is
    ///   no room (`GateWait`): with half of it the two jobs of that morning would have stood side by side again on the first day, when nothing was measured. It costs a project one wait.
    ///   One asked without it is known to take some once a run of it was seen to.
    public static func need(_ past: PastRuns.OnCard, asked: Bool, card: CardMemory) -> UInt64? { past.own ?? (asked ? past.project ?? card.total : nil) }
}

extension Gate {
    /// What the card lacks for this job beside the gate's others that are on it. nil where it has the room, on a machine whose GPU works in the one memory (every Mac), and where no
    /// other is on the card: nobody's end would make room there, and what the owner's own programs hold Windows moves out of the way.
    static func cardWait(_ r: GateRequest, running: [Running], reading: GateReading) -> GateWait? {
        guard let card = reading.card, let need = r.needCard, need >= CardMemory.least else { return nil }
        let others = beside(r, running).compactMap(\.card)
        guard others.contains(where: { $0.comesTo >= CardMemory.least }) else { return nil }
        // Each clamped to the card: a forged state's numbers must not end Steinra in a sum.
        let kept = others.reduce(UInt64(0)) { $0 + min($1.stillTakes, card.total) }
        let room = card.free > kept ? card.free - kept : 0
        return room < need ? .card(need: need, free: room) : nil
    }
}
