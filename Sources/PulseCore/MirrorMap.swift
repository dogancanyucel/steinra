/// Where a right-to-left page's drawing lands (T51 Windows, DECISIONS "T51 right-to-left on Windows"). Pages are laid
/// out left to right; for Arabic, Hebrew, Persian and the other right-to-left languages each pixel and each text box is
/// placed mirrored across the bitmap, as the Mac mirrors its windows from the root. A chart or a ring gauge is kept
/// left to right inside its own box (the Mac does not flip shapes): that box moves to the mirrored place, its contents
/// do not turn round.
public struct MirrorMap: Equatable, Sendable {
    /// The bitmap's width in pixels.
    public let width: Int32
    /// The logical pixels `from..<to` drawn left to right at the box's mirrored place; nil mirrors everything.
    public private(set) var kept: Range<Int32>?

    public init(width: Int32) { self.width = width }

    /// The same map with `range` kept left to right; one already kept stays (a gauge inside a kept chart).
    public func keeping(_ range: Range<Int32>) -> MirrorMap {
        var map = self
        if map.kept == nil { map.kept = range }
        return map
    }

    /// Whether text placed now reads right to left with its alignment turned: not inside a kept box.
    public var turnsText: Bool { kept == nil }

    /// Where logical pixel column `x` lands.
    public func pixel(_ x: Int32) -> Int32 {
        if let kept, kept.contains(x) { return width - kept.upperBound + (x - kept.lowerBound) }
        return width - 1 - x
    }

    /// Where the logical run of columns `from...through` lands, lowest column first.
    public func span(_ from: Int32, _ through: Int32) -> (Int32, Int32) {
        let a = pixel(from), b = pixel(through)
        return (min(a, b), max(a, b))
    }

    /// The logical columns whose pixels land in pixel columns `from...through`, as one run holding them all: `pixel`'s
    /// inverse, for a loop over a bitmap that holds only part of the window. `span` is its own inverse only while
    /// nothing is kept: a part paint of the Laptop page's kept GPU line ran over the wrong columns and drew the line's
    /// run in the wrong place on a mirrored window (a part-paint check read 137, 2026-11-29; part paints left with T91).
    public func logicalSpan(_ from: Int32, _ through: Int32) -> (Int32, Int32) {
        var lo = width - 1 - through, hi = width - 1 - from
        if let kept {
            let start = width - kept.upperBound, end = width - kept.lowerBound - 1  // where the kept box lands
            if from <= end, through >= start {
                lo = min(lo, kept.lowerBound + max(from, start) - start)
                hi = max(hi, kept.lowerBound + min(through, end) - start)
            }
        }
        return (lo, hi)
    }

    /// Where a box `x..<x + w` (pixels) lands: its new left edge.
    public func left(_ x: Double, width w: Double) -> Double {
        if let kept, Double(kept.lowerBound) <= x, x < Double(kept.upperBound) {
            return Double(width - kept.upperBound) + (x - Double(kept.lowerBound))
        }
        return Double(width) - x - w
    }
}
