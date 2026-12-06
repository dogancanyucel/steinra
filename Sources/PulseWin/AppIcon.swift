// Steinra's icon for its windows (T80, owner 2026-11-27: the Mac's Cairn-style S). Steinra.res carries
// Resources/AppIcon.ico as icon 1 with its eight sizes (16-256 px); LoadIconW would always take the 32 px one and
// leave Windows to shrink it for the title bar and the taskbar, so each use asks for its own size at the DPI it is
// drawn at, and Windows picks the nearest image.
import WinSDK

/// Icon 1 at `size` pixels; nil when the resource is missing (a build without Steinra.res).
func steinraIcon(size: Int32) -> HICON? {
    // IMAGE_ICON; no LR_SHARED, so the caller owns the handle.
    LoadImageW(GetModuleHandleW(nil), UnsafePointer<WCHAR>(bitPattern: 1), UINT(IMAGE_ICON), size, size, 0)
        .map { HICON(OpaquePointer($0)) }
}

/// The big (Alt+Tab, taskbar) and small (title bar) icon sizes at `dpi`.
func steinraIconSizes(dpi: UINT) -> (big: Int32, small: Int32) {
    (GetSystemMetricsForDpi(SM_CXICON, dpi), GetSystemMetricsForDpi(SM_CXSMICON, dpi))
}

// Touched only on the UI thread (WM_DPICHANGED), as State.swift's globals are.
nonisolated(unsafe) private var windowIcons: [HICON] = []

/// Gives `window` the icon at `dpi`, after it moves to a monitor with another scale; the class icons were loaded at the
/// system DPI. The icons it replaces are freed.
func setSteinraIcons(_ window: HWND, dpi: UINT) {
    let sizes = steinraIconSizes(dpi: dpi)
    guard let big = steinraIcon(size: sizes.big), let small = steinraIcon(size: sizes.small) else { return }
    SendMessageW(window, UINT(WM_SETICON), WPARAM(ICON_BIG), LPARAM(Int(bitPattern: UnsafeRawPointer(big))))
    SendMessageW(window, UINT(WM_SETICON), WPARAM(ICON_SMALL), LPARAM(Int(bitPattern: UnsafeRawPointer(small))))
    windowIcons.forEach { DestroyIcon($0) }
    windowIcons = [big, small]
}
