// Uninstall apps' search field (owner 2026-11-29: there was no way to search; the Mac's page has a SearchField).
// Windows' own EDIT control does the typing - input methods, paste, selection, undo and the screen reader's Edit role -
// with no border, inside the cut box UninstallPage draws, so the field reads as the page's own (ROG look, T88).
import PulseText
import PulseWinProbes
import WinSDK

/// The field's fill, opaque, the same colour the EDIT paints its own background with, so the two read as one field.
let searchFieldFill: UInt32 = Rog.raised
/// `searchFieldFill` as GDI's COLORREF, which holds blue in its low byte where Steinra's colours hold red.
let searchFieldBGR = COLORREF((searchFieldFill & 0xFF) << 16 | searchFieldFill & 0xFF00 | searchFieldFill >> 16 & 0xFF)
let searchFieldID = MainTarget.searchField.id
/// EN_CHANGE and EM_SETCUEBANNER: WinUser.h / CommCtrl.h macros Swift does not import.
let editChanged: UINT = 0x0300
let editSetCueBanner: UINT = 0x1501

nonisolated(unsafe) var searchField: HWND?
/// Where the program list drew the field's text area on its last paint (client pixels); nil while it is not drawn.
nonisolated(unsafe) var searchFieldPlace: RECT?
nonisolated(unsafe) var searchFieldShownAt: RECT?
nonisolated(unsafe) var searchFieldFont: HFONT?
nonisolated(unsafe) var searchFieldCue = ""
nonisolated(unsafe) let searchFieldBrush = CreateSolidBrush(searchFieldBGR)  // made once, kept for the run

/// After each paint of the main window: the field sits where the program list drew its capsule, and is hidden on every
/// other page, on a program's own page, on the leftovers view (T96: it hung over that view's heading) and while scrolled
/// under the title band.
func placeSearchField(_ window: HWND, showing: Bool) {
    guard showing, let place = searchFieldPlace else {
        if let field = searchField, IsWindowVisible(field) {
            if GetFocus() == field { SetFocus(window) }
            ShowWindow(field, SW_HIDE)
        }
        return
    }
    if searchField == nil {
        let style = DWORD(WS_CHILD | WS_TABSTOP) | DWORD(ES_AUTOHSCROLL)
        searchField = withWide("EDIT") { kind in
            // Starts with the search already chosen (a large file's Uninstall… sets it before the field exists, T97).
            withWide(uninstallSearch) { CreateWindowExW(DWORD(WS_EX_LAYERED), kind, $0, style, 0, 0, 0, 0, window,
                                           HMENU(bitPattern: Int(searchFieldID)), GetModuleHandleW(nil), nil) }
        }
        if let field = searchField {
            // Layered and fully opaque: composed as its own surface, so its GDI text and grey do not let the desktop
            // show through the glass (seen 2026-11-29 as a see-through box; Steinra.manifest declares the Windows 10
            // a layered child needs).
            SetLayeredWindowAttributes(field, 0, 255, DWORD(LWA_ALPHA))
            SendMessageW(field, UINT(EM_LIMITTEXT), 100, 0)  // a program's name, not a page
        }
    }
    guard let field = searchField else { return }
    let face = font(13, FW_NORMAL, Face.text, for: window)
    if face != searchFieldFont {
        searchFieldFont = face
        SendMessageW(field, UINT(WM_SETFONT), WPARAM(UInt(bitPattern: face)), 1)
    }
    let cue = t(.unSearchApps)
    if cue != searchFieldCue {
        searchFieldCue = cue
        withWide(cue) { _ = SendMessageW(field, editSetCueBanner, 1, LPARAM(Int(bitPattern: $0))) }  // shown while focused too
    }
    let moved = searchFieldShownAt.map { $0.left != place.left || $0.top != place.top || $0.right != place.right || $0.bottom != place.bottom } ?? true
    if moved || !IsWindowVisible(field) {
        SetWindowPos(field, nil, place.left, place.top, place.right - place.left, place.bottom - place.top,
                     UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW))
        searchFieldShownAt = place
    }
}

/// EN_CHANGE: the typed words filter the list at once.
func searchFieldChanged() {
    guard let field = searchField else { return }
    let length = Int(GetWindowTextLengthW(field))
    var buffer = [WCHAR](repeating: 0, count: length + 1)
    _ = GetWindowTextW(field, &buffer, Int32(buffer.count))
    uninstallSearch = String(decoding: buffer.prefix(length), as: UTF16.self)
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// WM_CTLCOLOREDIT: white words on the field's fill.
func searchFieldColours(_ context: HDC?) -> LRESULT {
    SetTextColor(context, COLORREF(Ink.white))
    SetBkColor(context, searchFieldBGR)
    return LRESULT(Int(bitPattern: UnsafeRawPointer(searchFieldBrush)))
}
