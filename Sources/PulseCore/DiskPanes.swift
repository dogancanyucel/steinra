import Foundation

/// What the right side of Clean up disk shows (T139, two columns after the owner's Gemini mock B, 2026-12-15): the whole
/// SSD (T138), every ticked row from all categories, or one category's rows. One shape for both machines' categories
/// (T180: the Windows page is the Mac's two columns).
public enum DiskPaneOf<Category: Hashable & Sendable>: Hashable, Sendable {
    case wholeSSD, selected
    case category(Category)
}

public typealias DiskPane = DiskPaneOf<DiskCategory>
public typealias WinDiskPane = DiskPaneOf<WinDiskCategory>

/// A category the left column lists: its fixed order is `allCases`, and Your folders shows only once it holds something.
public protocol DiskSideCategory: Hashable, Sendable, CaseIterable where AllCases == [Self] {
    var isOwnFolders: Bool { get }
}

/// A category's scan result as the left column needs it.
public protocol DiskSideGroup {
    /// nil when its size is not known whole (an unread category, a row with no size).
    var bytes: UInt64? { get }
    /// Whether it holds a row or a note, so Your folders shows.
    var holdsSomething: Bool { get }
}

extension DiskCategory: DiskSideCategory { public var isOwnFolders: Bool { self == .ownFolders } }
extension WinDiskCategory: DiskSideCategory { public var isOwnFolders: Bool { self == .ownFolders } }
extension DiskGroup: DiskSideGroup { public var holdsSomething: Bool { !items.isEmpty || note != nil } }
extension WinDiskGroup: DiskSideGroup { public var holdsSomething: Bool { !items.isEmpty || note != nil } }

public typealias DiskSideRules = DiskSide<DiskCategory, DiskGroup>
public typealias WinDiskSideRules = DiskSide<WinDiskCategory, WinDiskGroup>

/// The left column's order and bars, the same on both machines. Pure, so each page only draws it.
public enum DiskSide<Category: DiskSideCategory, Group: DiskSideGroup> {
    /// The categories the left column lists. Before a scan and while one runs: the fixed order, so a row never moves under
    /// the pointer as sizes arrive. After it: largest first, so the space is found at the top; an unread size (a
    /// snapshot, a private Trash) goes below every known one and ties keep the fixed order. Your folders shows only once
    /// it holds a folder or says why it holds none (T137: Add folder... sits in the page header).
    public static func order(_ groups: [Category: Group], scanning: Bool) -> [Category] {
        let shown = Category.allCases.filter { c in
            guard c.isOwnFolders else { return true }
            return groups[c]?.holdsSomething ?? false
        }
        guard !scanning, !groups.isEmpty else { return shown }
        let rank = Dictionary(uniqueKeysWithValues: Category.allCases.enumerated().map { ($1, $0) })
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
    public static func fraction(_ c: Category, _ groups: [Category: Group]) -> Double? {
        guard let b = groups[c]?.bytes else { return nil }
        let top = groups.values.compactMap(\.bytes).max() ?? 0
        return top == 0 ? 0 : Double(b) / Double(top)
    }

    /// Where a full scan lands: from the whole SSD to what the scan ticked, so Scan ends on what Clean up would remove,
    /// or, with nothing ticked, on the largest category; a pane the owner picked himself stays.
    public static func paneAfterScan(_ current: DiskPaneOf<Category>, tickedAny: Bool, listed: [Category]) -> DiskPaneOf<Category> {
        guard current == .wholeSSD else { return current }
        if tickedAny { return .selected }
        return listed.first.map { .category($0) } ?? .wholeSSD
    }

    /// A pane with nothing left to show falls back to the whole SSD: a category that left the list (Your folders
    /// emptied), or Selected once the last tick is gone (Selected is listed only while something is ticked, so the page
    /// needs no sentence for an empty one).
    public static func pane(_ current: DiskPaneOf<Category>, listed: [Category], tickedAny: Bool) -> DiskPaneOf<Category> {
        switch current {
        case .category(let c) where !listed.contains(c): .wholeSSD
        case .selected where !tickedAny: .wholeSSD
        default: current
        }
    }
}
