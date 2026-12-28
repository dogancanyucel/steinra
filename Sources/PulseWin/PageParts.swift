// What several pages draw alike, each the Mac's own part (T334): a place that waits for him, a list's heading, a bar of many parts with its legend.
import Foundation
import PulseText
import WinSDK

/// A place that waits for him (Uninstall apps before a program is picked, Clean up disk before a scan): a sign, a title and a sentence in the middle of a card. Returns its height.
/// - height: the card's; nil: as tall as its words, with the Mac's 40 above and under them.
func drawInvitation(_ p: Painter, sign: String, title: String, body: String, x: Double, y: Double, w: Double, height: Double? = nil) -> Double {
    let room = w - 48, bodyRoom = min(room, 420)
    let titleH = wrappedHeight(p.context, title, p.f(17, FW_SEMIBOLD), width: room * p.k) / p.k, bodyH = wrappedHeight(p.context, body, p.f(12, FW_NORMAL), width: bodyRoom * p.k) / p.k
    let words = 48 + 12 + titleH + 8 + bodyH, h = height ?? words + 80
    p.card(p.box(x, y, w, h))
    var at = y + max(24, (h - words) / 2)
    drawText(p.context, sign, p.f(36, FW_NORMAL, Face.icons), p.box(x, at, w, 48), DT_CENTER | DT_VCENTER, Graphite.accent)
    at += 48 + 12
    drawWrapped(p.context, title, p.f(17, FW_SEMIBOLD), p.box(x + 24, at, room, titleH + 2), Ink.white, align: DT_CENTER)
    drawWrapped(p.context, body, p.f(12, FW_NORMAL), p.box(x + (w - bodyRoom) / 2, at + titleH + 8, bodyRoom, bodyH + 2), Graphite.dim, align: DT_CENTER)
    return h
}

/// A list's heading, the Mac's: a dot of its part's colour, its title, and its size at the right end, with a chip before it where its rows go for good. Returns its height.
/// - size: 15 over a page of its own, 13 over one of several lists.
func drawListHeading(_ p: Painter, _ title: String, total: String, dot: UInt32? = nil, tag: String? = nil, size: Int32 = 15, x: Double, y: Double, w: Double) -> Double {
    let totalSize: Int32 = size > 13 ? 12 : 11, totalW = p.width(total, totalSize, FW_SEMIBOLD) + 2
    let tagW = tag.map { p.width($0, 11, FW_SEMIBOLD) + 18 + 8 } ?? 0, left = x + 4 + (dot == nil ? 0 : 16), room = x + w - 4 - totalW - tagW - 12 - left
    if let dot {
        let b = p.box(x + 4, y + 6, 8, 8)
        p.canvas.dot(cx: b.x + b.w / 2, cy: b.y + b.h / 2, radius: b.w / 2, dot)
    }
    let titleH = p.wrapped(title, x: left, y: y, w: room, size, FW_SEMIBOLD, Ink.white, shrinks: true)
    p.text(total, p.box(x + w - 4 - totalW, y, totalW, 20), totalSize, FW_SEMIBOLD, Graphite.dim, DT_RIGHT | DT_VCENTER)
    if let tag { _ = chip(p, tag, right: x + w - 4 - totalW - 8, y: y - 1, Ink.amber, draw: p.isVisible(p.box(x, y - 1, w, 22))) }
    return max(20, titleH)
}

/// One part of a bar of many, and of its legend. - title: empty for a part the legend leaves out.
struct BarPart { let title: String, bytes: UInt64, colour: UInt32 }

/// A bar of many parts with round ends, the Mac's: each as wide as its share, two points between them, none thinner than two.
func drawPartsBar(_ p: Painter, _ parts: [BarPart], x: Double, y: Double, w: Double, h: Double = 10) {
    let whole = p.box(x, y, w, h), total = Double(parts.reduce(UInt64(0)) { $0 + $1.bytes }), room = w - 2 * Double(parts.count - 1)
    guard total > 0 else { return }
    var at = x
    for part in parts {
        let wide = max(2, room * Double(part.bytes) / total), s = p.box(at, y, wide, h)
        p.canvas.shade(s, part.colour) { px, py in
            min(max(0.5 - GlassPixels.roundedDistance(px, py, whole, whole.h / 2), 0), 1, max(min(px - s.x, s.right - px) + 0.5, 0))
        }
        at += wide + 2
    }
}

/// The bar's legend, the Mac's: a dot and words for each part, as many beside each other as fit. Returns its height; with `draw` false it only measures.
func drawPartsLegend(_ p: Painter, _ parts: [BarPart], x: Double, y: Double, w: Double, draw: Bool = true) -> Double {
    var at = x, line = y
    for part in parts where !part.title.isEmpty {
        let words = part.title + " " + Format.diskBytes(part.bytes), wide = 12 + min(p.width(words, 10, FW_NORMAL) + 2, w - 12)
        if at > x, at + wide > x + w { (at, line) = (x, line + 16) }
        if draw {
            let b = p.box(at, line + 3.5, 7, 7)
            p.canvas.dot(cx: b.x + b.w / 2, cy: b.y + b.h / 2, radius: b.w / 2, part.colour)
            p.fitted(words, p.box(at + 12, line, wide - 12, 14), 10, FW_NORMAL, Graphite.dim)
        }
        at += wide + 12
    }
    return line + 14 - y
}
