// Steinra's macOS menu bar on Windows (DECISIONS 2026-11-21 T63). A clear strip along the top edge of the screen,
// reserved through the shell's AppBar interface so maximized windows open below it and nothing covers their buttons
// (owner: "let the top strip stay like a dock and windows open below it"), with the Mac's label at its right end in one
// row - the shared `MenuLabel`, so its words and numbers are the Mac's in every language - turning into a red pill while
// something needs him (the Mac's T24 rule). A click on the label opens the Mac's preview under it (Preview.swift); a
// right-click offers Open and Quit. It stays when the main window closes and steps aside for full-screen apps.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

let refreshTimer: UINT_PTR = 1
let exitTimer: UINT_PTR = 2
/// `--crash-after`'s timer: a real crash, which only Windows' restart can follow.
let crashTimer: UINT_PTR = 7
let menuOpen: UINT_PTR = 10, menuQuit: UINT_PTR = 11
/// The label's reachable button (Reachable.swift): a screen reader's Invoke or a click on it opens the preview.
let labelButtonID: Int32 = 20
let appBarMessage = UINT(WM_APP) + 2
/// A second Steinra launched while this one runs posts this to the strip and quits (main.swift): open the main window.
let showMainMessage = RegisterWindowMessageW(wideForever("SteinraShowMain"))  // not words: a message's name
/// The label's distance from the strip's right end, in points.
let stripMargin: Int32 = 10

nonisolated(unsafe) var registeredAppBar = false
/// Where the label sits inside the strip, in the strip's pixels; set by each paint.
nonisolated(unsafe) var labelArea = RECT()
/// The label's text colour on the clear strip: white on a dark photo, near-black on a light one (as macOS does).
nonisolated(unsafe) var labelInk = Ink.white
nonisolated(unsafe) var backgroundLuminance: Double?
nonisolated(unsafe) var placedHeight: Int32 = 0
/// Windows' last ABN_FULLSCREENAPP for the strip's screen: true while it reports a full-screen program there.
nonisolated(unsafe) var fullScreenOpen = false

// MARK: - Layout: the shared label's parts, in one row

/// One piece of a part: text, or one of the RAM dots (used = filled, free = ring on red, green disc on glass).
enum Piece { case text(String), usedDot, freeDot }

func labelFont(for window: HWND? = strip) -> HFONT? { font(12, FW_BOLD, for: window) }

/// The label's parts as drawn pieces; the RAM pair carries its two dots, as on the Mac.
func labelPieces(_ label: MenuLabel) -> [[Piece]] {
    label.parts.map { part in
        switch part {
        case .ram(let used, let free): [.usedDot, .text(used + "/"), .freeDot, .text(free)]
        case .text(let text): [.text(text)]
        }
    }
}

/// Points at 100 %: a dot's width with its gap, the gap before the free dot, the gap between two values (the Mac
/// label's two spaces), the padding and the row height - one row in a 24 pt strip, as the macOS menu bar.
let dotSize: Int32 = 8, dotGap: Int32 = 4, freeDotGap: Int32 = 3, valueGap: Int32 = 9
let padX: Int32 = 9, padY: Int32 = 4, rowHeight: Int32 = 16

/// Widths are at `window`'s scale: the strip's, or the main window's for Settings' copy of the label.
func pieceWidth(_ piece: Piece, _ context: HDC?, on window: HWND? = strip) -> Int32 {
    switch piece {
    case .usedDot, .freeDot: return scaled(dotSize + dotGap, for: window)
    case .text(let text): return Int32(textWidth(context, text, labelFont(for: window)))
    }
}

func partWidth(_ part: [Piece], _ context: HDC?, on window: HWND? = strip) -> Int32 {
    var total: Int32 = 0
    for (index, piece) in part.enumerated() {
        total += pieceWidth(piece, context, on: window)
        if index + 1 < part.count, case .freeDot = part[index + 1] { total += scaled(freeDotGap, for: window) }
    }
    return total
}

/// The label's own size (the pill's size on a warning); the strip is as tall as it. One row (owner, 2026-11-21: "bring
/// it down to one row, it should not take much space"): the Mac's two-row split would make the strip twice as tall.
func labelSize(_ parts: [[Piece]], on window: HWND? = strip) -> SIZE {
    let context = GetDC(window)
    let gap = scaled(valueGap, for: window)
    let width = parts.map { partWidth($0, context, on: window) }.reduce(0, +) + gap * Int32(max(parts.count - 1, 0))
    ReleaseDC(window, context)
    return SIZE(cx: width + scaled(padX, for: window) * 2, cy: scaled(rowHeight, for: window) + scaled(padY, for: window) * 2)
}

func paintStrip(_ window: HWND) {
    let label = menuLabel
    let parts = labelPieces(label)
    defer { placeReachable(on: window, id: labelButtonID, place: labelArea) { menuLabel.spoken(for: .windows) } }
    paintOnGlass(window) { context, canvas in
        let size = labelSize(parts)
        let right = canvas.width - scaled(stripMargin, for: window)
        labelArea = RECT(left: right - size.cx, top: 0, right: right, bottom: canvas.height)
        let warn = !label.warnings.isEmpty
        // The red pill sits behind the label alone, as the Mac's does in its menu bar; inset so the strip shows around it.
        if warn {
            let inset = Double(scaled(2, for: window))
            canvas.fillRounded(Box(x: Double(labelArea.left), y: inset, w: Double(size.cx), h: Double(canvas.height) - 2 * inset),
                               radius: Double(scaled(6, for: window)), Ink.pill, alpha: 1)
        }
        drawLabelPieces(parts, context, canvas, left: labelArea.left, top: 0, warn: warn, ink: labelInk, on: window)
    }
}

/// The label's dots and words from `left`, `top` (the pill's corner, in `window`'s pixels): the strip draws it, and
/// Settings draws the same label as it is now.
func drawLabelPieces(_ parts: [[Piece]], _ context: HDC?, _ canvas: GlassPixels, left: Int32, top: Int32, warn: Bool,
                     ink: UInt32, on window: HWND?) {
    let rowH = scaled(rowHeight, for: window)
    let radius = Double(scaled(dotSize, for: window)) / 2
    let y = top + scaled(padY, for: window)
    var x = left + scaled(padX, for: window)
    for part in parts {
        for (index, piece) in part.enumerated() {
            let width = pieceWidth(piece, context, on: window)
            let centreY = Double(y) + Double(rowH) / 2
            switch piece {
            case .usedDot:
                canvas.dot(cx: Double(x) + radius, cy: centreY, radius: radius, warn ? Ink.white : Ink.pill)
            case .freeDot:
                // On the red pill the free dot is a ring, as on the owner's Mac; on glass a green disc.
                canvas.dot(cx: Double(x) + radius, cy: centreY, radius: radius, warn ? Ink.white : Ink.green,
                           stroke: warn ? Double(scaled(1, for: window)) + 0.5 : nil)
            case .text(let text):
                drawText(context, text, labelFont(for: window), Box(x: Double(x), y: Double(y), w: Double(width) + 2, h: Double(rowH)),
                         DT_LEFT | DT_VCENTER, warn ? Ink.white : ink)
            }
            x += width
            if index + 1 < part.count, case .freeDot = part[index + 1] { x += scaled(freeDotGap, for: window) }
        }
        x += scaled(valueGap, for: window)
    }
}

// MARK: - The strip: an AppBar along the top edge of the primary screen

/// Explorer sends every top window this when it makes the taskbar: at sign-in after a Steinra started before it, and
/// after Explorer restarts, which forgets every AppBar (the band would no longer be kept free of windows).
let taskbarCreatedMessage = RegisterWindowMessageW(wideForever("TaskbarCreated"))  // not words: a message's name

/// Makes the strip the shell's AppBar along the top and places it. false while no taskbar answers: Task Scheduler can
/// start Steinra at sign-in before Explorer has one (T98), and the strip then waits at the top unreserved until
/// `taskbarCreatedMessage` comes, rather than ending.
@discardableResult
func registerAppBar() -> Bool {
    guard let window = strip else { return false }
    var registration = APPBARDATA()
    registration.cbSize = DWORD(MemoryLayout<APPBARDATA>.size)
    registration.hWnd = window
    registration.uCallbackMessage = appBarMessage
    registeredAppBar = SHAppBarMessage(DWORD(ABM_NEW), &registration) != 0
    placeStrip()
    return registeredAppBar
}

/// Asks the shell for the top edge of the primary screen, as tall as the label, and takes what it grants.
func placeStrip() {
    guard let window = strip else { return }
    let height = labelSize(labelPieces(menuLabel)).cy
    var data = APPBARDATA()
    data.cbSize = DWORD(MemoryLayout<APPBARDATA>.size)
    data.hWnd = window
    data.uEdge = UINT(ABE_TOP)
    data.rc = RECT(left: 0, top: 0, right: GetSystemMetrics(SM_CXSCREEN), bottom: height)
    SHAppBarMessage(DWORD(ABM_QUERYPOS), &data)
    // The shell may move the top down (another top AppBar) or trim the sides (a side taskbar); keep the height.
    data.rc.bottom = data.rc.top + height
    SHAppBarMessage(DWORD(ABM_SETPOS), &data)
    placedHeight = height
    var place = RECT()
    GetWindowRect(window, &place)
    if place.left != data.rc.left || place.top != data.rc.top || place.right != data.rc.right || place.bottom != data.rc.bottom {
        SetWindowPos(window, WindowOrder.barPlace(fullScreenOpen: fullScreenOpen), data.rc.left, data.rc.top, data.rc.right - data.rc.left,
                     data.rc.bottom - data.rc.top, UINT(SWP_NOACTIVATE))
    }
}

/// The label's place on screen, for the preview to open under it.
func labelScreenRect() -> RECT {
    guard let window = strip else { return RECT() }
    var place = RECT()
    GetWindowRect(window, &place)
    let size = labelSize(labelPieces(menuLabel))
    let right = place.right - scaled(stripMargin, for: window)
    return RECT(left: right - size.cx, top: place.top, right: right, bottom: place.bottom)
}

/// Redraws after the values or the chosen items changed. Only a change of height asks the shell again: an ABM_SETPOS
/// on every 2 s refresh made the shell move the strip each time (0.6 % CPU measured, against 0.09 % without).
func refreshLabel() {
    let label = menuLabel
    if labelSize(labelPieces(label)).cy != placedHeight { placeStrip() }
    guard let window = strip else { return }
    InvalidateRect(window, nil, false)
}

// MARK: - Behaviour

/// Picks the text colour from the photo just left of the label, with a gap between the two lines so a photo near the
/// middle does not make the text flicker between colours.
func updateLabelInk() {
    guard let window = strip else { return }
    let area = labelScreenRect()
    var place = RECT()
    GetWindowRect(window, &place)
    let sample = RECT(left: max(area.left - scaled(160, for: window), place.left), top: place.top,
                      right: area.left - scaled(8, for: window), bottom: place.bottom)
    guard let luminance = screenLuminance(sample) else { return }
    backgroundLuminance = luminance
    if luminance > 0.62 { labelInk = 0x1C_1C1E } else if luminance < 0.52 { labelInk = Ink.white }
}

func refresh() {
    let previewOpen = preview.map { IsWindowVisible($0) } ?? false
    // Free up memory shows the page file too, so an open main window reads it as the preview does.
    let mainOpen = mainWindow.map { IsWindowVisible($0) } ?? false
    if let meter { readings = meter.read(detailed: previewOpen || mainOpen) }
    history.add(readings)
    recordHistory()
    updateLabelInk()
    refreshLabel()
    if previewOpen, let preview {
        // T115: the game frame's lists, every 5 s while it shows (the Mac reads only while its section shows).
        if gameModeOn { readGamer() }
        keepPreviewFitted()
        InvalidateRect(preview, nil, false)
    }
    tickJobs()
    keepGameHeirsNormal()
    watchLaptopPower()
    // After the jobs' read: a waiting gate job's GPU limit depends on whether a render runs (T37).
    lookAtGate()
}

let stripProcedure: WNDPROC = { window, message, wParam, lParam in
    guard let window else { return 0 }
    switch message {
    case UINT(WM_TIMER):
        // `--exit-after` ends a test or measuring copy, which its script follows with install.ps1 -Start.
        if wParam == exitTimer { quitEverything(.backSoon); return 0 }
        if wParam == crashTimer { fatalError("--crash-after") }  // not words: a check's crash
        refresh()
        return 0
    case laptopWorkMessage:
        takeLaptopNews()
        return 0
    case UINT(WM_TIMECHANGE), UINT(WM_SETTINGCHANGE):
        // The clock or a setting changed (Windows' broadcast to top-level windows): Foundation keeps the time zone it
        // read at launch until told (measured 2026-12-06: TimeZone.current and Calendar.current stayed Europe/Berlin
        // after the zone changed, until resetSystemTimeZone), so day files, History's days and every shown time took the
        // old zone until a restart. Reading it again costs one Windows call.
        NSTimeZone.resetSystemTimeZone()
        if message == UINT(WM_TIMECHANGE) { refresh(); if let mainWindow { InvalidateRect(mainWindow, nil, false) } }
        return DefWindowProcW(window, message, wParam, lParam)
    case UINT(WM_POWERBROADCAST):
        // Back from sleep: the laptop's mode and charge limit are written again, as G-Helper does after a resume.
        if wParam == WPARAM(PBT_APMRESUMEAUTOMATIC) { applyLaptop(); repaintLaptop() }
        return LRESULT(1)
    case UINT(WM_ERASEBKGND):
        return 1
    case UINT(WM_PAINT):
        paintStrip(window)
        return 0
    case UINT(WM_RBUTTONUP):
        let menu = CreatePopupMenu()
        withWide(tf(.panelOpenApp, ["app": ThisApp.name])) { _ = AppendMenuW(menu, UINT(MF_STRING), menuOpen, $0) }
        AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil)
        withWide(tf(.panelQuitApp, ["app": ThisApp.name])) { _ = AppendMenuW(menu, UINT(MF_STRING), menuQuit, $0) }
        var cursor = POINT()
        GetCursorPos(&cursor)
        SetForegroundWindow(window)
        // Without TPM_RETURNCMD the choice arrives as WM_COMMAND (Swift imports the BOOL return, which loses the id).
        TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), cursor.x, cursor.y, 0, window, nil)
        DestroyMenu(menu)
        return 0
    case UINT(WM_COMMAND):
        // The menu's choice, and a test's posted choice.
        if UINT_PTR(wParam & 0xFFFF) == menuQuit { ownerQuits() }
        if UINT_PTR(wParam & 0xFFFF) == menuOpen { showMain() }
        if Int32(wParam & 0xFFFF) == labelButtonID, UINT((wParam >> 16) & 0xFFFF) == buttonClicked { togglePreview() }
        return 0
    case showMainMessage:
        showMain()
        return 0
    case taskbarCreatedMessage:
        // A new Explorer knows no AppBar, so ABM_NEW is asked again even when the old Explorer had granted one.
        registerAppBar()
        return 0
    case toastClickMessage:
        // A click on one of Steinra's toasts (Toasts.swift): its page, as the Mac's notification opens its section; an
        // unknown one opens the window where it was.
        if let page = RailPage(rawValue: Int(Int64(bitPattern: UInt64(wParam)))) { showPage(page) }
        showMain()
        return 0
    case appBarMessage:
        switch UINT(wParam) {
        case UINT(ABN_POSCHANGED):
            placeStrip()
        case UINT(ABN_FULLSCREENAPP):
            // A full-screen game or video covers the edge: go under it, back on top when it ends (WindowOrder.barPlace
            // says why not hidden).
            fullScreenOpen = lParam != 0
            WindowOrder.stepAside(window, fullScreenOpen: fullScreenOpen)
            if fullScreenOpen, let preview { ShowWindow(preview, SW_HIDE) }
        default:
            break
        }
        return 0
    case UINT(WM_ACTIVATE), UINT(WM_WINDOWPOSCHANGED):
        if registeredAppBar {
            var data = APPBARDATA()
            data.cbSize = DWORD(MemoryLayout<APPBARDATA>.size)
            data.hWnd = window
            SHAppBarMessage(DWORD(message == UINT(WM_ACTIVATE) ? ABM_ACTIVATE : ABM_WINDOWPOSCHANGED), &data)
        }
        return DefWindowProcW(window, message, wParam, lParam)
    case UINT(WM_DRAWITEM):
        return 1  // the label's reachable button draws nothing: the label under it is its look
    case UINT(WM_GETTEXT), UINT(WM_GETTEXTLENGTH):
        // The label is drawn, so its words are the window's name when a screen reader asks (Reachable.swift).
        return answerText(menuLabel.spoken(for: .windows), message, wParam, lParam)
    case UINT(WM_DPICHANGED), UINT(WM_DISPLAYCHANGE):
        refreshLabel()
        // A new rate (Windows' Settings, a pick), the lid or a desk display: the refresh rate row reads the screen again.
        if message == UINT(WM_DISPLAYCHANGE) { lookAtScreen() }
        return 0
    case UINT(WM_CLOSE):
        // quit.ps1's WM_CLOSE carries 1: a script that starts Steinra again in a moment (an install, a test copy), so
        // the gate's waits hold instead of opening this copy while its file is replaced. The uninstaller's carries 2
        // (Steinra.iss, InitializeUninstall): the owner's removing Steinra, so the waits end at once as on his Quit,
        // never opening a copy that is about to go. Any other WM_CLOSE writes nothing.
        if wParam == 1 { closingBy = .backSoon }
        if wParam == 2 { closingBy = .owner }
        return DefWindowProcW(window, message, wParam, lParam)
    case UINT(WM_DESTROY):
        if let closingBy { gateFiles.markClosed(closingBy) }
        // Without ABM_REMOVE the reserved band would stay empty until the shell notices (3 s after a hard kill).
        var data = APPBARDATA()
        data.cbSize = DWORD(MemoryLayout<APPBARDATA>.size)
        data.hWnd = window
        SHAppBarMessage(DWORD(ABM_REMOVE), &data)
        // Every way out (Quit Steinra, quit.ps1's WM_CLOSE, --exit-after) ends here: nothing Steinra paused or slowed
        // stays so with nobody left to undo it; game mode's changes first, since they resume its own paused jobs. A
        // back-soon close keeps the owner's own pauses for the next Steinra (T174); every other way writes none.
        endGameMode(quitting: true)
        JobsFile.kept.save(jobControl.wakeAll(keepingOwnerPauses: closingBy == .backSoon))
        PostQuitMessage(0)
        return 0
    default:
        return DefWindowProcW(window, message, wParam, lParam)
    }
}
