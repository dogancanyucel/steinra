import Foundation

/// How the Windows main window's small tracked capital captions (the Mac's `Eyebrow`) take the width they have. The
/// Mac's SwiftUI `Text` wraps; GDI drew them on one line with no end, so at the 820 pt minimum Russian's battery card
/// title ran into its link and My jobs' tile labels ran into the next tile (T185, measured by `--fit-check`).
public enum CaptionFit: Equatable, Sendable {
    /// Tracked on one line, as the Mac draws it.
    case tracked
    /// One line without the tracking: the letters' spacing goes before the words do.
    case plain
    /// Wrapped at word breaks, as SwiftUI wraps.
    case wrapped

    /// - tracked, plain: the caption's width with and without its tracking; room: the width it may take.
    public static func choose(tracked: Double, plain: Double, room: Double) -> CaptionFit {
        tracked <= room ? .tracked : plain <= room ? .plain : .wrapped
    }
}

/// The Mac's `minimumScaleFactor` for one line that must stay one line (a value, a page's title): the largest size
/// from `size` down to `smallest`, a point a step, at which `fits` says the words fit; `smallest` when none does. At
/// 820 pt Tamil's Updates title needed 0.62 of its 26 pt, Georgian's "11,6 გიგაბაიტი" 0.7 of a tile's 22 pt (T185).
public enum FontFit {
    public static func size(_ size: Int32, smallest: Int32, fits: (Int32) -> Bool) -> Int32 {
        var size = size
        while size > smallest, !fits(size) { size -= 1 }
        return max(size, smallest)
    }

    /// The Mac's `minimumScaleFactor(0.7)`: 22 pt goes down to 16.
    public static func smallest(of size: Int32, scale: Double = 0.7) -> Int32 { Int32((Double(size) * scale).rounded(.up)) }

    /// A reading with its ASCII digits made 8s: as wide as that reading's shape draws, so a card laid out by it keeps
    /// its height while the number changes (5,100 to 5,700 rpm).
    public static func widestDigits(_ words: String) -> String {
        String(words.map { $0.isASCII && $0.isNumber ? "8" : $0 })
    }
}

/// The Mac sidebar's open width: 220 pt, or as wide as its longest title needs. Its titles stay on one line, and at 220
/// the closed edge cut one in 53 of 106 languages (Bulgarian's Uninstall apps 208 of 144 pt, Hmong's Health 230;
/// measured 2026-12-19, T190).
public enum RailFit {
    public static let usual = 220.0
    /// Beside a title: the rail's and the row's padding, the 24 pt icon, and the row's 12 pt gap after the icon and after
    /// the title (before its spacer: left out, the open rail was 12 pt short and its icons jumped, 2026-12-20).
    public static let beside = 16.0 + 24 + 24 + 12 + 12
    /// - widest: the widest title as the rail draws it.
    public static func open(widest: Double) -> Double { max(usual, (widest + beside).rounded(.up)) }
}

/// A row of pills sharing a width: equal while every pill's words fit an equal share, else each as wide as its words
/// need and the rest shared out evenly, so a long word takes room a short one leaves (Russian's "Сбалансированный" in
/// the preview's mode row needs 140 pt beside Тихий's 52, where three equal pills gave each 88, T185). Nil when the
/// words need more than the row: the caller tries a smaller size.
public enum PillRow {
    public static func widths(natural: [Double], total: Double, gap: Double) -> [Double]? {
        guard !natural.isEmpty else { return [] }
        let room = total - gap * Double(natural.count - 1), equal = room / Double(natural.count)
        if natural.allSatisfy({ $0 <= equal }) { return natural.map { _ in equal } }
        let spare = room - natural.reduce(0, +)
        guard spare >= 0 else { return nil }
        return natural.map { $0 + spare / Double(natural.count) }
    }
}

/// A row of the Mac's count tiles (a big value over its caption): equal widths 12 apart, and one height for the row,
/// as tall as its tallest caption needs - 46 pt above the caption, 14 under it.
public struct TileRow: Equatable, Sendable {
    public let tileWidth: Double
    /// The width a caption may take: the tile less its 14 pt sides.
    public var captionRoom: Double { tileWidth - 28 }
    public static let gap = 12.0
    public static let captionTop = 46.0

    public init(count: Int, width: Double) {
        let n = Double(max(count, 1))
        tileWidth = (width - (n - 1) * Self.gap) / n
    }

    /// The row's height for its captions' heights (14 pt a line).
    public func height(captions: [Double]) -> Double { Self.captionTop + (captions.max() ?? 14) + 14 }
}
