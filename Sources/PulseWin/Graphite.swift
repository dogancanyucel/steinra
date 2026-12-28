// The look of Steinra for Windows' main window (T322; owner, 2026-12-26: not the gamer look, the Mac's): the Mac's Graphite (`Neon` and `pulseSurface` in Sources/Pulse/Design.swift) -
// a dark graphite ground, cards with round corners and a hairline edge, capsules for buttons, one accent. Opaque, so Windows works out no blur behind it. The Mac's other look, Glass,
// is his pick in Settings (T324): the same page over what lies behind the window, blurred by Windows. The strip and its preview keep the Mac's glass whatever he picks, and draw with `Ink`.
import Foundation
import PulseText
import WinSDK

/// The main window's look, the Mac's `PulseTheme`. Graphite until he picks: an opaque window costs Windows no blur.
enum WindowLook: String, CaseIterable {
    case graphite, glass
    static let key = "theme"
    var title: String { t(self == .graphite ? .settingsGraphite : .settingsGlassWindows) }
    /// How dark a wash lies over what Windows lets through, under the pages, and under the rail and the title band. Windows' blur of a white window reads 929292, of a black one 363636
    /// (measured on the screen, 2026-12-26): with less of a wash the dim words over a white one were at 2.8 : 1.
    static let wash = 0.72, sideWash = 0.78
}

/// `--look <name>` for a copy that is looked at, whatever he picked.
nonisolated(unsafe) var windowLook = (argument("--look") ?? Settings.read(WindowLook.key)).flatMap(WindowLook.init) ?? .graphite

/// A page takes its colours from here; attention (amber), danger (red) and the renders' violet are `Ink`'s, the same on both grounds.
enum Graphite {
    /// - ground: under the page. - side: the rail and the title band. - top, bottom: a card's surface, from its upper edge to its lower.
    static let ground: UInt32 = 0x0A_0C10, side: UInt32 = 0x10_1319, top: UInt32 = 0x1C_2029, bottom: UInt32 = 0x14_171E
    /// A bar's empty part, a rule between two rows: the Mac's white at 8 %, mixed over a card.
    static let line: UInt32 = 0x2A_2D35
    /// What is picked, pressed or focused, what runs and is well, and a number or a link the eye should find: the Mac has one accent for all of it.
    static let accent: UInt32 = Ink.cyan
    /// The Mac's white at 55 %, mixed over a card; lighter on glass, whose ground may be.
    static var dim: UInt32 { windowLook == .glass ? dimOnGlass : dimOnGraphite }
    static let dimOnGraphite: UInt32 = 0x9B_9DA1, dimOnGlass: UInt32 = 0xC0_C2C6
    /// A destructive pill's words on its red wash, and the filled one's ground: `Ink.red` itself is under 4.5 : 1 in both places.
    static var dangerWords: UInt32 { windowLook == .glass ? dangerOnGlass : dangerOnGraphite }
    static let dangerOnGraphite: UInt32 = 0xFF_6277, dangerOnGlass: UInt32 = 0xFF_A3AF, dangerFill: UInt32 = 0xD6_2F46
    /// How much of its own colour lies under a chip's words, and the words: red ones as on a destructive pill, for the same reason.
    static let chipWash = 0.14
    static func chipWords(_ colour: UInt32) -> UInt32 { colour == Ink.red ? dangerWords : colour }
    /// The Mac's corners in points: a card's, a count tile's, a list's row, what a page answers, and what lies in one (a field, a segment, the rail's picked row). A tick, 18 wide, is
    /// a circle; a button, a chip and a bar are capsules.
    static let corner = 20.0, tile = 16.0, row = 14.0, note = 12.0, control = 10.0, tick = 9.0

    /// The Mac's Levels.
    static func level(_ value: Double?, attention: Double, danger: Double) -> UInt32 { Ink.level(value, attention: attention, danger: danger) }
}

extension GlassPixels {
    /// A round box whose `alpha` changes from row to row.
    func fillFading(_ b: Box, radius: Double, _ colour: UInt32, alpha: (Double) -> Double) {
        shadeRounded(b, radius: radius, inset: 0.5, colour) { x, y in
            alpha(y) * min(max(0.5 - Self.roundedDistance(x, y, b, radius), 0), 1)
        }
    }

    /// The window's own ground in this box: opaque, or what Windows lets through under a dark wash. What was drawn there goes.
    /// - side: the rail's and the title band's.
    func ground(_ b: Box, side: Bool = false) {
        guard windowLook == .glass else { return fillRounded(b, radius: 0, side ? Graphite.side : Graphite.ground, alpha: 1) }
        clear(b)
        fillRounded(b, radius: 0, side ? Graphite.side : Graphite.ground, alpha: side ? WindowLook.sideWash : WindowLook.wash)
    }

    /// The Mac's card (`pulseSurface`): graphite, lighter at its top, with a hairline edge. A low one's corners are its half height, as a continuous corner ends there.
    func surface(_ b: Box, corner: Double = Graphite.corner, k: Double) {
        let radius = min(corner * k, b.h / 2)
        guard windowLook == .graphite else {
            fillRounded(b, radius: radius, Ink.white, alpha: 0.06)
            strokeRounded(b, radius: radius, Ink.white, alpha: 0.14, lineWidth: 1 * k)
            return
        }
        fillRounded(b, radius: radius, Graphite.bottom, alpha: 1)
        fillFading(b, radius: radius, Graphite.top) { y in max(1 - (y - b.y) / max(b.h, 1), 0) }
        strokeRounded(b, radius: radius, Ink.white, alpha: 0.07, lineWidth: 1 * k)
    }

    /// What is picked, on whatever it lies: the accent's wash and its edge.
    func picked(_ b: Box, corner: Double, k: Double, dimmed: Bool = false) {
        let radius = min(corner * k, b.h / 2)
        fillRounded(b, radius: radius, Graphite.accent, alpha: dimmed ? 0.07 : 0.14)
        strokeRounded(b, radius: radius, dimmed ? Graphite.dim : Graphite.accent, alpha: 0.45, lineWidth: 1 * k)
    }

    /// What can be picked and is not, and a plain button's body.
    func plain(_ b: Box, corner: Double, k: Double) {
        let radius = min(corner * k, b.h / 2)
        fillRounded(b, radius: radius, Ink.white, alpha: 0.08)
        strokeRounded(b, radius: radius, Ink.white, alpha: 0.18, lineWidth: 1 * k)
    }

    /// A capsule bar: the track and `fraction` of it, never shorter than its round ends.
    func capsuleBar(_ b: Box, fraction: Double, _ colour: UInt32) {
        fillRounded(b, radius: b.h / 2, Graphite.line, alpha: 1)
        guard fraction > 0 else { return }
        fillRounded(Box(x: b.x, y: b.y, w: max(b.h, b.w * min(fraction, 1)), h: b.h), radius: b.h / 2, colour, alpha: 1)
    }
}
