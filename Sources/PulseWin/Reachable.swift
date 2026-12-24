// Drawn controls made reachable (DECISIONS 2026-11-22 T51 UI: "drawing never costs screen-reader access"). The strip's
// label and the preview's buttons are painted on glass, so Windows knows nothing of them. Over each one sits a native
// owner-drawn button that draws nothing (a plain push button paints itself on WM_SETTEXT and on focus without WM_PAINT -
// seen 2026-11-22 as a white button over the strip's label; an owner-drawn one hands every drawing to its parent's
// WM_DRAWITEM, which draws nothing): UI Automation reads it as a Button with its name and can press it (Invoke), the
// dialog manager puts it in the Tab order, Space and Enter press it, and a mouse click lands on it as before. The
// parent windows do not clip their children, so the glass painted under a button is what shows.
import PulseCore
import PulseWinProbes
import WinSDK

/// A drawn window's or button's name, worked out and given only when UI Automation asks (WM_GETTEXT /
/// WM_GETTEXTLENGTH). Working out the spoken label on every 2 s refresh - its numbers go through Foundation's
/// formatters - held the idle app at 0.42-0.47 % of a core, whether it was then written with SetWindowText or not;
/// worked out on request it is 0.12-0.17 % (5 runs, one at 0.32; measured 2026-11-22). A screen reader reads the
/// current words whenever it reads the name.
func answerText(_ text: String, _ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
    let units = Array(text.utf16)
    if message == UINT(WM_GETTEXTLENGTH) { return LRESULT(units.count) }
    guard wParam > 0, let buffer = UnsafeMutablePointer<WCHAR>(bitPattern: Int(lParam)) else { return 0 }
    let count = min(units.count, Int(wParam) - 1)
    for index in 0..<count { buffer[index] = units[index] }
    buffer[count] = 0
    return LRESULT(count)
}

/// The buttons each window holds, by control id, with the name each was last given.
nonisolated(unsafe) var reachable: [HWND: [Int32: (button: HWND, name: () -> String, place: RECT)]] = [:]

/// Each window's parts in drawn order with their buttons' places: a click is the last pressable one's there (`WindowOrder.passesOn`).
nonisolated(unsafe) var clickOrder: [HWND: [WindowOrder.Part]] = [:]

/// BN_CLICKED, BN_SETFOCUS and BN_KILLFOCUS: WinUser.h macros Swift does not import.
let buttonClicked: UINT = 0, buttonGotFocus: UINT = 6, buttonLostFocus: UINT = 7

/// The button paints nothing (the glass under it is the control's look); a right-click goes on to the parent, so the
/// strip's Open/Quit menu still opens over the label.
let silentButton: SUBCLASSPROC = { button, message, wParam, lParam, _, _ in
    switch message {
    case UINT(WM_ERASEBKGND):
        return 1
    case UINT(WM_PAINT):
        var paint = PAINTSTRUCT()
        BeginPaint(button, &paint)
        EndPaint(button, &paint)
        return 0
    case UINT(WM_PRINTCLIENT):
        return 0
    case UINT(WM_NCHITTEST):
        if let button, let parts = GetParent(button).flatMap({ clickOrder[$0] }), WindowOrder.passesOn(button, lParam, parts) { return LRESULT(HTTRANSPARENT) }
        return DefSubclassProc(button, message, wParam, lParam)
    case UINT(WM_LBUTTONDOWN), UINT(WM_LBUTTONDBLCLK), UINT(WM_LBUTTONUP):
        guard let button, WindowOrder.staysBehind(GetParent(button)) else { return DefSubclassProc(button, message, wParam, lParam) }
        return WindowOrder.quietClick(button, message, lParam)
    case UINT(WM_GETTEXT), UINT(WM_GETTEXTLENGTH):
        let name = GetParent(button).flatMap { reachable[$0]?[GetDlgCtrlID(button)]?.name() } ?? ""
        // Sent from another thread or process: UI Automation asking for a screen reader (WinButtonName, T102). Asked on
        // Steinra's own thread: the dialog manager looking for shortcut letters, which must find none.
        let fromReader = InSendMessageEx(nil) & DWORD(ISMEX_SEND) != 0
        return answerText(fromReader ? WinButtonName.forReader(name) : WinButtonName.literal(name), message, wParam, lParam)
    case UINT(WM_RBUTTONUP):
        var point = POINT(x: Int32(Int16(truncatingIfNeeded: lParam & 0xFFFF)),
                          y: Int32(Int16(truncatingIfNeeded: (lParam >> 16) & 0xFFFF)))
        let parent = GetParent(button)
        MapWindowPoints(button, parent, &point, 1)
        let packed = LPARAM(UInt32(UInt16(truncatingIfNeeded: point.x)) | UInt32(UInt16(truncatingIfNeeded: point.y)) << 16)
        return SendMessageW(parent, UINT(WM_RBUTTONUP), wParam, packed)
    default:
        return DefSubclassProc(button, message, wParam, lParam)
    }
}

/// Puts the button `id` of `parent` over `place` (client pixels) with `name`; nil hides it (a warning row that went
/// away). A button is made on its first call, hidden when it has no place yet: the Tab order is the order buttons are
/// made, so callers place every button on their first paint, in screen order, or arrange them afterwards
/// (`WindowOrder.arrange`, as the main window does). Moves and renames only on a change, so a 2 s repaint costs no
/// window work.
func placeReachable(on parent: HWND, id: Int32, place: RECT?, name: @escaping () -> String) {
    var buttons = reachable[parent] ?? [:]
    if buttons[id] == nil {
        let style = DWORD(WS_CHILD | WS_TABSTOP) | DWORD(BS_OWNERDRAW | BS_NOTIFY)
        let made = withWide("BUTTON") { kind in
            withWide("") { CreateWindowExW(0, kind, $0, style, 0, 0, 0, 0, parent, HMENU(bitPattern: Int(id)), GetModuleHandleW(nil), nil) }
        }
        guard let made else { return }
        SetWindowSubclass(made, silentButton, 1, 0)
        buttons[id] = (made, name, RECT())
    }
    guard var known = buttons[id] else { return }
    if let place {
        let moved = known.place.left != place.left || known.place.top != place.top
            || known.place.right != place.right || known.place.bottom != place.bottom
        if moved || !IsWindowVisible(known.button) {
            SetWindowPos(known.button, nil, place.left, place.top, place.right - place.left, place.bottom - place.top,
                         UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOREDRAW | SWP_SHOWWINDOW))
            known.place = place
        }
    } else if IsWindowVisible(known.button) {
        if GetFocus() == known.button { SetFocus(parent) }
        ShowWindow(known.button, SW_HIDE)
    }
    known.name = name  // worked out only when WM_GETTEXT asks (answerText)
    buttons[id] = known
    reachable[parent] = buttons
}

/// The control id of the focused button of `parent`, when the focus is on one of them.
func focusedReachable(in parent: HWND) -> Int32? {
    guard let focus = GetFocus() else { return nil }
    return reachable[parent]?.first { $0.value.button == focus }?.key
}

/// True once a key moved the focus in the open preview: the focus ring shows for the keyboard, never for the mouse
/// (Windows' own rule for focus rectangles).
nonisolated(unsafe) var keyboardCues = false
