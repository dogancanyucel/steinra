/// Where Windows draws Minimize, Maximize and Close over a window that has no title bar of its own, in client pixels as the page lays them out (from the right in a right-to-left language), and
/// which of them a point is on. With the window normal, Windows' own test of a point (`DwmDefWindowProc`) finds them; maximized it finds none, and the title band answered instead: none of the
/// three took a click (T325, measured 2026-12-26 point by point, and with a real press on Minimize).
public struct CaptionButtons: Equatable, Sendable {
    public enum Button: CaseIterable, Sendable { case minimize, maximize, close }

    public let x: Double, y: Double, w: Double, h: Double
    let scale: Double

    /// - left, top, right, bottom: `DWMWA_CAPTION_BUTTON_BOUNDS`, from the window's own corner. - side: the window's edge left of the client area. - clientTop: the client area's top, from the window's.
    /// Maximized, the window reaches past the screen by its frame, and the bounds are given as if it did not: the buttons lie at the client area's top there and are 2 points lower, and in a
    /// right-to-left language 2 points further in (their marks: 9 to 18 and not 10 to 19, 20 to 120 and not 18 to 118).
    public init?(left: Int32, top: Int32, right: Int32, bottom: Int32, side: Double, clientTop: Double, isMaximized: Bool, isMirrored: Bool, scale: Double) {
        guard right > left, bottom > top else { return nil }
        x = Double(left) - side - (isMaximized && isMirrored ? 2 * scale : 0)
        y = isMaximized ? 0 : Double(top) - clientTop
        w = Double(right - left)
        h = Double(bottom - top) - (isMaximized ? 2 * scale : 0)
        self.scale = scale
    }

    /// The button at a point of the client area. The bounds begin 6 points before Minimize; past Close there is only the window's edge, and it is Close's, as the screen's corner is.
    public func button(x px: Double, y py: Double) -> Button? {
        let each = (w - 6 * scale) / 3, from = x + 6 * scale
        guard each > 0, py >= y, py < y + h, px >= from else { return nil }
        return px < from + each ? .minimize : px < from + 2 * each ? .maximize : .close
    }
}
