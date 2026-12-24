// The look of Steinra for Windows' main window (T87 drew it for the Laptop page; T88, owner 2026-11-29, gave it to every
// page, DECISIONS "T88"): ASUS's gaming tool's dark opaque ground, a red-orange accent and cards cut at two corners. The
// strip and its preview keep the Mac's glass (owner 2026-11-12: the preview is always glass), so they draw with `Ink`.
import Foundation
import WinSDK

/// The colours of the approved still (`build/t87-mockup/laptop-mockup.html`). A page takes from here what the Mac draws
/// in cyan; attention (amber), danger (red), the renders' violet and the hairline whites stay `Ink`'s, which read the
/// same on this ground.
enum Rog {
    static let ground: UInt32 = 0x0B_0B0E, panel: UInt32 = 0x15_151A, raised: UInt32 = 0x1C_1C23, line: UInt32 = 0x2A_2A33
    /// What is picked, pressed or focused, and the brand's line (the title's slash, the gauges' stripe).
    static let accent: UInt32 = 0xFF_3D1F
    /// A number or a link the eye should find: a size, a count, an "Open…" (the still's emphasised words).
    static let warm: UInt32 = 0xFF_8A1F
    static let dim: UInt32 = 0x9A_9AA6
    /// All is well: a level under its attention line, a running item, the battery's charge (the still's Eco green).
    static let charge: UInt32 = 0x3D_DC84
    /// A destructive pill's words on its red wash and the filled one's ground: `Ink.red` read 4.1 : 1 on the wash and
    /// white 4.0 : 1 on it (T88's contrast pass, 2026-11-29); these read 4.9 and 4.8.
    static let dangerWords: UInt32 = 0xFF_6277, dangerFill: UInt32 = 0xD6_2F46
    /// The cut corners, in points; a pill or a picked row is cut less.
    static let cut = 12.0, smallCut = 6.0

    /// The Mac's Levels in this look: green under attention, amber from attention, red from danger. The still's
    /// gauges run green - orange - red too; the Mac's cyan "normal" would sit beside the red-orange accent as a third
    /// meaning.
    static func level(_ value: Double?, attention: Double, danger: Double) -> UInt32 {
        guard let value else { return charge }
        return value >= danger ? Ink.red : value >= attention ? Ink.amber : charge
    }
}

/// The ground under the page (`box`, pixels): opaque, with the accent's warmth fading down from the top right in 24
/// columns growing warmer to the right - spans only, no per-pixel work (a single box showed a hard left edge,
/// 2026-11-29). The warmth is fixed to the window, not the page, so scrolling does not move it.
func drawRogGround(_ canvas: GlassPixels, _ box: Box, k: Double) {
    canvas.fillRounded(box, radius: 0, Rog.ground, alpha: 1)
    let warmth = Box(x: box.x + box.w * 0.4, y: box.y, w: box.w * 0.6, h: 220 * k)
    let column = (warmth.w / 24).rounded(.up)
    for index in 0..<24 {
        let strength = 0.10 * Double(index + 1) / 24
        let strip = Box(x: (warmth.x + Double(index) * column).rounded(), y: warmth.y, w: column, h: warmth.h)
        canvas.fillCut(strip, cut: 0, Rog.accent) { y in strength * max(1 - (y - warmth.y) / warmth.h, 0) }
    }
}

// MARK: - Shapes

extension GlassPixels {
    /// Signed distance to a box cut at its top-left and bottom-right corners (negative inside).
    static func cutDistance(_ px: Double, _ py: Double, _ b: Box, _ cut: Double) -> Double {
        let square = roundedDistance(px, py, b, 0)
        let topLeft = (b.x + b.y + cut - px - py) / 2.0.squareRoot()
        let bottomRight = (px + py - b.right - b.bottom + cut) / 2.0.squareRoot()
        return max(square, topLeft, bottomRight)
    }

    /// A cut box filled; `alpha` may change from row to row (a wash fading down the card). The corner rows' middle and
    /// the straight rows' runs are spans, as `shadeRounded` paints them.
    func fillCut(_ b: Box, cut: Double, _ colour: UInt32, alpha: (Double) -> Double) {
        shadeRounded(b, radius: cut, inset: 0.5, colour) { x, y in
            alpha(y) * min(max(0.5 - Self.cutDistance(x, y, b, cut), 0), 1)
        }
    }

    func strokeCut(_ b: Box, cut: Double, _ colour: UInt32, alpha: Double, lineWidth: Double) {
        shadeRounded(b, radius: cut, inset: lineWidth + 1, colour) { x, y in
            alpha * min(max(lineWidth / 2 + 0.5 - abs(Self.cutDistance(x, y, b, cut) + lineWidth / 2), 0), 1)
        }
    }

    /// A cut box's edge whose colour runs from the accent to the warm orange and back along it: the picked card's edge.
    /// Only the pixels near the edge are worked out.
    func strokeCutBlend(_ b: Box, cut: Double, lineWidth: Double) {
        guard !drawsNothing else { return }
        let (c0, c1) = columns
        let y0 = max(Int32((b.y - 1).rounded(.down)), top), y1 = min(Int32((b.bottom + 1).rounded(.up)), bottom - 1)
        guard y0 <= y1 else { return }
        let reach = cut + lineWidth + 2
        func paint(_ from: Double, _ to: Double, _ y: Int32) {
            let lo = max(Int32(from.rounded(.down)), c0), hi = min(Int32(to.rounded(.up)), c1)
            guard lo <= hi else { return }
            let yc = Double(y) + 0.5
            for x in lo...hi {
                let xc = Double(x) + 0.5
                let cover = min(max(lineWidth / 2 + 0.5 - abs(Self.cutDistance(xc, yc, b, cut) + lineWidth / 2), 0), 1)
                guard cover > 0 else { continue }
                let mix = 0.5 + 0.5 * sin(2 * Double.pi * (xc - b.x) / max(b.w, 1))
                blend(x, y, mixed(Rog.accent, Rog.warm, mix), cover)
            }
        }
        for y in y0...y1 {
            let yc = Double(y) + 0.5
            if yc < b.y + lineWidth + 1.5 || yc > b.bottom - lineWidth - 1.5 {
                paint(b.x - 1, b.right + 1, y)
            } else {
                paint(b.x - 1, b.x + reach, y)
                paint(b.right - reach, b.right + 1, y)
            }
        }
    }

    /// The title's slash: a bar leaning right, `slant` points of lean over its height.
    func slash(_ b: Box, slant: Double, _ colour: UInt32) {
        shade(Box(x: b.x, y: b.y, w: b.w + slant, h: b.h), colour) { x, y in
            let shift = (b.bottom - y) / max(b.h, 1) * slant
            let along = min(max(x - b.x - shift + 0.5, 0), 1) * min(max(b.x + b.w + shift - x + 0.5, 0), 1)
            return along * min(max(y - b.y + 0.5, 0), 1) * min(max(b.bottom - y + 0.5, 0), 1)
        }
    }
}

/// Two colours mixed: `t` 0 is `a`, 1 is `b`.
func mixed(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
    let t = min(max(t, 0), 1)
    func channel(_ shift: UInt32) -> UInt32 {
        let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
        return UInt32((x + (y - x) * t).rounded()) << shift
    }
    return channel(16) | channel(8) | channel(0)
}
