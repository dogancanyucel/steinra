// The order of a window's child windows (T51-tab). Windows walks siblings in their Z-order, top first, for the dialog
// manager's Tab order and for UI Automation's reading order; a child is made at the bottom, so a button made after the
// first paint (a row that came with a worker's read) went after everything drawn below it.
import WinSDK

public enum WindowOrder {
    /// Puts sibling windows in this order, top first, without moving, sizing, showing or repainting any of them.
    public static func arrange(_ windows: [HWND]) {
        var previous: HWND?  // nil is HWND_TOP: the first goes to the top
        for window in windows {
            SetWindowPos(window, previous, 0, 0, 0, 0,
                         UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOREDRAW | SWP_NOOWNERZORDER))
            previous = window
        }
    }

    /// Where an always-on-top bar goes while Windows reports a full-screen program on its screen (ABN_FULLSCREENAPP):
    /// under every window, still shown - the program covers it, but a click-through full-screen layer Windows reports the
    /// same way (an agent's control frame, a screen-share border, a game overlay) leaves it in sight. Hiding it there
    /// lost the strip for as long as such a layer stayed (measured 2026-12-06: the computer-use frame, foreground
    /// Steinra's own window). Microsoft's AppBar sample does the same: HWND_BOTTOM while open, HWND_TOPMOST after.
    public static func barPlace(fullScreenOpen open: Bool) -> HWND? { HWND(bitPattern: open ? 1 : -1) }

    /// Moves `bar` to `barPlace(fullScreenOpen:)` without moving, sizing or activating it.
    public static func stepAside(_ bar: HWND, fullScreenOpen open: Bool) {
        SetWindowPos(bar, barPlace(fullScreenOpen: open), 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE))
    }

    /// The child windows of `parent`, top first.
    public static func children(of parent: HWND) -> [HWND] {
        var out: [HWND] = []
        var child = GetWindow(parent, UINT(GW_CHILD))
        while let next = child {
            out.append(next)
            child = GetWindow(next, UINT(GW_HWNDNEXT))
        }
        return out
    }
}
