// T201: keeps the strip's band clear of title bars - reads each shown top-level window for `StripBand`, and moves the
// one it names down to the work area's top, without sizing, reordering or activating it.
import PulseCore
import WinSDK

public enum BandKeeper {
    /// What `StripBand` needs of `window`; nil for a window not on screen (hidden, cloaked on another desktop, a child).
    /// Coordinates are physical pixels: the caller is per-monitor DPI aware, as Steinra is.
    public static func seen(_ window: HWND) -> StripBand.Seen? {
        guard IsWindowVisible(window), GetAncestor(window, UINT(GA_ROOT)) == window else { return nil }
        var cloaked: DWORD = 0
        // DWMWA_CLOAKED = 14: a window on another virtual desktop, or a Store app's hidden frame.
        if DwmGetWindowAttribute(window, 14, &cloaked, DWORD(MemoryLayout<DWORD>.size)) == S_OK, cloaked != 0 { return nil }
        var frame = RECT()
        // DWMWA_EXTENDED_FRAME_BOUNDS = 9: the frame as drawn, without the invisible resize border GetWindowRect adds.
        guard DwmGetWindowAttribute(window, 9, &frame, DWORD(MemoryLayout<RECT>.size)) == S_OK else { return nil }
        let style = UInt32(bitPattern: GetWindowLongW(window, GWL_STYLE))
        let extended = UInt32(bitPattern: GetWindowLongW(window, GWL_EXSTYLE))
        let caption = UInt32(WS_CAPTION), sizing = UInt32(WS_THICKFRAME)
        return StripBand.Seen(
            frame: StripBand.Box(left: frame.left, top: frame.top, right: frame.right, bottom: frame.bottom),
            restored: !IsZoomed(window) && !IsIconic(window),
            movable: style & caption == caption || style & sizing != 0,
            placedOnPurpose: extended & UInt32(WS_EX_TOPMOST | WS_EX_TOOLWINDOW) != 0)
    }

    /// Moves `window` down to the work area's top when `StripBand` says it lies under the band and `moves` allows it.
    @discardableResult
    public static func keepClear(_ window: HWND, band: StripBand.Box, work: StripBand.Box, moves: inout StripBand.Moves,
                                 now: Double) -> Bool {
        guard let seen = seen(window), let top = StripBand.newTop(seen, band: band, work: work) else { return false }
        // Mid-drag the window passes through the band (measured: its top at 12 px of 24 while the cursor was above):
        // it is judged where it is dropped, never pulled out of the owner's hand.
        guard !inMoveOrSize(window) else { return false }
        guard moves.mayMove(UInt(bitPattern: Int(bitPattern: UnsafeRawPointer(window))), now: now) else { return false }
        var place = RECT()
        guard GetWindowRect(window, &place) else { return false }
        // SetWindowPos takes the window's rectangle with its invisible border: move it by the frame's distance.
        return SetWindowPos(window, nil, place.left, place.top + (top - seen.frame.top), 0, 0,
                            UINT(SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER))
    }

    /// Whether the window's thread is in a move or size loop (GUI_INMOVESIZE).
    public static func inMoveOrSize(_ window: HWND) -> Bool {
        let thread = GetWindowThreadProcessId(window, nil)
        var info = GUITHREADINFO()
        info.cbSize = DWORD(MemoryLayout<GUITHREADINFO>.size)
        return thread != 0 && GetGUIThreadInfo(thread, &info) && info.flags & DWORD(GUI_INMOVESIZE) != 0
    }

    /// Every shown top-level window, top first, but those of process `own` (Steinra's strip and preview sit in the band
    /// on purpose, its main window is placed by Steinra). Returns how many were moved.
    public static func sweep(band: StripBand.Box, work: StripBand.Box, moves: inout StripBand.Moves, now: Double,
                             own: DWORD) -> Int {
        var windows: [HWND] = []
        var next = GetTopWindow(nil)
        while let window = next {
            var pid: DWORD = 0
            GetWindowThreadProcessId(window, &pid)
            if pid != own, IsWindowVisible(window) { windows.append(window) }
            next = GetWindow(window, UINT(GW_HWNDNEXT))
        }
        return windows.filter { keepClear($0, band: band, work: work, moves: &moves, now: now) }.count
    }
}
