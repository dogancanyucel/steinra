import PulseCore

/// What the two "Memory by kind" cards, Overview's and History's, say of their own sum.
public enum MemoryWords {
    /// macOS counts what it compressed or moved to the disk at the size it had, so the kinds came to 37.6 GB on a 32 GB Mac beside
    /// "27.6 GB" in use, unexplained (T206). nil while the sum needs no word.
    public static func byKind(sum: UInt64, used: UInt64?) -> String? {
        guard let used, sum > used else { return nil }
        return t(.dashByKindNote)
    }
}
