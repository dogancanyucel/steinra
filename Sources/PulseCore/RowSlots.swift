import Foundation

/// A place of its own for each row of a list that changes while he looks at it (T229). A drawn button is found again by a number; by the row's place in the
/// list, a job that ended or began between the press and the release, or while the button had the keyboard, moved a Stop to its neighbour (T160, T166, T218).
/// A row keeps its place for as long as it is shown and for `rest` after, then another may have it: no button is made anew for each job of the day.
public struct RowSlots<Key: Hashable & Sendable>: Sendable {
    /// How long a place stays empty after its row went: longer than any press lasts.
    public static var rest: TimeInterval { 60 }

    /// Places there are; a row past them has none, and so no button.
    public let capacity: Int
    private var places: [Key: Int] = [:]
    /// Since when a row that has a place is no longer shown.
    private var gone: [Key: Date] = [:]
    private var next = 0

    public init(capacity: Int) { self.capacity = capacity }

    /// The places of the rows shown now.
    public mutating func take(_ shown: [Key], now: Date) -> [Key: Int] {
        let rows = Set(shown)
        for key in places.keys { gone[key] = rows.contains(key) ? nil : gone[key] ?? now }
        var out: [Key: Int] = [:]
        for key in shown where out[key] == nil { out[key] = place(of: key, now: now) }
        return out
    }

    /// The places of the rows shown now, and the row a press at each reaches.
    public mutating func take<Row>(_ rows: [Row], by key: (Row) -> Key, now: Date) -> (places: [Key: Int], rows: [Int: Row]) {
        let places = take(rows.map(key), now: now)
        return (places, Dictionary(rows.compactMap { row in places[key(row)].map { ($0, row) } }, uniquingKeysWith: { a, _ in a }))
    }

    private mutating func place(of key: Key, now: Date) -> Int? {
        if let known = places[key] { return known }
        // With a clock set back it waits longer, and with none free the row has no button: either beats a press that reaches another row.
        let oldest = gone.min { ($0.value, places[$0.key] ?? 0) < ($1.value, places[$1.key] ?? 0) }
        if let oldest, now.timeIntervalSince(oldest.value) >= Self.rest {
            let free = places.removeValue(forKey: oldest.key)
            gone[oldest.key] = nil
            places[key] = free
            return free
        }
        guard next < capacity else { return nil }
        defer { next += 1 }
        places[key] = next
        return next
    }
}
