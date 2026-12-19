import Foundation

/// Where a row's controls go, given their widths from the right (Windows My jobs, T173): beside the name while that
/// leaves the name at least `minimum`, else under it, right to left, a new line whenever the next one would pass the
/// row's left edge. At the 820 pt window minimum an arriving job's four controls left English's name 179 pt but overran
/// it in seven languages (Russian by 85 pt, Malayalam by 257), and left 68 of 105 under 120 pt (measured 2026-12-19).
public struct RowControls: Equatable, Sendable {
    /// Whether they sit beside the name.
    public let inline: Bool
    /// Each control's right edge and its line under the name (0 when inline), in the order given.
    public let places: [Place]
    /// What a Mac row (My jobs) keeps for its icon, name, tag and "CPU 101% · 4.4 GB · 43s" before its buttons go under
    /// them. At the 820 pt window English's idle buttons left 397 pt and cut the age or the project; Russian's left 325,
    /// with every row's memory cut, and an arriving job's under 270 (2026-12-19, T190). At the 1,040 pt the window opens
    /// with, idle buttons stay beside in every language.
    public static let macMinimum = 420.0

    /// Where the name and facts end on the right.
    public let textRight: Double
    /// Lines of controls under the name; 0 when inline.
    public var lines: Int { inline ? 0 : (places.map(\.line).max() ?? 0) + 1 }

    public struct Place: Equatable, Sendable {
        public let right: Double
        public let line: Int
    }

    /// - widths: each control's width, the rightmost first. - left, end: the row's text start and controls' right edge.
    public init(widths: [Double], left: Double, end: Double, minimum: Double, gap: Double = 8) {
        let beside = widths.reduce(0) { $0 + $1 + gap }
        inline = end - beside - left >= minimum
        var right = end, line = 0
        var places: [Place] = []
        for wide in widths {
            if !inline, right - wide < left, right < end { line += 1; right = end }
            places.append(Place(right: right, line: line))
            right -= wide + gap
        }
        self.places = places
        textRight = inline ? right : end
    }
}
