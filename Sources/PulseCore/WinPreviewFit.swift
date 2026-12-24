import Foundation

/// The Windows preview's pixels per point (T63): the screen's own scale, made smaller only when the whole panel would
/// not fit the room under the strip. Measured 2026-12-05 on the laptop at 150 %: the panel with its four laptop rows is
/// 729 points, 1094 px, on 1044 px of work area, and the placement clamped its top to y = -14, over the strip. A smaller
/// scale keeps every button on screen without a scroll bar in a panel the owner opens for one glance.
public enum WinPreviewFit {
    /// `dpiScale` is the screen's (GetDpiForWindow / 96); `points` the panel's height; `room` the work area's height in
    /// pixels; `gapPoints` the gap kept between the strip and the panel.
    public static func scale(dpiScale: Double, points: Double, room: Double, gapPoints: Double) -> Double {
        guard dpiScale > 0, points > 0, room > 0 else { return max(dpiScale, 1) }
        return min(dpiScale, room / (points + gapPoints))
    }

    /// The same for a panel whose height depends on the scale: GDI rounds each letter at each scale, and the smaller the panel is drawn, the wider its words are and
    /// the more lines they take. Game mode's frame was measured at 100 % and drawn at 89: a line that just fitted was two, over the list under it (T264).
    /// Only ever smaller, so that two scales never take turns.
    public static func scale(dpiScale: Double, room: Double, gapPoints: Double, points: (Double) -> Double) -> Double {
        var k = scale(dpiScale: dpiScale, points: points(dpiScale), room: room, gapPoints: gapPoints)
        for _ in 0..<5 {
            let next = scale(dpiScale: dpiScale, points: points(k), room: room, gapPoints: gapPoints)
            guard next < k - 0.002 else { break }
            k = next
        }
        return k
    }
}
