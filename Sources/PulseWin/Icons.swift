// The rail's icons (PulseCore's LineIcon, the Mac's SF Symbols drawn by Steinra) painted on the glass. Each icon is
// worked out once per pixel size into an alpha mask and then only blended: working out the 14 icons' distances on
// every repaint would cost every 15 ms frame of the rail's opening, and every 5 s while the window is open.
import PulseCore
import WinSDK

nonisolated(unsafe) var iconMasks: [String: [Float]] = [:]

extension GlassPixels {
    /// `icon` in `colour`, `size` px square from the pixel at (x, y), rounded to whole pixels so the mask lands on
    /// the grid it was worked out on.
    func icon(_ icon: LineIcon, x: Double, y: Double, size: Double, _ colour: UInt32, alpha: Double = 1) {
        let pixels = Int(size.rounded())
        guard pixels > 0, !drawsNothing else { return }
        let key = "\(icon)-\(pixels)"
        let mask: [Float]
        if let known = iconMasks[key] {
            mask = known
        } else {
            mask = icon.mask(size: pixels)
            iconMasks[key] = mask
        }
        let left = Int32(x.rounded()), top = Int32(y.rounded())
        for row in 0..<pixels {
            for column in 0..<pixels {
                let cover = mask[row * pixels + column]
                if cover > 0 { blend(left + Int32(column), top + Int32(row), colour, Double(cover) * alpha) }
            }
        }
    }
}
