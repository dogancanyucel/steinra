import Foundation

/// Which of Steinra's lists of paused and slowed processes could not be written, and when they are tried again (`AskAgain`): with the disk full for a moment a job paused then
/// stood on no list until something else changed, for hours, and a crash left it frozen for good (the laptop's T223; T242).
public struct UnsavedLists: Sendable, Equatable {
    private var names: Set<String> = []
    private var again = AskAgain()
    public init() {}

    public mutating func note(_ name: String, isSaved: Bool) {
        if isSaved { names.remove(name) } else { names.insert(name) }
        if names.isEmpty { again = AskAgain() }
    }

    /// The ones to write now, asked once at each look.
    public mutating func due(_ now: Date) -> Set<String> {
        guard !names.isEmpty, again.isDue(now) else { return [] }
        again.tried(now)
        return names
    }
}
