// History's charts on Windows, drawn as the Mac's (T55 drew them with shapes, not Swift Charts): the Mac's PlotFrame -
// dashed value lines with their labels at the right, time labels under the plot - and the marks inside it, a line with
// a fading fill placed by time, or stacked bars. Laid out left to right in every language, as the Mac's.
import PulseCore
import WinSDK

extension GlassPixels {
    /// A dashed hairline across a row (the Mac's ValueLines: dash 2, gap 3).
    func dashedLine(y: Double, from x0: Double, to x1: Double, dash: Double, gap: Double, _ colour: UInt32, alpha: Double) {
        let row = Int32(y.rounded(.down))
        var x = x0
        while x < x1 {
            fillSpan(y: row, from: Int32(x.rounded()), through: Int32(min(x + dash, x1).rounded()) - 1, colour, alpha)
            x += dash + gap
        }
    }

    /// History's line: straight segments through `points` (pixels, x rising), and under them a fill fading from
    /// `fillAlpha` at `top` to nothing at `bottom`, as the Mac's gradient over the plot. Each column works out only the
    /// segments within the line's reach and the rows they cross, so a 24 h chart costs its width, not its area.
    func plotLine(_ points: [(x: Double, y: Double)], top: Double, bottom: Double, _ colour: UInt32,
                  lineWidth: Double, fillAlpha: Double) {
        guard points.count >= 2, let start = points.first, let end = points.last, !drawsNothing else { return }
        var segment = 0
        for column in Int32(start.x.rounded(.down))...Int32(end.x.rounded(.up)) {
            let x = Double(column) + 0.5
            guard x >= start.x, x <= end.x else { continue }
            while segment < points.count - 2 && points[segment + 1].x < x { segment += 1 }
            let lineY = Self.y(at: x, points[segment], points[segment + 1])
            for row in Int32(lineY.rounded(.down))...max(Int32(lineY.rounded(.down)), Int32(bottom.rounded(.up))) {
                let y = Double(row) + 0.5
                let cover = min(max(y - lineY + 0.5, 0), 1) * min(max(bottom - y + 0.5, 0), 1)
                blend(column, row, colour, cover * fillAlpha * max(0, 1 - (y - top) / max(bottom - top, 1)))
            }
        }
        let half = lineWidth / 2, reach = half + 1
        var first = 0
        for column in Int32((start.x - reach).rounded(.down))...Int32((end.x + reach).rounded(.up)) {
            let x = Double(column) + 0.5
            while first < points.count - 2 && points[first + 1].x < x - reach { first += 1 }
            var last = first
            while last < points.count - 2 && points[last + 1].x <= x + reach { last += 1 }
            var lo = Double.infinity, hi = -Double.infinity
            for i in first...last {
                for edge in [x - reach, x + reach] {
                    let y = Self.y(at: edge, points[i], points[i + 1])
                    lo = min(lo, y); hi = max(hi, y)
                }
            }
            for row in Int32((lo - reach).rounded(.down))...Int32((hi + reach).rounded(.up)) {
                let y = Double(row) + 0.5
                var best = Double.infinity
                for i in first...last {
                    let a = points[i], b = points[i + 1]
                    let dx = b.x - a.x, dy = b.y - a.y
                    let t = min(max(((x - a.x) * dx + (y - a.y) * dy) / max(dx * dx + dy * dy, 1e-9), 0), 1)
                    let px = a.x + t * dx - x, py = a.y + t * dy - y
                    best = min(best, (px * px + py * py).squareRoot())
                }
                blend(column, row, colour, min(max(half + 0.5 - best, 0), 1))
            }
        }
    }

    /// The segment's height at `x`, held at its ends outside them.
    static func y(at x: Double, _ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
        guard b.x > a.x else { return min(a.y, b.y) }
        return a.y + (b.y - a.y) * min(max((x - a.x) / (b.x - a.x), 0), 1)
    }
}

/// The Mac's PlotFrame on a page: dashed lines at `values` with their labels at the right, the labels of `times` under
/// the plot. Returns the plot's box in the page's points, where the marks go.
func drawPlotFrame(_ p: Painter, x: Double, y: Double, w: Double, h: Double, from: Double, to: Double,
                   values: [Double], times: [Double], valueText: (Double) -> String, timeText: (Double) -> String) -> Box {
    // The labels' column is as wide as its widest label, at least 44 pt: Georgian's "6 გიგაბაიტი" is 62 pt and drew
    // over the card's edge (T185).
    let labelWidth = max(44, (values.map { p.width(valueText($0), 10, FW_NORMAL) }.max() ?? 0) + 2)
    let labelGap = 6.0, timeHeight = 16.0
    let plot = Box(x: x, y: y, w: max(w - labelWidth - labelGap, 1), h: max(h - timeHeight, 1))
    let top = max(values.last ?? 1, 0.0001)
    for v in values {
        let lineY = plot.y + plot.h * (1 - v / top)
        let line = p.box(plot.x, lineY, plot.w, 0)
        p.canvas.dashedLine(y: line.y, from: line.x, to: line.right, dash: 2 * p.k, gap: 3 * p.k, Ink.white, alpha: 0.16)
        drawText(p.context, valueText(v), p.f(10, FW_NORMAL), p.box(plot.right + labelGap, lineY - 8, labelWidth, 16),
                 DT_LEFT | DT_VCENTER | DT_SINGLELINE, Graphite.dim)
    }
    // A label is centred on its tick, except near an end of the axis, where it starts or ends at the tick (the Mac's:
    // centred, "Oct 17" at the axis's start spilled past the card's edge).
    let labelBox = 120.0, edge = min(30, plot.w / 4)
    for t in times {
        let tickX = plot.x + plot.w * (t - from) / max(to - from, 1)
        let text = timeText(t)
        let (left, flags): (Double, Int32) = tickX - plot.x < edge ? (tickX, DT_LEFT)
            : plot.right - tickX < edge ? (tickX - labelBox, DT_RIGHT) : (tickX - labelBox / 2, DT_CENTER)
        drawText(p.context, text, p.f(10, FW_NORMAL), p.box(left, plot.bottom + 1, labelBox, timeHeight),
                 flags | DT_VCENTER | DT_SINGLELINE, Graphite.dim)
    }
    return plot
}
