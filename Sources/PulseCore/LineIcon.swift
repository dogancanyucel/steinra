import Foundation

/// The rail's icons on Windows, drawn as lines (owner, 2026-11-22, his photo of the Mac's open rail: "the icons should be
/// the same too"). The Mac uses SF Symbols, whose licence allows them only on Apple's platforms, so Windows cannot ship
/// them; these are Steinra's own drawings of the same subjects (a gauge with a needle, a stethoscope, a line chart, a
/// bell with a badge, an hourglass, a bolt in a circle, a drive, three stacked squares, a power sign in a circle, a bin
/// in a square, two arrows chasing round a circle, a laptop, a gear, a heart, an arrow down in a circle, a ladybug) in the SF Symbols' medium line weight. Segoe
/// Fluent Icons, used before, has no stethoscope, hourglass or stacked squares and draws hairlines the Mac does not.
/// Pure geometry on a 24 x 24 grid, so it is tested here and painted by `Sources/PulseWin/Icons.swift`.
public enum LineIcon: CaseIterable, Sendable {
    case gauge, stethoscope, chart, bellBadge, hourglass, boltCircle, drive, stack, powerCircle, binSquare, arrowsCircle, laptop
    case exclamationOctagon
    case gear, heart, arrowDownCircle, ladybug

    /// The grid the points are written on.
    public static let grid = 24.0
    /// The line width on the grid: 1.9 of 24 is 1.4 px at the rail's 18 px, the SF Symbols' medium weight at 15 pt.
    public static let line = 1.9

    /// One line through `points` (a single point is a dot), `width` grid units thick, with round ends and joins.
    public struct Stroke: Equatable, Sendable {
        public var points: [Point]
        public var width: Double
    }

    public struct Point: Equatable, Sendable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    public var strokes: [Stroke] { Self.drawings[self] ?? [] }

    /// How much of the pixel whose centre is (x, y), in grid units, the icon covers: 0...1, anti-aliased over
    /// `pixel` grid units (the size of one screen pixel on the grid).
    public func coverage(x: Double, y: Double, pixel: Double) -> Double { Self.coverage(of: strokes, x: x, y: y, pixel: pixel) }

    static func coverage(of strokes: [Stroke], x: Double, y: Double, pixel: Double) -> Double {
        var nearest = Double.infinity
        for stroke in strokes {
            nearest = min(nearest, distance(x, y, to: stroke.points) - stroke.width / 2)
        }
        return min(max(0.5 - nearest / pixel, 0), 1)
    }

    /// The icon as an alpha mask `size` x `size` pixels, row by row: what the window paints, worked out once per size.
    public func mask(size: Int) -> [Float] { Self.mask(of: strokes, size: size) }

    /// `strokes` as a mask `size` x `size` pixels, row by row.
    static func mask(of strokes: [Stroke], size: Int) -> [Float] {
        guard size > 0 else { return [] }
        let pixel = grid / Double(size)
        var out = [Float](repeating: 0, count: size * size)
        for row in 0..<size {
            for column in 0..<size {
                out[row * size + column] = Float(coverage(of: strokes, x: (Double(column) + 0.5) * pixel, y: (Double(row) + 0.5) * pixel, pixel: pixel))
            }
        }
        return out
    }

    static func distance(_ x: Double, _ y: Double, to points: [Point]) -> Double {
        guard let first = points.first else { return .infinity }
        var best = ((x - first.x) * (x - first.x) + (y - first.y) * (y - first.y)).squareRoot()
        for (a, b) in zip(points, points.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            let t = min(max(((x - a.x) * dx + (y - a.y) * dy) / max(dx * dx + dy * dy, 1e-12), 0), 1)
            let px = a.x + t * dx - x, py = a.y + t * dy - y
            best = min(best, (px * px + py * py).squareRoot())
        }
        return best
    }

    // MARK: - The drawings

    static func line(_ points: [(Double, Double)], width: Double = line) -> Stroke {
        Stroke(points: points.map { Point($0.0, $0.1) }, width: width)
    }

    static func dot(_ x: Double, _ y: Double, diameter: Double) -> Stroke {
        Stroke(points: [Point(x, y)], width: diameter)
    }

    /// An arc from `from` to `to` degrees (0 = right, 90 = down: screen axes), as points every 6 degrees or less.
    static func arcPoints(_ cx: Double, _ cy: Double, _ r: Double, from: Double, to: Double) -> [(Double, Double)] {
        let steps = max(Int((abs(to - from) / 6).rounded(.up)), 1)
        return (0...steps).map { step in
            let degrees = (from + (to - from) * Double(step) / Double(steps)) * Double.pi / 180
            return (cx + r * cos(degrees), cy + r * sin(degrees))
        }
    }

    static func circle(_ cx: Double, _ cy: Double, _ r: Double) -> Stroke {
        line(arcPoints(cx, cy, r, from: 0, to: 360))
    }

    /// A rounded rectangle's outline, closed.
    static func roundedRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, width: Double = line) -> Stroke {
        var points: [(Double, Double)] = []
        points += arcPoints(x + w - r, y + r, r, from: -90, to: 0)
        points += arcPoints(x + w - r, y + h - r, r, from: 0, to: 90)
        points += arcPoints(x + r, y + h - r, r, from: 90, to: 180)
        points += arcPoints(x + r, y + r, r, from: 180, to: 270)
        points.append(points[0])
        return line(points, width: width)
    }

    private static let drawings: [LineIcon: [Stroke]] = [
        // gauge.with.dots.needle.67percent: a ring, dots along its upper left, the needle at two thirds.
        .gauge: [
            circle(12, 12, 9.5),
            dot(6.6, 13.2, diameter: 2.1), dot(7.6, 8.3, diameter: 2.1), dot(11.4, 5.9, diameter: 2.1),
            line([(12, 12.6), (16.2, 8.4)]),
            dot(12, 12.6, diameter: 3.4),
        ],
        // stethoscope: two ear tubes joined in a U, the tube down and round to the chest piece on the right.
        .stethoscope: [
            line([(6.5, 3), (5, 3)] + arcPoints(9, 9, 4, from: 180, to: 0) + [(13, 3), (11.5, 3)]),
            line([(9, 13), (9, 15.5)] + arcPoints(13.6, 15.5, 4.6, from: 180, to: 0) + [(18.2, 15.4)]),
            circle(18.2, 13, 2.4),
        ],
        // chart.xyaxis.line: two axes and a line rising to the right.
        .chart: [
            line([(3.5, 3), (3.5, 20.5), (21, 20.5)]),
            line([(7, 16), (10.5, 11), (14, 14), (19.5, 6.5)]),
        ],
        // bell.badge: a bell with its clapper, and a filled badge at the upper right.
        .bellBadge: [
            line([(4, 17.5), (20, 17.5)]),
            line([(5.6, 17.5), (6, 16), (6, 11)] + arcPoints(12, 11, 6, from: 180, to: 360) + [(18, 16), (18.4, 17.5)]),
            line(arcPoints(12, 19.2, 2.3, from: 0, to: 180)),
            line([(12, 3.4), (12, 5)]),
            dot(19.5, 4.5, diameter: 4.8),
        ],
        // hourglass: two bars and the glass narrowing to its waist.
        .hourglass: [
            line([(5.5, 3), (18.5, 3)]),
            line([(5.5, 21), (18.5, 21)]),
            line([(7.5, 3), (7.5, 6.5), (11, 11.2), (11, 12.8), (7.5, 17.5), (7.5, 21)]),
            line([(16.5, 3), (16.5, 6.5), (13, 11.2), (13, 12.8), (16.5, 17.5), (16.5, 21)]),
        ],
        // bolt.circle: a ring with a lightning bolt.
        .boltCircle: [
            circle(12, 12, 9.5),
            line([(13.2, 5.6), (8, 13), (11.6, 13), (10.8, 18.4), (16, 11), (12.4, 11), (13.2, 5.6)], width: 1.7),
        ],
        // internaldrive: a wide rounded box, a line across it, a light and a slot.
        .drive: [
            roundedRect(2.5, 6, 19, 12, 3),
            line([(2.8, 12.5), (21.2, 12.5)]),
            dot(17.5, 15.3, diameter: 2.2),
            line([(6, 15.3), (11, 15.3)]),
        ],
        // square.stack.3d.down.right: a square with two more behind it, down and to the right.
        .stack: [
            roundedRect(2.5, 2.5, 13, 13, 2.8),
            line([(18.5, 6)] + arcPoints(15.7, 15.7, 2.8, from: 0, to: 90) + [(6, 18.5)]),
            line([(21.5, 9)] + arcPoints(18.7, 18.7, 2.8, from: 0, to: 90) + [(9, 21.5)]),
        ],
        // power.circle: a ring with the power sign.
        .powerCircle: [
            circle(12, 12, 9.5),
            line([(12, 6), (12, 12)]),
            line(arcPoints(12, 12.6, 5, from: -55, to: 235)),
        ],
        // exclamationmark.octagon (Crashes, T86): an octagon standing on a flat side, an exclamation mark in it.
        .exclamationOctagon: [
            line([(8.1, 2.6), (15.9, 2.6), (21.4, 8.1), (21.4, 15.9), (15.9, 21.4), (8.1, 21.4), (2.6, 15.9), (2.6, 8.1), (8.1, 2.6)]),
            line([(12, 7), (12, 13.2)], width: 2.1),
            dot(12, 16.9, diameter: 2.5),
        ],
        // trash.square: a rounded square with a bin, its lid and handle.
        .binSquare: [
            roundedRect(2.5, 2.5, 19, 19, 4.5),
            line([(7, 8), (17, 8)]),
            line([(10, 8), (10, 6.3), (14, 6.3), (14, 8)], width: 1.6),
            line([(8.4, 8.2), (9.2, 17.3), (14.8, 17.3), (15.6, 8.2)]),
        ],
        // arrow.triangle.2.circlepath (Windows' own Update drivers & apps page): two arcs chasing round, each ending in
        // an arrowhead.
        .arrowsCircle: [
            line(arcPoints(12, 12, 8, from: 200, to: 340)),
            line([(20.7, 6), (19.5, 9.3), (16.5, 7.5)]),
            line(arcPoints(12, 12, 8, from: 20, to: 160)),
            line([(3.3, 18), (4.5, 14.7), (7.5, 16.5)]),
        ],
        // laptopcomputer (Windows' own Laptop page): a rounded screen over a wide base with a notch.
        .laptop: [
            roundedRect(4.5, 5, 15, 10.5, 2),
            line([(2, 18.5), (22, 18.5)]),
            line([(10, 18.5), (10.6, 17.4), (13.4, 17.4), (14, 18.5)], width: 1.4),
        ],
        // gearshape: eight rounded teeth and the hole in the middle.
        .gear: [
            line((0...240).map { step in
                let a = Double(step) / 240 * 2 * Double.pi
                let r = 8.0 + 1.6 * tanh(2.6 * cos(8 * a)) / tanh(2.6)
                return (12 + r * cos(a), 12 + r * sin(a))
            }),
            circle(12, 12, 3),
        ],
        // heart: the classic curve.
        .heart: [
            line((0...120).map { step in
                let a = Double(step) / 120 * 2 * Double.pi
                let x = 16 * pow(sin(a), 3)
                let y = 13 * cos(a) - 5 * cos(2 * a) - 2 * cos(3 * a) - cos(4 * a)
                return (12 + x * 0.56, 11.2 - y * 0.56)
            }),
        ],
        // arrow.down.circle: a ring with an arrow pointing down.
        .arrowDownCircle: [
            circle(12, 12, 9.5),
            line([(12, 6.5), (12, 17)]),
            line([(7.8, 12.8), (12, 17), (16.2, 12.8)]),
        ],
        // ladybug: an oval body under a round head, the wings' line, spots, antennae and legs.
        .ladybug: [
            line(arcPoints(12, 14.3, 6.3, from: -90, to: 270).map { ($0.0, 14.3 + ($0.1 - 14.3) * 1.08) }),
            line(arcPoints(12, 8.3, 3, from: 180, to: 360)),
            line([(12, 8.3), (12, 21)]),
            line([(10, 5.8), (8, 3.2)], width: 1.6), line([(14, 5.8), (16, 3.2)], width: 1.6),
            dot(9.2, 12.3, diameter: 2.2), dot(14.8, 12.3, diameter: 2.2), dot(9.2, 16.8, diameter: 2.2), dot(14.8, 16.8, diameter: 2.2),
            line([(5.8, 12), (3, 11)], width: 1.6), line([(18.2, 12), (21, 11)], width: 1.6),
            line([(5.8, 16.6), (3, 17.6)], width: 1.6), line([(18.2, 16.6), (21, 17.6)], width: 1.6),
        ],
    ]
}
