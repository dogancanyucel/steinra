// Steinra for Windows (T51; owner's B, 2026-11-21, and Win32 with the macOS look, 2026-11-22): the strip with the Mac's
// label along the top edge (Strip.swift), the Mac's preview under it (Preview.swift) and the main window
// (FreeUpMemoryPage.swift), on the shared PulseCore and PulseText.
// Flags: `--exit-after <s>`, `--log <file>` (rectangles, DWM and PDH answers, language, first readings),
// `--force-warning`, `--force-compression-off` (Free up memory's card), `--force-notify-off` (Weekly report's notifications-off card), `--force-aura-usb` (the Laptop page's colour card as on a USB Aura keyboard), `--show-main`, `--page free-up`, `--open-preview`, `--backdrop <n>`, `--alert-selftest` (one test
// alert through the real pressure rule into the alert log, as the Mac's); `STEINRA_LANGUAGE=tr` shows a translation;
// `--background` (the sign-in task, the gate's and Windows' restarts: a second copy then shows nothing); `--crash-after <s>` (T90's
// check that Windows restarts a crashed Steinra; it must run 60 s first); `--update-search-log <file>` (T94's search).
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

func registerClass(_ name: UnsafeMutablePointer<WCHAR>, _ procedure: WNDPROC, background: HBRUSH?) {
    var windowClass = WNDCLASSEXW()
    windowClass.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
    windowClass.lpfnWndProc = procedure
    windowClass.hInstance = GetModuleHandleW(nil)
    windowClass.lpszClassName = UnsafePointer(name)
    windowClass.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))  // IDC_ARROW
    // Steinra's icon, linked in as resource 1 (Resources/windows/Steinra.rc): the main window's taskbar button and
    // title bar show it, each at its own size for the system DPI (AppIcon.swift).
    let sizes = steinraIconSizes(dpi: GetDpiForSystem())
    windowClass.hIcon = steinraIcon(size: sizes.big)
    windowClass.hIconSm = steinraIcon(size: sizes.small)
    windowClass.hbrBackground = background
    guard RegisterClassExW(&windowClass) != 0 else { fatalError("RegisterClassExW failed: \(GetLastError())") }
}

// MARK: - Start

if arguments.contains("--paint-selftest") { exit(paintSelftest()) }
// The elevated copy Update drivers & apps starts through Windows' permission prompt (T94): installs the asked updates,
// writes its report for the page and exits, before the one-Steinra mutex, which the running Steinra holds.
if arguments.contains("--install-updates") { exit(runUpdateInstall()) }
// The elevated copy Leftovers of removed programs starts through Windows' permission prompt (T96): removes what its
// own scan offers of the asked ids, writes its report and exits, before the one-Steinra mutex.
if arguments.contains("--remove-leftovers") { exit(runLeftoversRemoval()) }
// The elevated copy Background items' Disable selected starts through Windows' permission prompt (T103): disables what
// its own read still finds tickable of the asked rows, writes its report and exits, before the one-Steinra mutex.
if arguments.contains("--disable-background") { exit(runBackgroundDisable()) }
// The copy of Steinra that installs its update from outside it (T204, WinUpdateSwap), before the one-Steinra mutex, which the Steinra it
// is about to close holds.
if let folder = argument(WinUpdateSwap.flag) { exit(WinUpdateSwap.finishUpdate(folder: folder, recover: arguments.contains(WinUpdateSwap.recoverFlag))) }
// `--gone-scan-log <file>`: the leftovers scan written as lines for a check, then exit.
if let file = argument("--gone-scan-log") { exit(goneScanLog(file)) }
// `--large-scan-log <file> [--deep]`: Clean up disk's large-files scan written as lines for a check, then exit (T97).
if let file = argument("--large-scan-log") { exit(largeScanLog(file, depth: arguments.contains("--deep") ? .deep : .quick)) }
// `--drive-log <file>`: the Disk pane's whole-drive walk as lines (section, row, bytes, a floor or not) with its sum
// check and time, then exit (T181; the Mac's `--print-ssd`).
if let file = argument("--drive-log") { exit(driveLog(file)) }
// `--crash-scan-log <file>`: what the Crashes page's read finds in the event log and its time, for a check, then exit
// (T86); like the line above it runs beside the owner's Steinra.
if let file = argument("--crash-scan-log") { crashScanLog(file); exit(0) }
// `--update-search-log <file>`: the page's online driver search, written as lines for a check, then exit.
if let file = argument("--update-search-log") { exit(updateSearchLog(file)) }
// `--gpu-holders-log <file>`: who holds the GPU over 5 s, the line a long-waiting GPU job is told (T103), then exit;
// beside the owner's Steinra, so a check needs no 10-minute wait at the gate.
if let file = argument("--gpu-holders-log") {
    let watch = WinGPUHolderWatch()
    _ = watch.holders(now: Date())
    Sleep(5000)
    let line = watch.holders(now: Date()).map { $0.isEmpty ? "none" : GPUHolders.line($0) } ?? "unknown"  // not words: a check's file
    try? Data((line + "\n").utf8).write(to: URL(fileURLWithPath: file))
    exit(0)
}

AtomicFile.isReadOnly = measuringCopy
// A measuring copy (State.swift `measuringCopy`) runs beside the owner's Steinra and never claims.
// One Steinra at a time (`OneSteinra`): a taskbar pin, the Start menu or a second double-click while it runs opens the
// running one's main window, never a second strip; a Steinra run as administrator counts as running too (T192 W8).
if !measuringCopy, OneSteinra.claim("Local\\Steinra", stripClass: "SteinraStrip") == .alreadyRunning {  // not words: a mutex's and a class's name
    if let running = FindWindowW(wideForever("SteinraStrip"), nil) {  // not words: the strip's window class
        var runningID: DWORD = 0
        GetWindowThreadProcessId(running, &runningID)
        // This launch was the user's click, so it may hand the foreground on: the main window comes to the front.
        AllowSetForegroundWindow(runningID)
        // A restart from the gate or Windows (`--background`) found Steinra already back: nothing to show.
        if !arguments.contains("--background") { PostMessageW(running, showMainMessage, 0, 0) }
    }
    exit(0)
}
// After a crash or a hang Windows' error reporting starts Steinra again, strip only (T90, owner 2026-11-29: My jobs
// must always run). Not after a restart of Windows: the sign-in task starts it (T98). Windows restarts only a process
// that ran 60 s, so a Steinra that dies at once is not started for ever.
if !measuringCopy { _ = withWide("--background") { RegisterApplicationRestart($0, DWORD(RESTART_NO_REBOOT)) } }
guard let catalogs = Catalogs.folder() else {
    // No words, no Steinra: what the last one held paused or slowed is woken all the same, or it stood still until a whole install (T205).
    if !measuringCopy {
        recoverJobs()
        _ = jobControl.wakeAll()
        giveBackGameMode()
    }
    Catalogs.missing()
}
Strings.directory = catalogs
Strings.prepare = { language, sentences in LineBreaks.scripts.contains(language.rawValue) ? sentences.mapValues { LineBreaks.marked($0, language: language.rawValue) } : sentences }
loadLanguagePick()
// The last Steinra may have died holding jobs paused or slowed (a crash, End task): wake them first.
if !measuringCopy { recoverJobs() }
limitJobsForCheck()
// A copy's reads still join work and feed the conductor: no job is its to act on, so his jobs keep one conductor.
if measuringCopy { jobControl.only = { _ in false } }

SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))  // PER_MONITOR_AWARE_V2
claimAppID()

let stripClass = wideForever(measuringCopy ? "SteinraStripCopy" : "SteinraStrip")  // not words: window classes
let previewClass = wideForever("SteinraPreview")
let mainClass = wideForever("SteinraMain")
registerClass(stripClass, stripProcedure, background: nil)
registerClass(previewClass, previewProcedure, background: nil)
registerClass(mainClass, mainProcedure, background: nil)

// Tool windows have no taskbar button and no Alt+Tab entry; topmost keeps the strip and the preview above other windows.
strip = CreateWindowExW(WindowOrder.stripStyle, stripClass, wideForever(ThisApp.name), WS_POPUP,
                        0, 0, 10, 10, nil, nil, GetModuleHandleW(nil), nil)
guard let stripWindow = strip else { fatalError("CreateWindowExW(strip) failed: \(GetLastError())") }
// A Steinra run as administrator still opens its main window for a normal launch's click on the pin: Windows drops a
// message from a lower integrity level unless the window lets that one message in (T192 W8).
ChangeWindowMessageFilterEx(stripWindow, showMainMessage, DWORD(MSGFLT_ALLOW), nil)
// And the wake a paused job's `steinra run` asks for (T278).
ChangeWindowMessageFilterEx(stripWindow, wakeJobMessage, DWORD(MSGFLT_ALLOW), nil)
preview = CreateWindowExW(DWORD(WS_EX_TOOLWINDOW | WS_EX_TOPMOST), previewClass, wideForever(ThisApp.name), WS_POPUP,
                          0, 0, 10, 10, nil, nil, GetModuleHandleW(nil), nil)
mainWindow = CreateWindowExW(0, mainClass, wideForever(ThisApp.name), DWORD(WS_OVERLAPPEDWINDOW),
                             CW_USEDEFAULT, CW_USEDEFAULT, MulDiv(1040, Int32(GetDpiForSystem()), 96),
                             MulDiv(780, Int32(GetDpiForSystem()), 96), nil, nil, GetModuleHandleW(nil), nil)

applyLayoutDirection()
// An ASUS laptop gets its mode, charge limit and Optimized GPU back before anything is drawn (T82: Steinra takes over
// from G-Helper); after the strip exists, which the GPU worker reports to.
startLaptop(apply: !measuringCopy)
// A Steinra that died with game mode on (T114) left game.json: its changes are undone now, after the laptop's write.
if !measuringCopy { recoverGameMode() }
// Before the gate's first look: the last Steinra's state says whether it crashed (T204).
startSelfUpdate()
var dwmResults = makeWallpaperGlass(stripWindow)
if let preview { dwmResults += makeGlass(preview).map { "preview-" + $0 } }
theme = withWide("WINDOW") { OpenThemeData(stripWindow, $0) }
meter = WinMeter()
readings = meter?.read(detailed: false) ?? WinReadings()

// No taskbar yet (a sign-in start, T98): the strip shows unreserved and registers on Explorer's TaskbarCreated.
if !measuringCopy {
    registerAppBar()
    // T201: windows left under the band while Steinra was away (an install, a restart) come down now, the rest as they land.
    watchBand()
    sweepBand()
}
refreshLabel()
ShowWindow(stripWindow, SW_SHOWNOACTIVATE)
// The strip is drawn before the look, which reads every process: he does not wait for it, and whoever asks the gate not for the first tick (T262).
UpdateWindow(stripWindow)
// What the Steinra before this one last wrote, read before the look writes over it: the jobs that ran as Windows went down (T361).
let stateBefore = measuringCopy ? nil : gateFiles.state()
if !measuringCopy { lookAtGateAtStart() }
// Steinra's own crashes since its last start, for the rail's dot (T86): a crash of the app is only seen by its next start.
startCrashRead(thenSeen: false)
if !measuringCopy { startSystemCrashRead(before: stateBefore) }
// `--page free-up`, or any page by its name in RailPage (`--page disk`), for screenshots.
if arguments.contains("--leftovers") { goneOpen = true }  // `--page uninstall --leftovers`: opens the leftovers view
if let name = argument("--page") { showPage(name == "free-up" ? .freeUp : RailPage.allCases.first { "\($0)" == name } ?? .overview) }
if arguments.contains("--show-main") { showMain() }
// `--paint-bench <n> --bench-log <file>` (with `--show-main --page <name>`): a page's paint time (PaintBench.swift).
if let count = argument("--paint-bench").flatMap(Int.init) { exit(paintBench(count)) }
// `--fit-check <file>` (with `--show-main`): texts wider than their room on every page in every language (FitCheck.swift).
if let file = argument("--fit-check") { exit(fitCheck(file)) }
// `--page disk --scan` also runs the read-only scan, as the Mac's `--open disk --scan`; `--deep` then the large files'
// deep scan, as the Mac's `--scan --deep` (it waits for the first scan through the page's own guard).
// `--own-folder <path>` adds a folder to Your folders as Add folder… would (T178, the Mac's T137), so an agent can see
// a section it cannot fill through Windows' picker; a folder the rules refuse is named on the page with why.
if let folder = argument("--own-folder") {
    let refused = addOwnFolders([folder])
    diskMessage = refused.isEmpty ? nil : refused.joined(separator: "\n")
}
if arguments.contains("--scan") { arguments.contains("--deep") ? startDiskScanThenDeep() : startDiskScan() }
if arguments.contains("--alert-selftest") { alertSelftest() }
// `--new-version-log <file> [--as-version 0.1.2]`: the release list read now and the answer written, for a check beside his
// Steinra (T204).
if let file = argument("--new-version-log") {
    let look = lookAtReleases(installed: argument("--as-version") ?? "")
    let said = "look=\(look)\n"  // not words: a check's line
    try? said.write(toFile: file, atomically: true, encoding: .utf8)
    exit(0)
}
// `--toast-log <file>`: the selftest's toast answer (HRESULT) written for a check, since a toast shows outside the app.
if let file = argument("--toast-log") {
    try? ("show=" + String(UInt32(bitPattern: lastToastResult), radix: 16)).write(toFile: file, atomically: true, encoding: .utf8)  // not words: a check's line
}
// A toast's click reaches this class (Toasts.swift); one clicked while Steinra was not running starts it first. A
// measuring copy registers none: the owner's clicks belong to his Steinra.
if !measuringCopy { listenForToastClicks() }
// The alert log's stuck reporters, so a restart never rings one again (T145).
loadRungStuck()

SetTimer(stripWindow, refreshTimer, 2000, nil)
if let seconds = argument("--exit-after").flatMap(UInt32.init) { SetTimer(stripWindow, exitTimer, seconds * 1000, nil) }
if let seconds = argument("--crash-after").flatMap(UInt32.init) { SetTimer(stripWindow, crashTimer, seconds * 1000, nil) }

if arguments.contains("--open-preview") {
    readings = meter?.read(detailed: true) ?? readings
    togglePreview()
}

if let path = argument("--log") {
    // After the first refresh, so the PDH rate counters have two collections and the log shows real values.
    Sleep(2100)
    refresh()
    let r = meter?.read(detailed: true) ?? WinReadings()
    var file: UnsafeMutablePointer<FILE>?
    if withWide(path, { p in withWide("w") { _wfopen_s(&file, p, $0) } }) == 0, let file {
        var place = RECT(), panel = RECT(), work = RECT()
        GetWindowRect(stripWindow, &place)
        if let preview { GetWindowRect(preview, &panel) }
        SystemParametersInfoW(UINT(SPI_GETWORKAREA), 0, &work, 0)
        let area = labelScreenRect()
        func text<T>(_ value: T?) -> String { value.map { "\($0)" } ?? "nil" }
        let line = "dpi=\(GetDpiForWindow(stripWindow)) strip=\(place.left),\(place.top),\(place.right),\(place.bottom) "
            + "label=\(area.left),\(area.top),\(area.right),\(area.bottom) workArea=\(work.left),\(work.top),\(work.right),\(work.bottom) "
            + "preview=\(panel.left),\(panel.top),\(panel.right),\(panel.bottom) "
            + "\(dwmResults.joined(separator: " ")) \(meter?.pdhStatus.joined(separator: " ") ?? "") "
            + "language=\(Language.current.rawValue) system=\(Locale.preferredLanguages.prefix(3).joined(separator: ",")) "
            + "catalogs=\(catalogs.path) glass=\(stripGlass.isLight ? "light" : "dark") read=\(stripGlassRead) ink=\(String(stripGlass.ink, radix: 16)) | "
            + "used=\(r.used) free=\(r.free) cpu=\(text(r.cpu)) gpu=\(text(r.gpu)) celsius=\(text(r.celsius)) zone=\(text(r.zoneCelsius)) gpuCelsius=\(text(r.gpuCelsius)) "
            + "diskFree=\(text(r.diskFree)) pageFile=\(text(r.pageFileUsed)) battery=\(text(r.batteryPercent)) "
            + "pluggedIn=\(r.pluggedIn) charging=\(r.charging) hasBattery=\(text(r.hasBattery)) ssd=\(text(r.ssdCelsius)) "
            + "warnings=\(warnings.map(\.rawValue).joined(separator: ",")) items=\(labelItems.stored) "
            + "label=\(menuLabel.parts)\n"
        fputs(line, file)
        fclose(file)
    }
}

var message = MSG()
while GetMessageW(&message, nil, 0, 0) {
    // The open preview's and the main window's drawn buttons take Tab, the arrows, Space, Enter and Esc through the
    // dialog manager; a Tab or an arrow there turns on the focus ring.
    if let preview, IsWindowVisible(preview) {
        if message.message == UINT(WM_KEYDOWN), [VK_TAB, VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN].contains(Int32(message.wParam)) {
            keyboardCues = true
        }
        if IsDialogMessageW(preview, &message) { continue }
    }
    if let mainWindow, IsWindowVisible(mainWindow) {
        if message.message == UINT(WM_KEYDOWN), [VK_TAB, VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN].contains(Int32(message.wParam)) {
            keyboardCues = true
        }
        // Page Up/Down, Home and End scroll the page, which the dialog manager would otherwise swallow.
        if message.message == UINT(WM_KEYDOWN), [VK_NEXT, VK_PRIOR, VK_HOME, VK_END].contains(Int32(message.wParam)) {
            SendMessageW(mainWindow, message.message, message.wParam, message.lParam)
            continue
        }
        if IsDialogMessageW(mainWindow, &message) { continue }
    }
    TranslateMessage(&message)
    DispatchMessageW(&message)
}
