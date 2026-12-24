// Drawing on glass (T63, PLAN.md "Dock spike on the laptop"). GDI writes no alpha, so its shapes would show through the glass; every shape here
// is drawn by hand into a premultiplied 32-bit bitmap with anti-aliased coverage, and text goes through DrawThemeTextEx
// (DTT_COMPOSITED), which does write alpha.
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The paint in progress on a right-to-left window (MirrorMap): every pixel and text box goes to its mirrored place.
/// nil on a left-to-right window and between paints; one thread paints, so one value serves.
nonisolated(unsafe) var paintMirror: MirrorMap?

/// The text check measures every text of a page nobody looks at: its shapes and letters are left out, and the windows a screen reader and a click would find
/// (T260). What stands where is worked out before any of them, so what is measured does not change.
nonisolated(unsafe) var drawsNothing = false

/// Draws `draw`'s shapes and text left to right inside `box` (pixels) on a mirrored window: a chart or a gauge moves to
/// its mirrored place but does not turn round, as the Mac's shapes do not.
func keepingLeftToRight(_ box: Box, _ draw: () -> Void) {
    guard let outer = paintMirror else { draw(); return }
    paintMirror = outer.keeping(Int32(box.x.rounded(.down))..<Int32(box.right.rounded(.up)))
    defer { paintMirror = outer }
    draw()
}

/// A text box and its flags as drawn now: moved to its mirrored place, and on a mirrored page aligned to the other side
/// and read right to left (a sentence with "Steinra" or a number keeps its words in the language's order).
func placedText(_ box: Box, _ flags: Int32) -> (Box, Int32) {
    guard let mirror = paintMirror else { return (box, flags) }
    let moved = Box(x: mirror.left(box.x, width: box.w), y: box.y, w: box.w, h: box.h)
    guard mirror.turnsText else { return (moved, flags) }
    let turned = flags & DT_CENTER != 0 ? flags : flags & DT_RIGHT != 0 ? flags & ~DT_RIGHT : flags | DT_RIGHT
    return (moved, turned | DT_RTLREADING)
}

/// The Mac's colours (Sources/Pulse/Design.swift `Neon`), as 0xRRGGBB.
enum Ink {
    static let cyan: UInt32 = 0x00_E5FF     // normal
    static let amber: UInt32 = 0xFF_B300    // attention
    static let red: UInt32 = 0xFF_3D57      // danger
    static let green: UInt32 = 0x33_D666    // free memory
    /// My jobs' renders tile: the Mac's `Color(red: 0.55, green: 0.45, blue: 1.0)`.
    static let violet: UInt32 = 0x8C_73FF
    static let white: UInt32 = 0xFF_FFFF
    /// The Mac's `dim` (white at 55 %), mixed over the dark glass once, since DrawThemeTextEx takes no alpha.
    static let dim: UInt32 = 0x9A_9A9A
    /// The red of the Mac label's warning pill.
    static let pill: UInt32 = 0xE5_2F3F

    /// The Mac's Levels: attention and danger lines.
    static func level(_ value: Double?, attention: Double, danger: Double) -> UInt32 {
        guard let value else { return cyan }
        return value >= danger ? red : value >= attention ? amber : cyan
    }
}

struct Box {
    var x: Double, y: Double, w: Double, h: Double
    var right: Double { x + w }
    var bottom: Double { y + h }
    func inset(_ d: Double) -> Box { Box(x: x + d, y: y + d, w: w - 2 * d, h: h - 2 * d) }
    var rect: RECT { RECT(left: Int32(x.rounded()), top: Int32(y.rounded()), right: Int32(right.rounded()), bottom: Int32(bottom.rounded())) }
}

/// Premultiplied BGRA pixels.
struct GlassPixels {
    let pixels: UnsafeMutablePointer<UInt32>
    let width: Int32, height: Int32
    /// Where the bitmap lies in the window, in pixels: 0, 0 for a whole-window paint. A motion paint (T87) draws one
    /// small part of the window into a bitmap of that part's size, every shape still placed in window pixels, so the
    /// part comes out exactly as the whole-window paint draws it there.
    var left: Int32 = 0, top: Int32 = 0
    /// The rows a shape may paint, in window pixels: a part of a page that scrolls on its own (T180, Clean up disk's
    /// columns) draws inside its band only, so a row scrolled half out never lies over the page's header or footer.
    var clipTop: Int32 = .min, clipBottom: Int32 = .max
    var right: Int32 { left + width }
    var bottom: Int32 { top + height }
    /// The unmirrored columns that land in the bitmap: on a mirrored window a shape's loop runs over these.
    var columns: (Int32, Int32) { paintMirror?.logicalSpan(left, right - 1) ?? (left, right - 1) }

    /// Paints `colour` at `alpha` over one pixel.
    func blend(_ x: Int32, _ y: Int32, _ colour: UInt32, _ alpha: Double) {
        guard y >= top, y < bottom, y >= clipTop, y < clipBottom, alpha > 0.002 else { return }
        let x = paintMirror?.pixel(x) ?? x
        guard x >= left, x < right else { return }
        let a = min(alpha, 1)
        let index = Int((y - top) * width + (x - left))
        let old = pixels[index]
        func channel(_ shift: UInt32, _ source: UInt32) -> UInt32 {
            UInt32((Double(source) * a + Double((old >> shift) & 0xFF) * (1 - a)).rounded()) << shift
        }
        let outAlpha = UInt32((255 * a + Double(old >> 24) * (1 - a)).rounded()) << 24
        pixels[index] = outAlpha | channel(16, (colour >> 16) & 0xFF) | channel(8, (colour >> 8) & 0xFF) | channel(0, colour & 0xFF)
    }

    /// A copy of rows `from..<to` (window pixels, kept inside the bitmap), to put back with `putBack`.
    func rows(_ from: Int32, _ to: Int32) -> (first: Int32, pixels: [UInt32]) {
        let y0 = max(from, top), y1 = min(to, bottom)
        guard y0 < y1 else { return (y0, []) }
        let start = Int((y0 - top) * width), count = Int((y1 - y0) * width)
        return (y0, Array(UnsafeBufferPointer(start: pixels + start, count: count)))
    }

    func putBack(_ saved: (first: Int32, pixels: [UInt32])) {
        guard !saved.pixels.isEmpty else { return }
        saved.pixels.withUnsafeBufferPointer { (pixels + Int((saved.first - top) * width)).update(from: $0.baseAddress!, count: $0.count) }
    }

    /// Makes `box` clear again, so the glass shows there (the main window's title band over scrolled content).
    func clear(_ box: Box) {
        var x0 = Int32(box.x.rounded(.down)), x1 = Int32(box.right.rounded(.up))
        let y0 = max(Int32(box.y.rounded(.down)), top, clipTop), y1 = min(Int32(box.bottom.rounded(.up)), bottom, clipBottom)
        guard x0 < x1, y0 < y1 else { return }
        if let mirror = paintMirror { (x0, x1) = mirror.span(x0, x1 - 1); x1 += 1 }
        x0 = max(x0, left); x1 = min(x1, right)
        guard x0 < x1 else { return }
        for y in y0..<y1 { for x in x0..<x1 { pixels[Int((y - top) * width + (x - left))] = 0 } }
    }

    /// Calls `coverage` for every pixel centre in `box` (plus a pixel of margin) and paints what it returns.
    func shade(_ box: Box, _ colour: UInt32, _ coverage: (Double, Double) -> Double) {
        guard !drawsNothing else { return }
        let (c0, c1) = columns
        let x0 = max(Int32((box.x - 1).rounded(.down)), c0), x1 = min(Int32((box.right + 1).rounded(.up)), c1)
        let y0 = max(Int32((box.y - 1).rounded(.down)), top), y1 = min(Int32((box.bottom + 1).rounded(.up)), bottom - 1)
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 {
            for x in x0...x1 { blend(x, y, colour, coverage(Double(x) + 0.5, Double(y) + 0.5)) }
        }
    }

    /// Signed distance from a point to a rounded rectangle's edge (negative inside).
    static func roundedDistance(_ px: Double, _ py: Double, _ box: Box, _ radius: Double) -> Double {
        let qx = abs(px - (box.x + box.w / 2)) - (box.w / 2 - radius)
        let qy = abs(py - (box.y + box.h / 2)) - (box.h / 2 - radius)
        let outside = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot()
        return outside + min(max(qx, qy), 0) - radius
    }

    /// Paints pixels `from` through `through` of row `y` with one colour at one alpha - `blend`'s sums, with the work
    /// that is the same for every pixel done once.
    func fillSpan(y: Int32, from: Int32, through: Int32, _ colour: UInt32, _ alpha: Double) {
        let a = min(alpha, 1)
        guard y >= top, y < bottom, y >= clipTop, y < clipBottom, a > 0.002, !drawsNothing else { return }
        var lo = from, hi = through
        guard lo <= hi else { return }
        if let mirror = paintMirror { (lo, hi) = mirror.span(lo, hi) }
        lo = max(lo, left); hi = min(hi, right - 1)
        guard lo <= hi else { return }
        let keep = 1 - a
        let sa = 255 * a, sr = Double((colour >> 16) & 0xFF) * a, sg = Double((colour >> 8) & 0xFF) * a, sb = Double(colour & 0xFF) * a
        var index = Int((y - top) * width + (lo - left))
        // What lies under a span is mostly one colour (the clear bitmap under the window's wash, the wash under a
        // card), so a pixel equal to the one before takes the result already worked out. The window's wash alone cost
        // 10.7 ms of each 35 ms repaint, every 5 s, before this (QueryThreadCycleTime, 2026-11-22).
        var lastOld = pixels[index], lastNew: UInt32? = nil
        for _ in lo...hi {
            let old = pixels[index]
            if old == lastOld, let lastNew {
                pixels[index] = lastNew
            } else {
                let oa = UInt32((sa + Double(old >> 24) * keep).rounded()), or = UInt32((sr + Double((old >> 16) & 0xFF) * keep).rounded())
                let og = UInt32((sg + Double((old >> 8) & 0xFF) * keep).rounded()), ob = UInt32((sb + Double(old & 0xFF) * keep).rounded())
                let blended = oa << 24 | or << 16 | og << 8 | ob
                pixels[index] = blended
                lastOld = old
                lastNew = blended
            }
            index += 1
        }
    }

    /// `shade` for a rounded rectangle's fill or border, without working out every pixel: on each row the run between
    /// the edges has one coverage (inside a straight row's `inset`, or between the corners on a corner row), so it is
    /// painted as a span, and only the edge pixels go through `coverage`. A full-window repaint every 5 s cost 1.1-1.3 %
    /// of a core when every pixel of every card and the window's wash went through it (measured 2026-11-22).
    func shadeRounded(_ box: Box, radius: Double, inset: Double, _ colour: UInt32, _ coverage: (Double, Double) -> Double) {
        guard !drawsNothing else { return }
        let (c0, c1) = columns
        let x0 = max(Int32((box.x - 1).rounded(.down)), c0), x1 = min(Int32((box.right + 1).rounded(.up)), c1)
        let y0 = max(Int32((box.y - 1).rounded(.down)), top), y1 = min(Int32((box.bottom + 1).rounded(.up)), bottom - 1)
        guard x0 <= x1, y0 <= y1 else { return }
        let margin = max(radius, inset)
        for y in y0...y1 {
            let yc = Double(y) + 0.5
            let straight = yc >= box.y + margin && yc <= box.bottom - margin
            // On a corner row, the run at least `margin` from both sides has the row's distance to the top or bottom
            // edge as its distance everywhere; nearer the sides it bends with the corner (`--paint-selftest` caught
            // a run that started at `radius`: 45 apart where the line was wider than the corner).
            let from = straight ? box.x + inset : box.x + margin, to = straight ? box.right - inset : box.right - margin
            let lo = max(Int32((from - 0.5).rounded(.up)), x0), hi = min(Int32((to - 0.5).rounded(.down)), x1)
            guard lo <= hi else {
                for x in x0...x1 { blend(x, y, colour, coverage(Double(x) + 0.5, yc)) }
                continue
            }
            for x in x0..<lo { blend(x, y, colour, coverage(Double(x) + 0.5, yc)) }
            fillSpan(y: y, from: lo, through: hi, colour, coverage((from + to) / 2, yc))
            if hi < x1 { for x in (hi + 1)...x1 { blend(x, y, colour, coverage(Double(x) + 0.5, yc)) } }
        }
    }

    func fillRounded(_ box: Box, radius: Double, _ colour: UInt32, alpha: Double) {
        // Pixel centres half a pixel inside a straight edge are fully covered.
        shadeRounded(box, radius: radius, inset: 0.5, colour) { x, y in
            alpha * min(max(0.5 - Self.roundedDistance(x, y, box, radius), 0), 1)
        }
    }

    /// A border inside the box's edge, `lineWidth` thick.
    func strokeRounded(_ box: Box, radius: Double, _ colour: UInt32, alpha: Double, lineWidth: Double) {
        // Pixel centres more than the line and a pixel inside a straight edge get nothing.
        shadeRounded(box, radius: radius, inset: lineWidth + 1, colour) { x, y in
            let d = Self.roundedDistance(x, y, box, radius)
            return alpha * min(max(lineWidth / 2 + 0.5 - abs(d + lineWidth / 2), 0), 1)
        }
    }

    /// A piece of frosted glass with round ends: each column in its own colour, and a light edge that fades from its top to its bottom.
    /// - byPixel: every pixel through `blend`, the way the runs are checked against (`paintSelftest`).
    func frost(_ box: Box, _ colour: (Int32) -> UInt32, edge: Double, lineWidth: Double, byPixel: Bool = false) {
        guard !drawsNothing else { return }
        let radius = box.h / 2
        let (c0, c1) = columns
        let x0 = max(Int32((box.x - 1).rounded(.down)), c0), x1 = min(Int32((box.right + 1).rounded(.up)), c1)
        let y0 = max(Int32((box.y - 1).rounded(.down)), top), y1 = min(Int32((box.bottom + 1).rounded(.up)), bottom - 1)
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 {
            let yc = Double(y) + 0.5, falls = edge * (1 - 0.65 * min(max((yc - box.y) / box.h, 0), 1))
            func paint(_ x: Int32) {
                let d = Self.roundedDistance(Double(x) + 0.5, yc, box, radius)
                blend(x, y, colour(x), min(max(0.5 - d, 0), 1))
                blend(x, y, Ink.white, falls * min(max(lineWidth / 2 + 0.5 - abs(d + lineWidth / 2), 0), 1))
            }
            // Between the round ends a row has one distance: opaque, each pixel is its column's colour and one share of white. Every pixel
            // through `blend` twice made the strip's looks 2.6 times as dear (measured 2026-12-22, T219).
            let lo = max(Int32((box.x + radius).rounded(.up)), x0), hi = min(Int32((box.right - radius).rounded(.down)) - 1, x1)
            let d = Self.roundedDistance(box.x + box.w / 2, yc, box, radius)
            guard !byPixel, lo <= hi, d <= -0.5, y >= clipTop, y < clipBottom else {
                for x in x0...x1 { paint(x) }
                continue
            }
            for x in x0..<lo { paint(x) }
            let white = UInt32((256 * falls * min(max(lineWidth / 2 + 0.5 - abs(d + lineWidth / 2), 0), 1)).rounded()), row = Int((y - top) * width)
            for x in lo...hi {
                let at = paintMirror?.pixel(x) ?? x
                guard at >= left, at < right else { continue }
                let c = colour(x), rb = c & 0xFF_00FF, g = c & 0x00_FF00
                let mixed = ((rb * (256 - white) + 0xFF_00FF * white) >> 8) & 0xFF_00FF | ((g * (256 - white) + 0x00_FF00 * white) >> 8) & 0x00_FF00
                pixels[row + Int(at - left)] = 0xFF00_0000 | mixed
            }
            if hi < x1 { for x in (hi + 1)...x1 { paint(x) } }
        }
    }

    /// A disc, or a ring `stroke` px wide.
    func dot(cx: Double, cy: Double, radius: Double, _ colour: UInt32, stroke: Double? = nil) {
        shade(Box(x: cx - radius, y: cy - radius, w: radius * 2, h: radius * 2), colour) { x, y in
            let d = ((x - cx) * (x - cx) + (y - cy) * (y - cy)).squareRoot()
            var c = min(max(radius + 0.5 - d, 0), 1)
            if let stroke { c = min(c, min(max(d - (radius - stroke) + 0.5, 0), 1)) }
            return c
        }
    }

    /// The Mac's RingGauge arc: 270 degrees from the lower left, clockwise, round caps; `fraction` of it drawn, its alpha
    /// rising from `startAlpha` to `endAlpha` along the arc (the Mac's AngularGradient).
    func arc(cx: Double, cy: Double, radius: Double, lineWidth: Double, fraction: Double, _ colour: UInt32,
             startAlpha: Double, endAlpha: Double) {
        let start = 135.0, sweep = 270.0 * min(max(fraction, 0), 1)
        guard sweep > 0.5 else { return }
        func point(_ degrees: Double) -> (Double, Double) {
            let r = degrees * Double.pi / 180
            return (cx + radius * cos(r), cy + radius * sin(r))
        }
        let (sx, sy) = point(start), (ex, ey) = point(start + sweep)
        let half = lineWidth / 2
        let around = Box(x: cx - radius - half, y: cy - radius - half, w: 2 * (radius + half), h: 2 * (radius + half))
        // The Mac's gauge fills clockwise in every language.
        keepingLeftToRight(around.inset(-1)) { shade(around, colour) { x, y in
            var angle = atan2(y - cy, x - cx) * 180 / Double.pi
            if angle < 0 { angle += 360 }
            let along = (angle - start + 720).truncatingRemainder(dividingBy: 360)
            let distance: Double, t: Double
            if along <= sweep {
                distance = abs(((x - cx) * (x - cx) + (y - cy) * (y - cy)).squareRoot() - radius)
                t = along / sweep
            } else {
                let toStart = ((x - sx) * (x - sx) + (y - sy) * (y - sy)).squareRoot()
                let toEnd = ((x - ex) * (x - ex) + (y - ey) * (y - ey)).squareRoot()
                distance = min(toStart, toEnd)
                t = toStart < toEnd ? 0 : 1
            }
            return (startAlpha + (endAlpha - startAlpha) * t) * min(max(half + 0.5 - distance, 0), 1)
        } }
    }

    /// The Mac's Sparkline: a line through the points with a soft fill under it, fading to nothing at `box`'s bottom.
    func sparkline(_ values: [Double], in box: Box, maxValue: Double, _ colour: UInt32, lineWidth: Double) {
        guard values.count >= 2, maxValue > 0, !drawsNothing else { return }
        // Time runs left to right in every language, as on the Mac: on a mirrored page the line is drawn again inside
        // its box kept left to right.
        if paintMirror?.turnsText == true {
            keepingLeftToRight(box.inset(-lineWidth - 1)) { sparkline(values, in: box, maxValue: maxValue, colour, lineWidth: lineWidth) }
            return
        }
        let step = box.w / Double(values.count - 1)
        let points = values.enumerated().map { index, value in
            (box.x + Double(index) * step, box.bottom - box.h * min(max(value / maxValue, 0), 1))
        }
        // The fill: per column, from the line down, alpha 0.28 at the line to 0 at the bottom.
        for column in Int32(box.x.rounded(.down))...Int32(box.right.rounded(.up)) {
            let x = Double(column) + 0.5
            let segment = min(max(Int((x - box.x) / step), 0), points.count - 2)
            let (x0, y0) = points[segment], (x1, y1) = points[segment + 1]
            let lineY = y0 + (y1 - y0) * min(max((x - x0) / (x1 - x0), 0), 1)
            guard x >= box.x, x <= box.right else { continue }
            for row in Int32(lineY.rounded(.down))...Int32(box.bottom.rounded(.up)) {
                let y = Double(row) + 0.5
                let cover = min(max(y - lineY + 0.5, 0), 1) * min(max(box.bottom - y + 0.5, 0), 1)
                blend(column, row, colour, cover * 0.28 * (1 - (y - lineY) / max(box.bottom - lineY, 1)))
            }
        }
        let half = lineWidth / 2
        shade(Box(x: box.x - half, y: box.y - half, w: box.w + lineWidth, h: box.h + lineWidth), colour) { x, y in
            var best = Double.infinity
            let first = max(Int((x - half - 1 - box.x) / step), 0), last = min(Int((x + half + 1 - box.x) / step) + 1, points.count - 1)
            guard first < last else { return 0 }
            for index in first..<last {
                let (ax, ay) = points[index], (bx, by) = points[index + 1]
                let dx = bx - ax, dy = by - ay
                let t = min(max(((x - ax) * dx + (y - ay) * dy) / max(dx * dx + dy * dy, 1e-9), 0), 1)
                let px = ax + t * dx - x, py = ay + t * dy - y
                best = min(best, (px * px + py * py).squareRoot())
            }
            return min(max(half + 0.5 - best, 0), 1)
        }
    }
}

// MARK: - Fonts and text

nonisolated(unsafe) var fontCache: [String: HFONT] = [:]

/// A font at the window's scale, made once per size, weight, face and scale.
/// Windows 11's own faces: the system text font and its icon font (the Mac's SF Symbols' place).
enum Face {
    static let text = "Segoe UI"  // not words: a font's name
    static let icons = "Segoe Fluent Icons"  // not words: a font's name
}

func font(_ size: Int32, _ weight: Int32, _ face: String = Face.text, for window: HWND?) -> HFONT? {
    font(pixels: scaled(size, for: window), weight, face)
}

/// A font at a scale of its own: the preview, which may draw smaller than its screen to fit under the strip (T63).
func font(_ size: Int32, _ weight: Int32, _ face: String = Face.text, scale k: Double) -> HFONT? {
    font(pixels: Int32((Double(size) * k).rounded()), weight, face)
}

private func font(pixels: Int32, _ weight: Int32, _ face: String) -> HFONT? {
    let key = "\(pixels)-\(weight)-\(face)"
    if let cached = fontCache[key] { return cached }
    let made = CreateFontW(-pixels, 0, 0, 0, weight, 0, 0, 0, DWORD(DEFAULT_CHARSET), DWORD(OUT_DEFAULT_PRECIS),
                           DWORD(CLIP_DEFAULT_PRECIS), DWORD(CLEARTYPE_QUALITY), DWORD(DEFAULT_PITCH), wideForever(face))
    if let made { fontCache[key] = made }
    return made
}

/// A text's units as GDI is given them, to measure and to draw: with the direction marks it knows (`OlderMarks`).
private func gdiUnits(_ text: String) -> [UInt16] { Array(OlderMarks.forGDI(text).utf16) }

func textWidth(_ context: HDC?, _ text: String, _ chosen: HFONT?) -> Double {
    if let known = measuredOnce?[MeasuredText(text: text, font: chosen, width: nil)] { return known.w }
    SelectObject(context, chosen)
    var size = SIZE()
    let units = gdiUnits(text)
    GetTextExtentPoint32W(context, units, Int32(units.count), &size)
    measuredOnce?[MeasuredText(text: text, font: chosen, width: nil)] = (Double(size.cx), 0)
    return Double(size.cx)
}

/// What the text check measured already, by text, letters and width (nil: on one line): it asks the same sentence of some 130 states, and Hindi alone took more
/// than a minute so (T261). nil in every other run: a normal paint asks each text about once.
nonisolated(unsafe) var measuredOnce: [MeasuredText: (w: Double, h: Double)]?
struct MeasuredText: Hashable { let text: String, font: HFONT?, width: Double? }

/// Text that writes alpha, so it stays solid on glass. Every text call passes DT_NOPREFIX: Steinra draws no keyboard
/// mnemonics, and without it a name with `&` (`Cars & Trucks`) drew an underlined next letter instead (2026-11-28).
/// `mayCut`: a name or line from the machine (a job, a program, a path), whose end is cut as the Mac's `lineLimit(1)`
/// cuts it; `--fit-check` counts only the cut of words Steinra wrote.
func drawText(_ context: HDC?, _ text: String, _ chosen: HFONT?, _ box: Box, _ flags: Int32, _ colour: UInt32,
              mayCut: Bool = false) {
    SelectObject(context, chosen)
    var options = DTTOPTS()
    options.dwSize = DWORD(MemoryLayout<DTTOPTS>.size)
    options.dwFlags = DWORD(DTT_COMPOSITED | DTT_TEXTCOLOR)
    // COLORREF is 0x00BBGGRR.
    options.crText = (colour & 0xFF) << 16 | (colour & 0xFF00) | (colour >> 16) & 0xFF
    if fitCuts != nil {
        let width = textWidth(context, text, chosen)
        if !mayCut { fitCuts?.check(text, width: width, room: box.w, flags & DT_END_ELLIPSIS != 0 ? .cut : .spill) }
        else { fitCuts?.check(text, width: min(width, textWidth(context, "MMMMM", chosen)), room: box.w, .squeezed) }  // not words: five wide letters
    }
    guard !drawsNothing else { return }
    let (placed, flags) = placedText(box, flags)
    var rect = placed.rect
    let units = gdiUnits(text) + [0]
    DrawThemeTextEx(theme, context, 0, 0, units, -1, DWORD(flags | DT_NOCLIP | DT_SINGLELINE | DT_NOPREFIX), &rect, &options)
}

/// Text wrapped at word breaks inside `box` and centred in it vertically, as SwiftUI wraps a `Text` that does not fit
/// (DrawText centres vertically only on a single line, so the wrapped height is measured first).
func drawWrapped(_ context: HDC?, _ text: String, _ chosen: HFONT?, _ box: Box, _ colour: UInt32, centred: Bool = true,
                 align: Int32 = DT_LEFT) {
    // A word longer than the box is not broken: it runs past the box's edge.
    if fitCuts != nil {
        let size = wrappedSize(context, text, chosen, width: box.w)
        fitCuts?.check(text, width: size.w, room: box.w, .word)
        fitCuts?.check(text, width: size.h, room: box.h + 1, .tall)
    }
    guard !drawsNothing else { return }
    let units = gdiUnits(text) + [0]
    let height = wrappedHeight(context, text, chosen, width: box.w)
    // Its own letters, whoever measured last: a height already known selects none (T261).
    SelectObject(context, chosen)
    let top = centred ? box.y + max(0, (box.h - height) / 2) : box.y
    var options = DTTOPTS()
    options.dwSize = DWORD(MemoryLayout<DTTOPTS>.size)
    options.dwFlags = DWORD(DTT_COMPOSITED | DTT_TEXTCOLOR)
    options.crText = (colour & 0xFF) << 16 | (colour & 0xFF00) | (colour >> 16) & 0xFF
    let (placed, flags) = placedText(Box(x: box.x, y: top, w: box.w, h: min(height, box.h)), align)
    var rect = placed.rect
    DrawThemeTextEx(theme, context, 0, 0, units, -1, DWORD(flags | DT_WORDBREAK | DT_NOCLIP | DT_NOPREFIX), &rect, &options)
}

/// The height in pixels `text` takes wrapped at word breaks in `width` pixels.
func wrappedHeight(_ context: HDC?, _ text: String, _ chosen: HFONT?, width: Double) -> Double {
    wrappedSize(context, text, chosen, width: width).h
}

/// The pixels `text` takes wrapped at word breaks in `width` pixels: wider than `width` when a word is (GDI breaks
/// only at spaces and never inside a word).
func wrappedSize(_ context: HDC?, _ text: String, _ chosen: HFONT?, width: Double) -> (w: Double, h: Double) {
    if let known = measuredOnce?[MeasuredText(text: text, font: chosen, width: width)] { return known }
    SelectObject(context, chosen)
    var units = gdiUnits(text) + [0]
    var measured = RECT(left: 0, top: 0, right: Int32(width.rounded()), bottom: 0)
    DrawTextW(context, &units, -1, &measured, UINT(DT_CALCRECT | DT_WORDBREAK | DT_LEFT | DT_NOPREFIX))
    let size = (w: Double(measured.right - measured.left), h: Double(measured.bottom - measured.top))
    measuredOnce?[MeasuredText(text: text, font: chosen, width: width)] = size
    return size
}

/// The width `drawTracked` takes for `text`, in pixels: its letters one by one, `tracking` between them; the whole
/// text's width when it is drawn whole (`captionDrawnWhole`).
func trackedTextWidth(_ context: HDC?, _ text: String, _ chosen: HFONT?, tracking: Double) -> Double {
    if captionDrawnWhole(text) { return textWidth(context, text, chosen) }
    return trackedTextWidth(text.map { textWidth(context, String($0), chosen) }, tracking: tracking)
}

private func trackedTextWidth(_ letters: [Double], tracking: Double) -> Double {
    letters.reduce(0, +) + tracking * Double(max(letters.count - 1, 0))
}

/// Capitals with letter spacing, as the Mac's small captions (`.tracking(1.5)`); GDI has no tracking, so each letter is
/// drawn on its own. Centred on `centreX` when given, else from `x`.
func drawTracked(_ context: HDC?, _ text: String, _ chosen: HFONT?, x: Double, centreX: Double? = nil, y: Double,
                 h: Double, tracking: Double, room: Double? = nil, _ colour: UInt32) {
    // Joined scripts (Arabic, Hindi, Thai...) lose their shaping drawn one letter at a time, and on a mirrored page the
    // letters would stand in reverse: the caption is drawn whole, untracked, as the Mac's `captionTracking` leaves it.
    if captionDrawnWhole(text) {
        let width = textWidth(context, text, chosen) + 2
        if let room { fitCuts?.check(text, width: width - 2, room: room, .caption) }
        let box = Box(x: centreX.map { $0 - width / 2 } ?? x, y: y, w: width, h: h)
        drawText(context, text, chosen, box, (centreX == nil ? DT_LEFT : DT_CENTER) | DT_VCENTER, colour)
        return
    }
    let letters = text.map(String.init)
    let widths = letters.map { textWidth(context, $0, chosen) }
    let total = trackedTextWidth(widths, tracking: tracking)
    if let room { fitCuts?.check(text, width: total, room: room, .caption) }
    var left = centreX.map { $0 - total / 2 } ?? x
    for (letter, width) in zip(letters, widths) {
        drawText(context, letter, chosen, Box(x: left, y: y, w: width + 2, h: h), DT_LEFT | DT_VCENTER, colour)
        left += width + tracking
    }
}

/// Draws into a fresh zeroed bitmap the size of the window's client area, then copies it to the window.
func paintOnGlass(_ window: HWND, _ draw: (HDC?, GlassPixels) -> Void) {
    var paint = PAINTSTRUCT()
    let target = BeginPaint(window, &paint)
    var area = RECT()
    GetClientRect(window, &area)
    let w = area.right - area.left, h = area.bottom - area.top
    var info = BITMAPINFO()
    info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
    info.bmiHeader.biWidth = w
    info.bmiHeader.biHeight = -h
    info.bmiHeader.biPlanes = 1
    info.bmiHeader.biBitCount = 32
    info.bmiHeader.biCompression = DWORD(BI_RGB)
    var bits: UnsafeMutableRawPointer?
    let memory = CreateCompatibleDC(target)
    // A DC made from a mirrored window's DC is mirrored too, and GDI would turn the already mirrored text back.
    SetLayout(memory, 0)
    let bitmap = CreateDIBSection(target, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0)
    let previous = SelectObject(memory, bitmap)
    // A right-to-left window (WS_EX_LAYOUTRTL) mirrors its mouse and its buttons' places by itself; its pixels and
    // text are mirrored here, so the bitmap is already as seen and is copied without Windows turning it again.
    let mirrored = GetWindowLongPtrW(window, GWL_EXSTYLE) & LONG_PTR(WS_EX_LAYOUTRTL) != 0
    if let bits, w > 0, h > 0 {
        paintMirror = mirrored ? MirrorMap(width: w) : nil
        draw(memory, GlassPixels(pixels: bits.bindMemory(to: UInt32.self, capacity: Int(w * h)), width: w, height: h))
        paintMirror = nil
    }
    BitBlt(target, 0, 0, w, h, memory, 0, 0, DWORD(SRCCOPY) | (mirrored ? DWORD(NOMIRRORBITMAP) : 0))
    SelectObject(memory, previous)
    DeleteObject(bitmap)
    DeleteDC(memory)
    EndPaint(window, &paint)
}

/// Windows 11 glass on a popup: the frame extended over the whole client area, dark mode, DWM's round corners and the
/// Acrylic backdrop. Returns DWM's answers (0 = S_OK) for a log.
func makeGlass(_ window: HWND) -> [String] {
    var results: [String] = []
    var margins = MARGINS(cxLeftWidth: -1, cxRightWidth: -1, cyTopHeight: -1, cyBottomHeight: -1)
    results.append("extend=\(DwmExtendFrameIntoClientArea(window, &margins))")
    var dark: Int32 = 1       // DWMWA_USE_IMMERSIVE_DARK_MODE = 20
    results.append("dark=\(DwmSetWindowAttribute(window, 20, &dark, 4))")
    var corners: Int32 = 2    // DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWCP_ROUND = 2
    results.append("round=\(DwmSetWindowAttribute(window, 33, &corners, 4))")
    var backdrop: Int32 = 3   // DWMWA_SYSTEMBACKDROP_TYPE = 38, DWMSBT_TRANSIENTWINDOW = 3 (Acrylic)
    results.append("acrylic=\(DwmSetWindowAttribute(window, 38, &backdrop, 4))")
    return results
}

/// The strip's background is the desktop photo behind it, under a 4 % dark tint (owner, 2026-11-21: "the
/// background should be the photo's colour", "let it take the background colour entirely", then "remove this colour,
/// let it take the normal background colour, opacity level 4"); the label at its end lies on frosted glass (T219,
/// `StripGlass`). Windows' documented backdrops (Mica, Acrylic) carry a fixed grey tint in dark mode, so this uses the accent
/// policy taskbar tools use (`SetWindowCompositionAttribute`, user32, undocumented but stable since Windows 10); if it is
/// missing, the strip falls back to the documented Acrylic. `--accent <state> <tint %>` tries other settings. The strip
/// is square: it runs edge to edge.
func makeWallpaperGlass(_ window: HWND) -> [String] {
    var results: [String] = []
    var corners: Int32 = 1    // DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWCP_DONOTROUND = 1
    results.append("square=\(DwmSetWindowAttribute(window, 33, &corners, 4))")
    // Without the frame over the client area the bitmap's clear pixels show black (measured: 6,7,9 over a 142,159,195 sky).
    var margins = MARGINS(cxLeftWidth: -1, cxRightWidth: -1, cyTopHeight: -1, cyBottomHeight: -1)
    results.append("extend=\(DwmExtendFrameIntoClientArea(window, &margins))")
    typealias SetComposition = @convention(c) (HWND?, UnsafeMutableRawPointer?) -> Int32
    guard let user32 = GetModuleHandleW(wideForever("user32.dll")),
          let address = GetProcAddress(user32, "SetWindowCompositionAttribute") else {
        return results + makeGlass(window).map { "fallback-" + $0 }
    }
    let setComposition = unsafeBitCast(address, to: SetComposition.self)
    // AccentState 2 = ACCENT_ENABLE_TRANSPARENTGRADIENT; GradientColor is 0xAABBGGRR, black at the tint's alpha.
    // Measured on the laptop: AccentFlags 0 drew a flat pale colour instead of the photo; flags 2 shows the photo itself
    // (strip 153,168,198 against 165,176,201 just below it); the blur states 3 and 4 drew black on this popup.
    var state: UInt32 = 2, tintPercent = 4.0
    if let index = arguments.firstIndex(of: "--accent"), index + 2 < arguments.count,
       let s = UInt32(arguments[index + 1]), let t = Double(arguments[index + 2]) { state = s; tintPercent = t }
    let alpha = UInt32((tintPercent / 100 * 255).rounded())
    var policy: [UInt32] = [state, 2, alpha << 24, 0]   // AccentFlags 2: use GradientColor
    let applied = policy.withUnsafeMutableBytes { bytes -> Int32 in
        // WINDOWCOMPOSITIONATTRIBDATA: Attrib (19 = WCA_ACCENT_POLICY), the data pointer, its size.
        var data: (UInt32, UInt32, UnsafeMutableRawPointer?, Int) = (19, 0, bytes.baseAddress, bytes.count)
        return withUnsafeMutableBytes(of: &data) { setComposition(window, $0.baseAddress) }
    }
    results.append("accent=\(applied) state=\(state) tint=\(tintPercent)%")
    return results
}

/// What the screen shows from `left` up to `right` in row `y`, 0xRRGGBB, or nil when it cannot be read (the lock screen, a permission prompt).
func screenRow(left: Int32, right: Int32, y: Int32) -> [UInt32]? {
    let w = right - left
    guard w > 0 else { return nil }
    let screen = GetDC(nil)
    defer { ReleaseDC(nil, screen) }
    var info = BITMAPINFO()
    info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
    info.bmiHeader.biWidth = w
    info.bmiHeader.biHeight = -1
    info.bmiHeader.biPlanes = 1
    info.bmiHeader.biBitCount = 32
    info.bmiHeader.biCompression = DWORD(BI_RGB)
    var bits: UnsafeMutableRawPointer?
    let memory = CreateCompatibleDC(screen)
    let bitmap = CreateDIBSection(screen, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0)
    let previous = SelectObject(memory, bitmap)
    defer { SelectObject(memory, previous); DeleteObject(bitmap); DeleteDC(memory) }
    guard BitBlt(memory, 0, 0, w, 1, screen, left, y, DWORD(SRCCOPY)), let bits else { return nil }
    let pixels = bits.bindMemory(to: UInt32.self, capacity: Int(w))
    return (0..<Int(w)).map { pixels[$0] & 0xFF_FFFF }
}

/// `--paint-selftest`: paints rounded fills and borders both ways - every pixel through `shade`, and the spans of
/// `shadeRounded` - over the same busy background and returns the largest difference in any channel (0-255). The
/// main window's speed-up must not change a pixel's look; exit code 0 or 1 (rounding) means it does not.
func paintSelftest() -> Int32 {
    let w: Int32 = 260, h: Int32 = 200
    let a = UnsafeMutablePointer<UInt32>.allocate(capacity: Int(w * h)), b = UnsafeMutablePointer<UInt32>.allocate(capacity: Int(w * h))
    defer { a.deallocate(); b.deallocate() }
    for index in 0..<Int(w * h) { a[index] = UInt32(truncatingIfNeeded: index &* 2_654_435_761) | 0x8000_0000 }
    b.update(from: a, count: Int(w * h))
    let slow = GlassPixels(pixels: a, width: w, height: h), fast = GlassPixels(pixels: b, width: w, height: h)
    let boxes = [Box(x: 10.3, y: 12.7, w: 180.4, h: 90.2), Box(x: 0, y: 0, w: 260, h: 200), Box(x: 40.5, y: 150.25, w: 96, h: 28),
                 Box(x: 200.6, y: 20.1, w: 30, h: 160.8)]
    for (index, box) in boxes.enumerated() {
        let radius = [20.0, 0, 14, 6][index], alpha = [0.06, 0.35, 0.16, 0.9][index]
        slow.shade(box, Ink.cyan) { x, y in alpha * min(max(0.5 - GlassPixels.roundedDistance(x, y, box, radius), 0), 1) }
        fast.fillRounded(box, radius: radius, Ink.cyan, alpha: alpha)
        for line in [1.0, 2.5] {
            slow.shade(box, Ink.red) { x, y in
                let d = GlassPixels.roundedDistance(x, y, box, radius)
                return alpha * min(max(line / 2 + 0.5 - abs(d + line / 2), 0), 1)
            }
            fast.strokeRounded(box, radius: radius, Ink.red, alpha: alpha, lineWidth: line)
        }
    }
    var worst: Int32 = 0
    for index in 0..<Int(w * h) {
        for shift: UInt32 in [0, 8, 16, 24] {
            worst = max(worst, abs(Int32((a[index] >> shift) & 0xFF) - Int32((b[index] >> shift) & 0xFF)))
        }
    }
    return max(worst, dockSelftest(a, b, width: w))
}

/// The strip's dock at each scale of Windows': a row's run against its pixels one by one, and the rows above and under the dock untouched, since the photo
/// behind the strip is read there (T223, D8). 255 when one of those is not.
func dockSelftest(_ a: UnsafeMutablePointer<UInt32>, _ b: UnsafeMutablePointer<UInt32>, width w: Int32) -> Int32 {
    var worst: Int32 = 0
    for scale in [1.0, 1.25, 1.5, 1.75, 2] {
        func scaled(_ points: Int32) -> Int32 { Int32((Double(points) * scale).rounded()) }
        let h = scaled(rowHeight) + 2 * scaled(padY), inset = scaled(dockInset), count = Int(w * h)
        for index in 0..<count { a[index] = UInt32(truncatingIfNeeded: index &* 2_654_435_761) | 0xFF00_0000 }
        b.update(from: a, count: count)
        let ground = (0..<count).map { a[$0] }
        let slow = GlassPixels(pixels: a, width: w, height: h), fast = GlassPixels(pixels: b, width: w, height: h)
        let dock = Box(x: 12.5, y: Double(inset), w: Double(w) - 30, h: Double(h - 2 * inset))
        let colour = { (x: Int32) in UInt32(truncatingIfNeeded: Int(x) &* 40_503) & 0xFF_FFFF }
        slow.frost(dock, colour, edge: 0.5, lineWidth: scale, byPixel: true)
        fast.frost(dock, colour, edge: 0.5, lineWidth: scale)
        for index in 0..<count {
            let row = Int32(index) / w
            if row == 0 || row == h - 1, b[index] != ground[index] { return 255 }
            for shift: UInt32 in [0, 8, 16] { worst = max(worst, abs(Int32((a[index] >> shift) & 0xFF) - Int32((b[index] >> shift) & 0xFF))) }
        }
    }
    return worst
}
