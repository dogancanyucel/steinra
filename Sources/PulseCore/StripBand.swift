/// T201 (owner 2026-12-20, his report: windows go under the top strip and he pulls them by their lower edge): the strip
/// is always on top, so a window whose title bar lies in its band cannot be grabbed. The shell keeps only maximized and
/// snapped windows out of the band; Windows' own Snap put the rest there (measured 2026-12-20: a window dragged into
/// the band is maximized, and its restore place is where the drag left it, 12 px down a 24 px band). Steinra moves such
/// a window down to the band's bottom, as the Mac's menu bar keeps every title bar below it.
public enum StripBand {
    /// A rectangle on screen, in physical pixels.
    public struct Box: Equatable, Sendable {
        public var left: Int32, top: Int32, right: Int32, bottom: Int32
        public init(left: Int32, top: Int32, right: Int32, bottom: Int32) {
            self.left = left; self.top = top; self.right = right; self.bottom = bottom
        }
    }

    /// What is read of a top-level window. `frame` is the visible frame (DWM's), without the invisible resize border.
    public struct Seen: Equatable, Sendable {
        public var frame: Box
        /// Neither maximized nor minimized: the shell places maximized windows itself, under the band.
        public var restored: Bool
        /// A title bar or a resize border (WS_CAPTION / WS_THICKFRAME): a window the owner moves by hand, not a
        /// borderless game, splash or menu.
        public var movable: Bool
        /// Always on top (another bar, an overlay, Steinra's preview) or a tool window: placed on purpose.
        public var placedOnPurpose: Bool
        public init(frame: Box, restored: Bool, movable: Bool, placedOnPurpose: Bool) {
            self.frame = frame; self.restored = restored; self.movable = movable; self.placedOnPurpose = placedOnPurpose
        }
    }

    /// The top a window's frame is moved to, or nil when it stays. Only a window whose top edge lies inside the band
    /// (from the band's top down to the work area's top) and that overlaps it sideways: a window on a screen above
    /// whose bottom dips into the band is not under it. `work` is the work area the reserved band leaves.
    public static func newTop(_ window: Seen, band: Box, work: Box) -> Int32? {
        guard band.bottom > band.top, work.top >= band.bottom, window.restored, window.movable, !window.placedOnPurpose
        else { return nil }
        let f = window.frame
        guard f.top >= band.top, f.top < work.top, f.right > band.left, f.left < band.right else { return nil }
        return work.top
    }

    /// A program that puts its window back into the band right after Steinra moved it means it to be there: after
    /// `giveUpAfter` quick returns in a row (each within `quickReturn` seconds of Steinra's last move, which the strip's
    /// 2 s sweep catches) the window is left there for `leftFor` seconds, so Steinra never fights a program. Only quick
    /// returns in a row count: the owner snapping and restoring a window again and again is never taken for a program
    /// (a minute-wide count left his window under the band after three restores, 2026-12-20). The pause ends because
    /// Windows gives a closed window's handle to a new one.
    public struct Moves: Sendable {
        public static let giveUpAfter = 3
        public static let quickReturn: Double = 3
        public static let leftFor: Double = 600
        /// Each window moved within `quickReturn`: when, and how many quick returns in a row led to it.
        var last: [UInt: (at: Double, quick: Int)] = [:]
        /// Windows left where their program put them, until when; only programs that fought back, a handful.
        var leftAlone: [UInt: Double] = [:]
        public init() {}

        /// Whether the window may be moved at `now` (seconds), recording the move when it may.
        public mutating func mayMove(_ id: UInt, now: Double) -> Bool {
            leftAlone = leftAlone.filter { now < $0.value }
            guard leftAlone[id] == nil else { return false }
            last = last.filter { now - $0.value.at < Self.quickReturn }
            let quick = last[id].map { $0.quick + 1 } ?? 0
            if quick >= Self.giveUpAfter {
                leftAlone[id] = now + Self.leftFor
                last[id] = nil
                return false
            }
            last[id] = (now, quick)
            return true
        }
    }
}
