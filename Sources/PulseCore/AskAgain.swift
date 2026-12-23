import Foundation

/// When something that failed is tried again: at every look for the first half minute or so, then once a minute, after an hour of that once an hour. A list whose
/// rights were broken for good was asked every two seconds for as long as Steinra ran (T223).
public struct AskAgain: Sendable, Equatable {
    private var tries = 0
    private var last: Date?
    public init() {}

    public func isDue(_ now: Date) -> Bool {
        guard let last, tries >= 30 else { return true }
        return !last.isWithin(tries < 90 ? 60 : 3600, of: now)
    }

    public mutating func tried(_ now: Date) {
        tries += 1
        last = now
    }
}
