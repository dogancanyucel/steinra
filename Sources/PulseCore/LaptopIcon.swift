import Foundation

/// The Laptop page's own icons (T87, the still the owner chose 2026-11-29): a fan, and one per card - a moon
/// for Silent, a balance for Balanced, a flame for Turbo, a leaf for Eco, a graphics card for Standard, a bolt for
/// Optimized; on the refresh rate row (T82 part 3) the leaf for 60 Hz, a screen with motion lines for the highest rate,
/// the bolt for Auto, each meaning what it means on the GPU row; on the keyboard light row a keyboard under none to
/// three rays of light. Steinra's own line drawings on LineIcon's 24 x 24 grid, apart from LineIcon because those are the rail's
/// (RailPageTests holds every LineIcon to a rail page).
public enum LaptopIcon: CaseIterable, Sendable {
    case fan, moon, balance, flame, leaf, graphicsCard, bolt, display, keyboardOff, keyboardLow, keyboardMedium, keyboardHigh

    /// The keyboard icon for a light level.
    public static func keyboard(_ level: LaptopKeyboard) -> LaptopIcon {
        [.keyboardOff, .keyboardLow, .keyboardMedium, .keyboardHigh][level.level]
    }

    /// A keyboard (body, two rows of keys, the space bar) with `rays` rays of light over it, the middle first.
    private static func keyboardWith(rays: Int) -> [LineIcon.Stroke] {
        let body: [LineIcon.Stroke] = [
            LineIcon.roundedRect(2.5, 11, 19, 10, 2),
            LineIcon.line([(6, 14.5), (7, 14.5)], width: 1.6), LineIcon.line([(10, 14.5), (11, 14.5)], width: 1.6),
            LineIcon.line([(14, 14.5), (15, 14.5)], width: 1.6), LineIcon.line([(17.5, 14.5), (18, 14.5)], width: 1.6),
            LineIcon.line([(8, 18), (16, 18)], width: 1.6),
        ]
        let all = [LineIcon.line([(12, 3), (12, 7.5)], width: 1.6),
                   LineIcon.line([(6, 4.5), (7.8, 8)], width: 1.6),
                   LineIcon.line([(18, 4.5), (16.2, 8)], width: 1.6)]
        return body + all.prefix(rays)
    }

    public var strokes: [LineIcon.Stroke] { Self.drawings[self] ?? [] }

    /// The icon as an alpha mask `size` x `size` pixels, row by row.
    public func mask(size: Int) -> [Float] { LineIcon.mask(of: strokes, size: size) }

    /// A quadratic curve's points, for the leaf's two sides.
    private static func curve(_ a: (Double, Double), _ control: (Double, Double), _ b: (Double, Double)) -> [(Double, Double)] {
        (0...16).map { step in
            let t = Double(step) / 16, u = 1 - t
            return (u * u * a.0 + 2 * u * t * control.0 + t * t * b.0, u * u * a.1 + 2 * u * t * control.1 + t * t * b.1)
        }
    }

    /// One fan blade: a thick line sweeping 40 degrees as it runs out from the hub, starting at `base` degrees.
    private static func blade(_ base: Double) -> LineIcon.Stroke {
        let points = (0...10).map { step -> (Double, Double) in
            let t = Double(step) / 10, r = 3.6 + 5.6 * t, a = (base + 40 * t) * Double.pi / 180
            return (12 + r * cos(a), 12 + r * sin(a))
        }
        return LineIcon.line(points, width: 3.4)
    }

    private static let drawings: [LaptopIcon: [LineIcon.Stroke]] = [
        // Four curved blades round a hub.
        .fan: [blade(0), blade(90), blade(180), blade(270), LineIcon.dot(12, 12, diameter: 5)],
        // moon: circle (12, 12) r 8.5 bitten by circle (16, 8) r 7; they cross at 9.9 and 260.1 degrees on the first,
        // 51.3 and 218.7 on the second.
        .moon: [LineIcon.line(LineIcon.arcPoints(12, 12, 8.5, from: 9.9, to: 260.1) + LineIcon.arcPoints(16, 8, 7, from: 218.7, to: 51.3))],
        // A balance: post, foot, beam and two pans.
        .balance: [
            LineIcon.line([(12, 4), (12, 20)]),
            LineIcon.line([(8, 20.5), (16, 20.5)]),
            LineIcon.line([(4.5, 7), (19.5, 7)]),
            LineIcon.line([(4.5, 7), (2.3, 13), (6.7, 13), (4.5, 7)], width: 1.5),
            LineIcon.line([(19.5, 7), (17.3, 13), (21.7, 13), (19.5, 7)], width: 1.5),
            LineIcon.line(LineIcon.arcPoints(4.5, 13, 2.2, from: 0, to: 180)),
            LineIcon.line(LineIcon.arcPoints(19.5, 13, 2.2, from: 0, to: 180)),
        ],
        // A flame: a round bottom rising to a tip, a small flame inside.
        .flame: [
            LineIcon.line([(12, 2.5), (14.2, 6), (16.8, 9.4)] + LineIcon.arcPoints(12, 15, 5.6, from: -30, to: 210) + [(7.2, 9.4), (9.8, 6), (12, 2.5)]),
            LineIcon.line([(12, 11.5)] + LineIcon.arcPoints(12, 16.6, 2.4, from: -40, to: 220) + [(12, 11.5)], width: 1.5),
        ],
        // A leaf: two curves meeting at its ends, the vein running out to the stem.
        .leaf: [
            LineIcon.line(curve((5, 19), (5, 5), (19, 5)) + curve((19, 5), (19, 19), (5, 19))),
            LineIcon.line([(3, 21), (14, 10)]),
        ],
        // A graphics card: a board with two fans.
        .graphicsCard: [
            LineIcon.roundedRect(2.5, 6.5, 19, 11, 2),
            LineIcon.circle(8.5, 12, 2.7),
            LineIcon.circle(15.5, 12, 2.7),
            LineIcon.line([(5, 17.5), (5, 20)]),
        ],
        // A lightning bolt.
        .bolt: [LineIcon.line([(13.5, 2.5), (5.5, 13.5), (11.5, 13.5), (10.5, 21.5), (18.5, 10.5), (12.5, 10.5), (13.5, 2.5)])],
        .keyboardOff: keyboardWith(rays: 0),
        .keyboardLow: keyboardWith(rays: 1),
        .keyboardMedium: keyboardWith(rays: 2),
        .keyboardHigh: keyboardWith(rays: 3),
        // A screen on its stand, three motion lines across it.
        .display: [
            LineIcon.roundedRect(2.5, 4, 19, 13, 2),
            LineIcon.line([(12, 17), (12, 20)]),
            LineIcon.line([(8, 20.5), (16, 20.5)]),
            LineIcon.line([(6, 8), (13, 8)], width: 1.5),
            LineIcon.line([(8, 10.5), (18, 10.5)], width: 1.5),
            LineIcon.line([(6, 13), (14, 13)], width: 1.5),
        ],
    ]
}
