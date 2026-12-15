import Foundation

/// What the right side of Clean up disk shows (T139, two columns after the owner's Gemini mock B, 2026-12-15): the whole
/// SSD (T138), every ticked row from all categories, or one category's rows.
public enum DiskPane: Hashable, Sendable {
    case wholeSSD, selected
    case category(DiskCategory)
}

/// The left column's order and bars. Pure, so the Windows page can share it.
public enum DiskSideRules {
    /// The categories the left column lists. Before a scan and while one runs: the fixed order, so a row never moves under
    /// the pointer as sizes arrive. After it: largest first, so the space is found at the top; an unread size (a
    /// snapshot, a private Trash) goes below every known one and ties keep the fixed order. Your folders shows only once
    /// it holds a folder or says why it holds none (T137: Add folder... sits in the page header).
    public static func order(_ groups: [DiskCategory: DiskGroup], scanning: Bool) -> [DiskCategory] {
        let shown = DiskCategory.allCases.filter { c in
            guard c == .ownFolders else { return true }
            guard let g = groups[c] else { return false }
            return !g.items.isEmpty || g.note != nil
        }
        guard !scanning, !groups.isEmpty else { return shown }
        let rank = Dictionary(uniqueKeysWithValues: DiskCategory.allCases.enumerated().map { ($1, $0) })
        return shown.sorted { a, b in
            let x = groups[a]?.bytes, y = groups[b]?.bytes
            switch (x, y) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return rank[a]! < rank[b]!
            }
        }
    }

    /// The bar under a category: its size against the largest listed, 0...1; nil when it has no known size, so an unread
    /// category draws no bar instead of an empty one that reads as "nothing here".
    public static func fraction(_ c: DiskCategory, _ groups: [DiskCategory: DiskGroup]) -> Double? {
        guard let b = groups[c]?.bytes else { return nil }
        let top = groups.values.compactMap(\.bytes).max() ?? 0
        return top == 0 ? 0 : Double(b) / Double(top)
    }

    /// Where a full scan lands: from the whole SSD to what the scan ticked, so Scan ends on what Clean up would remove,
    /// or, with nothing ticked, on the largest category; a pane the owner picked himself stays.
    public static func paneAfterScan(_ current: DiskPane, tickedAny: Bool, listed: [DiskCategory]) -> DiskPane {
        guard current == .wholeSSD else { return current }
        if tickedAny { return .selected }
        return listed.first.map { .category($0) } ?? .wholeSSD
    }

    /// A pane with nothing left to show falls back to the whole SSD: a category that left the list (Your folders
    /// emptied), or Selected once the last tick is gone (Selected is listed only while something is ticked, so the page
    /// needs no sentence for an empty one).
    public static func pane(_ current: DiskPane, listed: [DiskCategory], tickedAny: Bool) -> DiskPane {
        switch current {
        case .category(let c) where !listed.contains(c): .wholeSSD
        case .selected where !tickedAny: .wholeSSD
        default: current
        }
    }
}
