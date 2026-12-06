// PulseCore builds on Windows too, where Foundation carries CGRect and CGFloat; on the Mac CGRect's height, minX and
// maxY come from CoreGraphics, which Windows lacks (the merge of 2026-12-06 broke the Mac build without it).
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// T74: where the menu bar preview's window goes when its content changes height. SwiftUI's `MenuBarExtra` window
/// grows with the preview but never shrinks back (measured 2026-11-22: Optimize's list took it from 499 to 612 pt, and
/// after the list closed the window stayed 612 with the 499 pt panel centred in it — empty glass above and below, the
/// owner's photo). The window hangs from the menu bar, so its top edge stays put and only the bottom moves.
public enum PanelFit {
    /// The content rectangle (in screen coordinates, y up) for content `height` tall, or nil when the window already
    /// fits within half a point — so a redraw at the same size never moves the window.
    public static func contentRect(current: CGRect, height: CGFloat) -> CGRect? {
        guard height > 0, abs(current.height - height) >= 0.5 else { return nil }
        return CGRect(x: current.minX, y: current.maxY - height, width: current.width, height: height)
    }

    /// T101 (owner, 2026-12-06: the gamer frame pushed the preview off the bottom of the screen; it scrolls in its
    /// own frame, the main buttons fixed): the most a scrolling list may take — the screen's usable height less where
    /// the list starts (`top`, from the window's top), what sits under it (`below`) and `margin` — never under
    /// `listMinimum`, so a few lines always show. Built from things the list's own height does not move: one built from
    /// the preview's height chased itself and held Steinra at 100 % CPU (seen 2026-12-06).
    public static let listMinimum: CGFloat = 120
    public static func listRoom(screen: CGFloat, top: CGFloat, below: CGFloat, margin: CGFloat = 16) -> CGFloat {
        max(listMinimum, screen - top - below - margin)
    }
}
