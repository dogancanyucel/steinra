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

    /// One drawn part's button: its place on the parent, and whether a press on it does anything.
    public struct Part: Sendable {
        var id: Int32, place: RECT, pressable: Bool
        public init(id: Int32, place: RECT, pressable: Bool) { (self.id, self.place, self.pressable) = (id, place, pressable) }
    }

    /// Whose click it is: the last pressable part drawn at that point, as the eye has it; nil when only read ones are there.
    public static func pressed(at point: POINT, _ parts: [Part]) -> Int32? {
        parts.last { $0.pressable && $0.place.left <= point.x && point.x < $0.place.right && $0.place.top <= point.y && point.y < $0.place.bottom }?.id
    }

    /// Whether a button answers WM_NCHITTEST with HTTRANSPARENT, so that Windows asks the one under it. Windows gives a click to the top window,
    /// which is the part drawn FIRST: a heading as wide as the page took the clicks of the pills on it (History's 1 h / 6 h / 24 h), and a row
    /// those of its own button - the minus that takes a folder off Your folders ticked it for the clean-up instead (T223). The order itself
    /// stays as drawn: Tab and a screen reader follow it.
    /// - screenPoint: the message's lParam.
    public static func passesOn(_ button: HWND, _ screenPoint: LPARAM, _ parts: [Part]) -> Bool {
        guard let parent = GetParent(button) else { return false }
        var point = POINT(x: Int32(Int16(truncatingIfNeeded: screenPoint & 0xFFFF)), y: Int32(Int16(truncatingIfNeeded: (screenPoint >> 16) & 0xFFFF)))
        MapWindowPoints(nil, parent, &point, 1)  // knows a window mirrored for a right-to-left language, ScreenToClient does not
        return pressed(at: point, parts).map { $0 != GetDlgCtrlID(button) } ?? false
    }

    /// The strip's window: over the others, with no place in the taskbar or in Alt+Tab, and no click brings it to the front. A click on the label took the keyboard from
    /// the program he was in, and once a second one had closed the preview the strip kept it: what he typed went nowhere (T267; `focus-probe.ps1` clicks it).
    public static let stripStyle = DWORD(WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE)

    /// A click on a button of the strip, which leaves the focus where it is. Windows' own button takes the focus as it is pressed, and with it its window becomes the active
    /// one, whatever style that has: the strip had the keyboard after every click on its label (T267, tried live on build 1894). A press that ends beside the button is none.
    public static func quietClick(_ button: HWND, _ message: UINT, _ point: LPARAM) -> LRESULT {
        guard message == UINT(WM_LBUTTONUP) else { SetCapture(button); return 0 }
        guard GetCapture() == button else { return 0 }
        ReleaseCapture()
        var area = RECT()
        GetClientRect(button, &area)
        let x = Int32(Int16(truncatingIfNeeded: point & 0xFFFF)), y = Int32(Int16(truncatingIfNeeded: (point >> 16) & 0xFFFF))
        guard x >= 0, y >= 0, x < area.right, y < area.bottom, let parent = GetParent(button) else { return 0 }
        // BN_CLICKED is 0: the id alone.
        return SendMessageW(parent, UINT(WM_COMMAND), WPARAM(UInt16(truncatingIfNeeded: GetDlgCtrlID(button))), LPARAM(Int(bitPattern: button)))
    }

    /// Whether a window is one no click may bring to the front (`stripStyle`).
    public static func staysBehind(_ window: HWND?) -> Bool { window.map { DWORD(bitPattern: GetWindowLongW($0, GWL_EXSTYLE)) & DWORD(WS_EX_NOACTIVATE) != 0 } ?? false }

    /// Where an always-on-top bar goes while Windows reports a full-screen program on its screen (ABN_FULLSCREENAPP):
    /// under every window, still shown - the program covers it, but a click-through full-screen layer Windows reports the
    /// same way (an agent's control frame, a screen-share border, a game overlay) leaves it in sight. Hiding it there
    /// lost the strip for as long as such a layer stayed (measured 2026-12-06: the computer-use frame, foreground
    /// Steinra's own window). Microsoft's AppBar sample does the same: HWND_BOTTOM while open, HWND_TOPMOST after.
    public static func barPlace(fullScreenOpen open: Bool) -> HWND? { HWND(bitPattern: open ? 1 : -1) }

    /// Whether a full-screen program is open by what Windows says of notifications (`SHQueryUserNotificationState`): one holds them back (2) or has the screen to
    /// itself (3); they are shown, or it is his quiet hour (5, 6), so none does. A locked screen, presentation settings and any other answer say nothing of a
    /// window, and what was known stands.
    public static func fullScreenOpen(notificationState state: Int32, was: Bool) -> Bool {
        switch state {
        case 2, 3: true
        case 5, 6: false
        default: was
        }
    }

    /// Whether `bar` is what lies at the middle of `place`, in screen pixels: a window that covers it is found first, one that lets clicks through is not.
    public static func isInSight(_ bar: HWND, at place: RECT) -> Bool {
        guard let there = WindowFromPoint(POINT(x: (place.left + place.right) / 2, y: (place.top + place.bottom) / 2)) else { return false }
        return GetAncestor(there, UINT(GA_ROOT)) == bar
    }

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
