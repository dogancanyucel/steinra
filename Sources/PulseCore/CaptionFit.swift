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

    /// A row's usual height, and the least one: the 15 pt icon with air above and under it.
    public static let usualRow = 36.0, leastRow = 26.0
    /// Between two rows, and above and under them all.
    public static let rowGap = 4.0, top = 12.0, bottom = 10.0
    /// The version's line under the rows: 10 pt text and the 6 pt over it.
    static let version = 19.0

    /// The height the rail takes with `rows` rows of `row` points, the gap before the lower group and the version's line.
    public static func needed(rows: Int, row: Double) -> Double {
        top + bottom + version + Double(rows) * (row + rowGap) + rowGap
    }

    /// The height of a row in a rail `height` high: the usual one, or as much less as lets every row in. At the window's
    /// smallest, 580 pt, sixteen usual rows needed 685 and the last three were cut off with the version (T196).
    public static func row(height: Double, rows: Int) -> Double {
        guard height > 0, rows > 0, needed(rows: rows, row: usualRow) > height else { return usualRow }
        let room = (height - needed(rows: rows, row: 0)) / Double(rows)
        return max(leastRow, room.rounded(.down))
    }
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

/// A row of the Mac's count tiles (`StatTile`: a dot of the count's colour beside its caption, the value under them): equal widths 12 apart, and one height for the row, as tall as its tallest
/// caption needs.
public struct TileRow: Equatable, Sendable {
    public let tileWidth: Double
    /// The width a caption may take: the tile less its 14 pt side, the dot's 7 and the 6 after it, and 7 at its end: Tamil's one word for "paused" is 132 wide, 5 more than was left with 14 there.
    public var captionRoom: Double { tileWidth - Self.edge - Self.dot - 6 - 7 }
    public static let gap = 12.0, edge = 14.0, dot = 7.0
    /// The value's line, 24 pt bold, and the least between it and the caption.
    public static let value = 30.0, between = 6.0

    public init(count: Int, width: Double) {
        let n = Double(max(count, 1))
        tileWidth = (width - (n - 1) * Self.gap) / n
    }

    /// The row's height for its captions' heights (14 pt a line).
    public func height(captions: [Double]) -> Double { Self.edge + (captions.max() ?? 14) + Self.between + Self.value + Self.edge }
}

/// Windows Overview's "Why is it slow?" card: its caption 15 pt from the top, the sentence 4 under it, wrapped as the
/// Mac's card wraps, 15 under that, never shorter than the 70 pt one line takes (T152: the stuck reporter's sentence
/// ran on one line to "after the prog..." at 1040 px).
public enum CauseCard {
    public static let least = 70.0
    static let edge = 15.0
    /// One line of 14 pt semibold, as the card was laid out for it.
    static let line = 22.0

    public static func textTop(caption: Double) -> Double { edge + caption + 4 }

    public static func height(caption: Double, text: Double) -> Double {
        max(least, textTop(caption: caption) + max(text, line) + edge)
    }
}

/// The preview's game frame in its 300 pt panel (W4b: `--fit-check` drew the frame for the first time and found its
/// words cut in 85 of 106 languages - Malayalam's Pause all heavy jobs had 15 pt of room for 334, its job names -90).
/// All in points.
public enum GamerFit {
    /// A job line keeps its name at least this wide; Pause / Resume and Stop... take words only while they leave it.
    public static let nameLeast = 80.0
    /// Pause / Resume and Stop... as icons, when their words would not leave the name its room (the screen reader
    /// still says the words).
    public static let iconButton = 28.0
    /// The gap between the two buttons, and between them and the name.
    static let buttonGap = 6.0, nameGap = 12.0

    /// - pause, stop: each button's width with its words; row: the line's width.
    public static func jobWords(pause: Double, stop: Double, row: Double) -> Bool {
        pause + buttonGap + stop + nameGap + nameLeast <= row
    }

    /// The foot under the list. Top: the Pause all heavy jobs tick, its sentence beside Save choice, or (both too wide)
    /// the sentence wrapped over the whole width and Save choice under it, at the right. Under it: Tick all beside Quit
    /// ticked at 12 pt, down to 10 to stay beside it; else each on its own line, Quit ticked at 12 down to 10 over the
    /// whole width, wrapped at 11 when even 10 is too wide.
    public struct Foot: Equatable, Sendable {
        public var saveBelow: Bool
        /// The tick's line: 26 pt, or the wrapped sentence's height and 8.
        public var tickHeight: Double
        public var buttonsStacked: Bool
        /// Quit ticked's size; nil: wrapped at 11 pt.
        public var quitSize: Int32?
        public var quitHeight: Double

        static let lineGap = 6.0, saveHeight = 24.0, buttonHeight = 28.0
        public var tickRow: Double { tickHeight + (saveBelow ? 4 + Self.saveHeight : 0) }
        public var buttonsRow: Double { buttonsStacked ? Self.buttonHeight + Self.lineGap + quitHeight : Self.buttonHeight }
        /// The foot's height from the tick's top to the buttons' bottom.
        public var height: Double { tickRow + Self.lineGap + buttonsRow }
    }

    /// - width: the frame's inner width; pauseWords: the tick's sentence on one line (11 pt); pauseWrapped: its height
    ///   wrapped in `width` less the tick; save, tickAll: those buttons' widths with their words; quit: Quit ticked's
    ///   words at a size; quitWrapped: their height wrapped at 11 pt in `width` less 16.
    public static func foot(width: Double, pauseWords: Double, pauseWrapped: Double, save: Double, tickAll: Double,
                            quit: (Int32) -> Double, quitWrapped: Double) -> Foot {
        let saveBelow = 20 + pauseWords + 8 + save > width
        let tickHeight = saveBelow ? max(26, pauseWrapped + 8) : 26
        let beside = width - tickAll - 6
        if let size = ([12, 11, 10] as [Int32]).first(where: { quit($0) + 16 <= beside }) {
            return Foot(saveBelow: saveBelow, tickHeight: tickHeight, buttonsStacked: false, quitSize: size,
                        quitHeight: Foot.buttonHeight)
        }
        let size = ([12, 11, 10] as [Int32]).first { quit($0) + 16 <= width }
        return Foot(saveBelow: saveBelow, tickHeight: tickHeight, buttonsStacked: true, quitSize: size,
                    quitHeight: size == nil ? max(Foot.buttonHeight, quitWrapped + 10) : Foot.buttonHeight)
    }
}
