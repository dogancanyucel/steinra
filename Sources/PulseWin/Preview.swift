// The Mac's menu bar preview on Windows (T63; owner, 2026-11-21, a photo of his Mac's preview: "clicking the top
// dock should open the preview, like this"). A glass panel under the label: the name, a memory chip and three buttons
// (main window, settings, quit); the warning row with its action; four ring gauges with the last 10 minutes under each;
// page file, SSD, battery and free disk; the "In the menu bar" chips that choose the label's values; Optimize memory.
// Layout numbers are the Mac's (Sources/Pulse/MenuPanel.swift) in points at 100 %; it closes when it loses focus or on Esc.
// Every word is the Mac's catalog's (PulseText), so the preview speaks the app's language.
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

enum PreviewTarget: Equatable {
    case mainWindow, settings, quit, warningAction, optimize, gameMode, fillingJobs
    case chip(LabelItem)
    /// The Laptop rows' mode, GPU, refresh rate and keyboard light pills (T82), on an ASUS laptop only.
    case laptopMode(LaptopMode), laptopGPU(LaptopGPU), laptopScreen(LaptopScreen), laptopKeyboard(LaptopKeyboard)
    /// The game frame's (T115): a job's Pause / Resume and Stop..., a program's tick, both by the place the line keeps
    /// (`gamerShownJobs`), the pause tick, Save choice, Tick all, Quit ticked and the list's two scroll arrows.
    case gamerJobPause(Int), gamerJobStop(Int), gamerTick(Int)
    case gamerPauseAll, gamerSave, gamerTickAll, gamerQuit, gamerScrollUp, gamerScrollDown

    /// Its reachable button's control id (Reachable.swift). The job lines are as many as the jobs (T173) and the program
    /// lines as many as the programs, so their ids sit in bands of their own above every fixed one (`GamerJobIDs`, W4,
    /// T202).
    var id: Int32 {
        switch self {
        case .mainWindow: 100
        case .settings: 101
        case .quit: 102
        case .warningAction: 103
        case .optimize: 104
        case .gameMode: 105
        case .fillingJobs: 106
        case .chip(let item): 110 + Int32(LabelItem.allCases.firstIndex(of: item) ?? 0)
        case .laptopMode(let mode): 120 + Int32(LaptopMode.allCases.firstIndex(of: mode) ?? 0)
        case .laptopGPU(let gpu): 125 + Int32(LaptopGPU.allCases.firstIndex(of: gpu) ?? 0)
        case .laptopScreen(let screen): 130 + Int32(LaptopScreen.allCases.firstIndex(of: screen) ?? 0)
        case .laptopKeyboard(let level): 135 + Int32(level.level)
        case .gamerJobPause(let i): GamerJobIDs.pause(i)
        case .gamerJobStop(let i): GamerJobIDs.stop(i)
        case .gamerTick(let i): GamerJobIDs.tick(i)
        case .gamerPauseAll: 190
        case .gamerSave: 191
        case .gamerTickAll: 192
        case .gamerQuit: 193
        case .gamerScrollUp: 194
        case .gamerScrollDown: 195
        }
    }

    /// As `MainTarget.isLook`; its Quit ends the copy alone.
    var isLook: Bool {
        switch self {
        case .mainWindow, .settings, .quit, .warningAction, .fillingJobs, .optimize, .chip, .gamerTick, .gamerPauseAll, .gamerTickAll, .gamerScrollUp, .gamerScrollDown: true
        case .gameMode, .laptopMode, .laptopGPU, .laptopScreen, .laptopKeyboard, .gamerJobPause, .gamerJobStop, .gamerSave, .gamerQuit: false
        }
    }

    /// What a screen reader says for it, the Mac's accessibility words where the Mac has them.
    var name: String {
        switch self {
        case .mainWindow: tf(.panelOpenApp, ["app": ThisApp.name])
        case .settings: t(.sidebarSettings)
        case .quit: tf(.panelQuitApp, ["app": ThisApp.name])
        case .warningAction: warnings.first == .disk ? t(.warnButtonCleanUp) : t(.warnButtonOptimize)
        case .fillingJobs: RailPage.jobs.title
        case .optimize: t(.panelOptimize)
        case .gameMode: t(.gamerTitle) + ", " + t(gameModeOn ? .commonSelected : .commonNotSelected)
        case .chip(let item):
            // The Mac's chip says "Menu bar shows CPU load", Windows' names its top bar (owner 2026-12-06: Windows has no
            // menu bar); whether it is on goes after it, as a checkbox's state. The
            // temperature is the chip's own "°C": the Mac's "the hottest chip point" is not what Windows reads (T64).
            tf(.labelShowsWindows, ["value": item == .temperature ? item.title : item.spoken(for: .windows)]) + ", "
                + t(labelItems.contains(item) ? .commonSelected : .commonNotSelected)
        case .laptopMode(let mode):
            t(.laptopMode) + ": " + mode.title + ", " + t(mode == laptopShownMode ? .commonSelected : .commonNotSelected)
        case .laptopGPU(let gpu):
            t(.laptopGPU) + ": " + gpu.title + ", " + t(gpu == laptopShownGPU ? .commonSelected : .commonNotSelected)
        case .laptopScreen(let screen):
            t(.laptopScreen) + ": " + screen.title(highRate: laptopHighRate ?? 0) + ", "
                + t(screen == laptopShownScreen ? .commonSelected : .commonNotSelected)
        case .laptopKeyboard(let level):
            t(.laptopKeyboard) + ": " + level.title + ", " + t(level == shownKeyboard ? .commonSelected : .commonNotSelected)
        case .gamerJobPause(let i):
            gamerShownJobs[i].map { t(jobControl.isPaused($0.key) ? .commonResume : .commonPause) + ", " + $0.name } ?? ""
        case .gamerJobStop(let i): gamerShownJobs[i].map { t(.stopEllipsis) + ", " + $0.name } ?? ""
        case .gamerTick(let i):
            gamerShownPrograms[i].map {
                tf(gamerTicked.contains(WinGamerPick.id($0)) ? .diskRowSelected : .diskRowNotSelected,
                   ["item": labelledText($0.label, Format.bytes($0.bytes))])
            } ?? ""
        case .gamerPauseAll: t(.gamerPauseAll) + ", " + t(gamerPauseTicked ? .commonSelected : .commonNotSelected)
        case .gamerSave: t(.gamerSave)
        case .gamerTickAll: t(.diskTickAll)
        case .gamerQuit: tf(.gamerQuitTicked, ["count": numberText(gamerChosenCount())])
        // The arrows say only which way the list moves; the lines around them name what is in it.
        case .gamerScrollUp: "↑"
        case .gamerScrollDown: "↓"
        }
    }
}

/// Where each clickable part sits, in pixels, from the last paint.
nonisolated(unsafe) var previewTargets: [(Box, PreviewTarget)] = []
/// When the preview last hid itself: a click on the label that caused the hiding must not open it again at once.
nonisolated(unsafe) var previewHiddenAt: UInt64 = 0

let previewWidth = 300.0

/// The gap between the strip and the panel, in points.
let previewGap = 6.0

/// Pixels per point for the panel: the screen's scale, smaller when the panel would not fit under the strip (T63,
/// `WinPreviewFit`). Placing and painting both ask here, so the clickable boxes match what is drawn.
func previewScale(_ window: HWND?) -> Double {
    guard let window else { return 1 }
    var monitor = MONITORINFO()
    monitor.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
    GetMonitorInfoW(MonitorFromWindow(window, DWORD(MONITOR_DEFAULTTONEAREST)), &monitor)
    return WinPreviewFit.scale(dpiScale: Double(GetDpiForWindow(window)) / 96, room: Double(monitor.rcWork.bottom - monitor.rcWork.top), gapPoints: previewGap,
                               points: previewHeight(scale:))
}

/// The panel's height in points for the current readings (the notice rows come and go).
func previewHeight(scale: Double) -> Double {
    let warning = (warnings.isEmpty ? 0.0 : 50) + (fillingWords == nil ? 0 : 50)
    let row = 12 + 5 + 26 + 10.0
    let rows = laptopModel == nil ? 0 : 1 + (laptopModel?.hasGPUEco == true ? 1 : 0) + (laptopHighRate == nil ? 0 : 1)
        + (laptopModel?.canSetKeyboardLight == true ? 1 : 0)
    let laptop = Double(rows) * row
    let base = 12 + 26 + 10 + warning + (124 * 2 + 8) + 10 + 92 + 10 + 12 + 5 + 26 + 10 + laptop + 36 + 12
    // T115: game mode's frame sits above the last row, 10 points over it.
    return base + (gamerFrameShown ? gamerLayout(above: base - 48, scale: scale).height + 10 : 0)
}

func togglePreview() {
    guard let window = preview, let strip else { return }
    if IsWindowVisible(window) { hidePreview(window); return }
    if GetTickCount64() - previewHiddenAt < 300 { return }
    // The page file, SSD and battery are read only while the preview is open: read them now, or it opens on dashes and
    // "no battery" until the next 2 s refresh (seen 2026-11-22).
    if let meter { readings = meter.read(detailed: true) }
    if gamerFrameShown { readGamer(force: true) }
    placePreview(window, under: labelScreenRect(), on: strip)
    keyboardCues = false
    previewCameFrom = GetForegroundWindow()
    ShowWindow(window, SW_SHOW)
    SetForegroundWindow(window)
}

/// Under the label, right edges aligned, kept inside the screen's work area (which starts below the strip).
func placePreview(_ window: HWND, under place: RECT, on strip: HWND) {
    var monitor = MONITORINFO()
    monitor.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
    GetMonitorInfoW(MonitorFromWindow(strip, DWORD(MONITOR_DEFAULTTONEAREST)), &monitor)
    let work = monitor.rcWork
    let k = previewScale(strip)
    let w = Int32((previewWidth * k).rounded()), h = Int32((previewHeight(scale: k) * k).rounded()), gap = Int32((previewGap * k).rounded())
    var x = place.right - w
    var y = place.bottom + gap
    if y + h > work.bottom { y = place.top - gap - h }
    x = min(max(x, work.left), work.right - w)
    y = min(max(y, work.top), work.bottom - h)
    SetWindowPos(window, HWND(bitPattern: -1), x, y, w, h, UINT(SWP_NOACTIVATE))
}

/// The open preview placed again when its height changed under it: a warning row came or went, or the refresh rate row
/// with the lid. It was placed only on opening, so a warning that came while it was open pushed Optimize out of the
/// panel, and one that went left an empty band (T113 part 12).
func keepPreviewFitted() {
    guard let window = preview, IsWindowVisible(window), let strip else { return }
    var place = RECT()
    GetWindowRect(window, &place)
    let k = previewScale(strip), wanted = Int32((previewHeight(scale: k) * k).rounded())
    if place.bottom - place.top != wanted { placePreview(window, under: labelScreenRect(), on: strip) }
}

func paintPreview(_ window: HWND) {
    let k = previewScale(window)
    var targets: [(Box, PreviewTarget)] = []
    paintOnGlass(window) { context, canvas in
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Box { Box(x: x * k, y: y * k, w: w * k, h: h * k) }
        func f(_ size: Int32, _ weight: Int32, _ face: String = Face.text) -> HFONT? { font(size, weight, face, scale: k) }
        let r = readings
        let reasons = warnings
        let pad = 12.0, inner = previewWidth - 2 * pad
        var y = pad

        // Header: the name, the memory chip, then main window, settings and quit.
        drawTracked(context, capitals(ThisApp.name), f(14, FW_BOLD), x: pad * k, y: y * k, h: 26 * k, tracking: 3 * k, Ink.white)
        let icons = f(15, FW_NORMAL, Face.icons)
        let buttons: [(String, PreviewTarget)] = [("\u{E8A7}", .mainWindow), ("\u{E713}", .settings), ("\u{E7E8}", .quit)]
        var iconX = previewWidth - pad - 26
        for (glyph, target) in buttons.reversed() {
            let b = box(iconX, y, 26, 26)
            drawText(context, glyph, icons, b, DT_CENTER | DT_VCENTER, Ink.white)
            targets.append((b, target))
            iconX -= 30
        }
        // Windows has no memory pressure level, so the chip shows the share in use with the Mac's colour lines.
        let memoryInk = Ink.level(r.usedFraction * 100, attention: 50, danger: 75)
        let chipText = t(.gaugeRAM) + " " + percentText(Int((r.usedFraction * 100).rounded()))
        let chipFont = f(10, FW_BOLD)
        let chipW = trackedTextWidth(context, chipText, chipFont, tracking: 1 * k) / k + 27
        let chip = box(iconX + 26 - 4 - chipW, y + 3, chipW, 20)
        canvas.fillRounded(chip, radius: 10 * k, memoryInk, alpha: 0.16)
        canvas.dot(cx: chip.x + 11 * k, cy: chip.y + chip.h / 2, radius: 3.5 * k, memoryInk)
        drawTracked(context, chipText, chipFont, x: chip.x + 19 * k, y: chip.y, h: chip.h, tracking: 1 * k, memoryInk)
        y += 26 + 10

        /// A row as the Mac's WarningRow: what is wrong and the one action that helps.
        func notice(_ reason: String, _ actionText: String, _ target: PreviewTarget) {
            let row = box(pad, y, inner, 40)
            canvas.fillRounded(row, radius: 10 * k, Ink.red, alpha: 0.14)
            canvas.strokeRounded(row, radius: 10 * k, Ink.red, alpha: 0.45, lineWidth: 1 * k)
            drawText(context, "\u{E7BA}", f(16, FW_NORMAL, Face.icons), box(pad + 12, y, 20, 40), DT_LEFT | DT_VCENTER, Ink.red)
            // The button gives way where the reason has no room at any size: Armenian's took four lines where three stand (T264).
            func actionBox(_ size: Int32) -> Box { let w = textWidth(context, actionText, f(size, FW_BOLD)) / k + 24; return box(pad + inner - 8 - w, y + 7, w, 26) }
            let actionSize = FontFit.size(13, smallest: 10) { size in
                let room = actionBox(size).x / k - pad - 40 - 8, s = wrappedSize(context, reason, f(FontFit.smallest(of: 12), FW_SEMIBOLD), width: room * k)
                return s.w <= room * k && s.h <= 36 * k
            }
            let action = actionBox(actionSize)
            // The reason takes what the button leaves; one line at 13 pt when it fits, else wrapped at 12, as the Mac's
            // row wraps (Turkish "Disk bos alani %15 altinda" was cut at "al" on one line, seen 2026-11-22).
            let words = box(pad + 40, y + 2, action.x / k - pad - 40 - 8, 36)
            if textWidth(context, reason, f(13, FW_SEMIBOLD)) <= words.w {
                drawText(context, reason, f(13, FW_SEMIBOLD), words, DT_LEFT | DT_VCENTER, Ink.white)
            } else {
                // Smaller where a word or the lines have no room: Kannada's is 94 pt in 83 (T261).
                let size = FontFit.size(12, smallest: FontFit.smallest(of: 12)) { let s = wrappedSize(context, reason, f($0, FW_SEMIBOLD), width: words.w); return s.w <= words.w && s.h <= words.h }
                drawWrapped(context, reason, f(size, FW_SEMIBOLD), words, Ink.white)
            }
            canvas.fillRounded(action, radius: 13 * k, Ink.red, alpha: 0.30)
            drawText(context, actionText, f(actionSize, FW_BOLD), action, DT_CENTER | DT_VCENTER, Ink.red)
            targets.append((action, target))
            y += 40 + 10
        }
        // The one that is over in minutes first.
        if let fillingWords { notice(fillingWords.title, RailPage.jobs.title, .fillingJobs) }
        if let first = reasons.first { notice(first.text, t(first == .disk ? .warnButtonCleanUp : .warnButtonOptimize), .warningAction) }

        // Four gauges, as the Mac's: RAM, CPU, GPU, temperature; the last 10 minutes under each.
        let cellW = (inner - 8) / 2
        let totalGB = Double(r.total) / 1_073_741_824
        let gauges: [(String, Double?, String, UInt32, [Double], Double)] = [
            (t(.gaugeRAM), r.total > 0 ? r.usedFraction : nil, r.total > 0 ? MenuLabel.short(r.used) : "\u{2014}", memoryInk,
             history.ram, max(totalGB, 1)),
            (t(.gaugeCPU), r.cpu.map { $0 / 100 }, Format.percent(r.cpu), Ink.level(r.cpu, attention: 60, danger: 85),
             history.cpu, 100),
            (t(.gaugeGPU), r.gpu.map { $0 / 100 }, Format.percent(r.gpu), Ink.level(r.gpu, attention: 60, danger: 85),
             history.gpu, 100),
            // The Mac's dial runs 30-105 C; its attention and danger lines are 75 and 90. The zone and the GPU's sensor are not
            // the SoC, so the gauge carries the bare degree sign, as the label's chip does.
            ("\u{00B0}C", r.celsius.map { ($0 - 30) / 75 }, Format.celsius(r.celsius),
             Ink.level(r.celsius, attention: 75, danger: 90), history.celsius, 105),
        ]
        for (index, gauge) in gauges.enumerated() {
            let cx = pad + Double(index % 2) * (cellW + 8), cy = y + Double(index / 2) * (124 + 8)
            let cell = box(cx, cy, cellW, 124)
            canvas.fillRounded(cell, radius: 10 * k, Ink.white, alpha: 0.06)
            let ringX = (cx + cellW / 2) * k, ringY = (cy + 8 + 42) * k
            canvas.arc(cx: ringX, cy: ringY, radius: 33 * k, lineWidth: 7 * k, fraction: 1, Ink.white, startAlpha: 0.10, endAlpha: 0.10)
            if let fraction = gauge.1 {
                // The glow is a wider faint stroke under the arc, as on the Mac (a blur would cost CPU every refresh).
                canvas.arc(cx: ringX, cy: ringY, radius: 33 * k, lineWidth: 15.4 * k, fraction: fraction, gauge.3,
                           startAlpha: 0.18, endAlpha: 0.18)
                canvas.arc(cx: ringX, cy: ringY, radius: 33 * k, lineWidth: 7 * k, fraction: fraction, gauge.3,
                           startAlpha: 0.35, endAlpha: 1)
            }
            drawText(context, gauge.2, f(15, FW_BOLD), box(cx, cy + 8 + 26, cellW, 22), DT_CENTER | DT_VCENTER, Ink.white)
            drawTracked(context, capitals(gauge.0), f(9, FW_SEMIBOLD), x: 0, centreX: ringX, y: (cy + 8 + 47) * k, h: 13 * k,
                        tracking: 1.5 * k, room: cellW * k, Ink.dim)
            // The Mac draws at most 60 points for 10 minutes: every fifth 2-second reading.
            let points = stride(from: gauge.4.count % 5, to: gauge.4.count, by: 5).map { gauge.4[$0] }
            canvas.sparkline(points, in: box(cx + 8, cy + 8 + 84 + 6, cellW - 16, 18), maxValue: gauge.5, gauge.3, lineWidth: 1.5 * k)
        }
        y += 124 * 2 + 8 + 10

        // Page file, SSD, battery, free disk: plain while fine, amber and red by the Mac's lines.
        let stats = box(pad, y, inner, 92)
        canvas.fillRounded(stats, radius: 10 * k, Ink.white, alpha: 0.06)
        let diskPercent = (r.diskFreeFraction ?? 0) * 100
        let battery: String = switch r.hasBattery {
        case true?: (r.batteryPercent.map { percentText($0) } ?? "\u{2014}") + (batteryState(r).map { " \u{00B7} " + $0 } ?? "")
        case false?: t(.batteryNone)
        case nil: "\u{2014}"  // not read yet, or Windows does not know: never "no battery"
        }
        let rows: [(String, String, UInt32)] = [
            // Windows names its swap the page file (T64).
            (t(.panelPageFile), r.pageFileUsed.map(MenuLabel.short) ?? "\u{2014}", Ink.white),
            // "Disk", not the Mac's "SSD": a PC's system disk may be a hard disk (T113 part 14).
            (t(.cardDisk), Format.celsius(r.ssdCelsius.map(Double.init)), Ink.white),
            (t(.panelBattery), battery, r.hasBattery == true && (r.batteryPercent ?? 100) < 10 ? Ink.red : Ink.white),
            (t(.panelDiskFree),
             r.diskFree.map { Format.diskBytes($0) + " \u{00B7} " + percentText(Int(diskPercent.rounded())) } ?? "\u{2014}",
             reasons.contains(.disk) ? Ink.red : diskPercent < 25 ? Ink.amber : Ink.white),
        ]
        for (index, row) in rows.enumerated() {
            let rowY = y + 8 + Double(index) * 19
            // Label and value share the line: the label keeps its words (its tracking goes first), the value shrinks to
            // 0.7 of its size before its end is cut. Lithuanian's battery state left the label 31 pt of 109 (T185).
            let caps = capitals(row.0), labelFont = f(10, FW_BOLD), line = (inner - 20) * k, gap = 8 * k
            let tracked = trackedTextWidth(context, caps, labelFont, tracking: 1.5 * k), plain = textWidth(context, caps, labelFont)
            func valueFits(_ labelW: Double) -> Bool {
                textWidth(context, row.1, f(FontFit.smallest(of: 12), FW_BOLD, "Consolas")) <= line - labelW - gap
            }
            let keepsTracking = captionDrawnWhole(caps) || valueFits(tracked)
            let labelW = keepsTracking ? tracked : plain
            let valueRoom = line - labelW - gap
            // The words of a state in the text's own letters where the numbers' wide ones leave no room at the smallest: Lithuanian's "plugged in" was 160 pt in 159 (T261).
            let face = textWidth(context, row.1, f(FontFit.smallest(of: 12), FW_BOLD, "Consolas")) <= valueRoom ? "Consolas" : Face.text
            let valueSize = FontFit.size(12, smallest: FontFit.smallest(of: 12)) {
                textWidth(context, row.1, f($0, FW_BOLD, face)) <= valueRoom
            }
            if keepsTracking {
                drawTracked(context, caps, labelFont, x: (pad + 10) * k, y: rowY * k, h: 19 * k, tracking: 1.5 * k,
                            room: line - gap - min(valueRoom, textWidth(context, row.1, f(valueSize, FW_BOLD, face))), Ink.white)
            } else {
                drawText(context, caps, labelFont, Box(x: (pad + 10) * k, y: rowY * k, w: plain + 1, h: 19 * k), DT_LEFT | DT_VCENTER, Ink.white)
            }
            let valueBox = box(pad + 10, rowY, inner - 20, 19)
            drawText(context, row.1, f(valueSize, FW_BOLD, face), Box(x: valueBox.right - valueRoom, y: valueBox.y, w: valueRoom, h: valueBox.h),
                     DT_RIGHT | DT_VCENTER | DT_END_ELLIPSIS, row.2)
        }
        y += 92 + 10

        // "In the top bar" (the Mac's "In the menu bar", T26): which values the label shows; at least one stays on.
        drawTracked(context, capitals(t(.panelInTopBarWindows)), f(9, FW_SEMIBOLD), x: pad * k, y: y * k, h: 12 * k, tracking: 1.5 * k,
                    room: inner * k, Ink.dim)
        y += 12 + 5
        // A row of pills: equal, or sized by their words at the largest size from 12 pt down to 0.7 of it that lets every
        // pill's words fit (`PillRow`) with 8 pt each side, then 5 at the smallest size (Georgian's four keyboard pills);
        // past that, equal and cut.
        func pillRow(_ names: [String]) -> (size: Int32, lefts: [Double], widths: [Double]) {
            var chosen: (Int32, [Double])?
            let smallest = FontFit.smallest(of: 12)
            let tries = stride(from: Int32(12), through: smallest, by: -1).map { ($0, 16.0) } + [(smallest, 10.0)]
            for (size, sides) in tries {
                let natural = names.map { textWidth(context, $0, f(size, FW_SEMIBOLD)) / k + sides }
                if let widths = PillRow.widths(natural: natural, total: inner, gap: 6) { chosen = (size, widths); break }
            }
            let (size, widths) = chosen ?? (FontFit.smallest(of: 12), names.map { _ in (inner - Double(names.count - 1) * 6) / Double(names.count) })
            var left = pad, lefts: [Double] = []
            for w in widths { lefts.append(left); left += w + 6 }
            return (size, lefts, widths)
        }
        let chips = pillRow(LabelItem.allCases.map(\.title))
        for (index, item) in LabelItem.allCases.enumerated() {
            let on = labelItems.contains(item)
            let b = box(chips.lefts[index], y, chips.widths[index], 26)
            canvas.fillRounded(b, radius: 13 * k, on ? Ink.cyan : Ink.white, alpha: on ? 0.14 : 0.04)
            canvas.strokeRounded(b, radius: 13 * k, on ? Ink.cyan : Ink.white, alpha: on ? 0.45 : 0.15, lineWidth: 1 * k)
            drawText(context, item.title, f(chips.size, FW_SEMIBOLD), b, DT_CENTER | DT_VCENTER | DT_END_ELLIPSIS, on ? Ink.cyan : Ink.dim)
            targets.append((b, .chip(item)))
        }
        y += 26 + 10

        // The Laptop page's mode and GPU mode in short, as G-Helper's window leads with them (owner 2026-11-29: "the top
        // dock").
        var laptopRows: [(String, [(String, Bool, PreviewTarget)])] = []
        if laptopModel != nil {
            laptopRows.append((t(.laptopMode), LaptopMode.allCases.map { ($0.title, $0 == laptopShownMode, .laptopMode($0)) }))
        }
        if laptopModel?.hasGPUEco == true {
            laptopRows.append((t(.laptopGPU), LaptopGPU.allCases.map { ($0.title, $0 == laptopShownGPU, .laptopGPU($0)) }))
        }
        if laptopModel != nil, let high = laptopHighRate {
            laptopRows.append((t(.laptopScreen), LaptopScreen.allCases.map { ($0.title(highRate: high), $0 == laptopShownScreen, .laptopScreen($0)) }))
        }
        if laptopModel?.canSetKeyboardLight == true {
            laptopRows.append((t(.laptopKeyboard), LaptopKeyboard.allCases.map { ($0.title, $0 == shownKeyboard, .laptopKeyboard($0)) }))
        }
        for (title, pills) in laptopRows {
            drawTracked(context, capitals(title), f(9, FW_SEMIBOLD), x: pad * k, y: y * k, h: 12 * k, tracking: 1.5 * k,
                        room: inner * k, Ink.dim)
            y += 12 + 5
            let row = pillRow(pills.map(\.0))
            for (index, (name, on, target)) in pills.enumerated() {
                let b = box(row.lefts[index], y, row.widths[index], 26)
                canvas.fillRounded(b, radius: 13 * k, on ? Ink.cyan : Ink.white, alpha: on ? 0.14 : 0.04)
                canvas.strokeRounded(b, radius: 13 * k, on ? Ink.cyan : Ink.white, alpha: on ? 0.45 : 0.15, lineWidth: 1 * k)
                drawText(context, name, f(row.size, FW_SEMIBOLD), b, DT_CENTER | DT_VCENTER | DT_END_ELLIPSIS, on ? Ink.cyan : Ink.dim)
                targets.append((b, target))
            }
            y += 26 + 10
        }

        // T115: game mode's frame, right above the button that opened it (the Mac's placement).
        if gamerFrameShown {
            gamerFrameTopShown = y
            y += paintGamerFrame(context, canvas, k: k, top: y, layout: gamerLayout(above: y, scale: k), targets: &targets) + 10
        }

        // Optimize and Game mode (T114) share the last row, half each; Game mode is lit while on. The half button
        // draws Overview's short "Optimize" (the screen reader still says "Optimize memory"): the long one was cut
        // to "Optimize me…" at 100 % (seen 2026-12-06).
        let half = (inner - 8) / 2
        let lastRow: [(String, String, PreviewTarget, Bool)] = [("\u{E945}", t(.dashOptimize), .optimize, true),
                                                                ("\u{E7FC}", t(.gamerTitle), .gameMode, gameModeOn)]
        for (index, (glyph, words, target, lit)) in lastRow.enumerated() {
            let button = box(pad + Double(index) * (half + 8), y, half, 36)
            canvas.fillRounded(button, radius: 10 * k, lit ? Ink.cyan : Ink.white, alpha: lit ? 0.14 : 0.04)
            canvas.strokeRounded(button, radius: 10 * k, lit ? Ink.cyan : Ink.white, alpha: lit ? 0.30 : 0.15, lineWidth: 1 * k)
            // 13 pt beside the icon, else 12 or 11; a name that fits at none of them (Greek's "Λειτουργία παιχνιδιού",
            // 116 px at 11 pt against 104 measured) drops the icon for the whole width, and one still too wide
            // (Malayalam's Optimize, 130 px against 118) breaks into two lines at 11 pt.
            let withIcon = button.w - 30 * k, alone = button.w - 16 * k
            func fits(_ size: Int32, _ room: Double) -> Bool { textWidth(context, words, f(size, FW_SEMIBOLD)) <= room }
            let iconSize = ([13, 12, 11] as [Int32]).first { fits($0, withIcon) }
            let size = iconSize ?? ([13, 12] as [Int32]).first { fits($0, alone) } ?? 11
            let wordsFont = f(size, FW_SEMIBOLD)
            let icon = iconSize == nil ? 0.0 : 22 * k
            let wordsW = min(textWidth(context, words, wordsFont), iconSize == nil ? alone : withIcon)
            let startX = button.x + (button.w - wordsW - icon) / 2
            let ink = lit ? Ink.cyan : Ink.dim
            if iconSize != nil {
                drawText(context, glyph, f(14, FW_NORMAL, Face.icons), Box(x: startX, y: button.y, w: 18 * k, h: button.h),
                         DT_LEFT | DT_VCENTER, ink)
            }
            if iconSize == nil, !fits(11, alone) {
                let lines = wrappedHeight(context, words, wordsFont, width: alone)
                drawWrapped(context, words, wordsFont, Box(x: button.x + 8 * k, y: button.y + (button.h - lines) / 2, w: alone, h: lines + 2),
                            ink, centred: true)
            } else {
                drawText(context, words, wordsFont, Box(x: startX + icon, y: button.y, w: wordsW + 4, h: button.h),
                         DT_LEFT | DT_VCENTER | DT_END_ELLIPSIS, ink)
            }
            targets.append((button, target))
        }

        // The keyboard's focus ring, on the button the focus is on (only after a key moved it).
        if keyboardCues, let id = focusedReachable(in: window), let focused = targets.first(where: { $0.1.id == id })?.0 {
            canvas.strokeRounded(focused.inset(-2 * k), radius: 8 * k, Ink.cyan, alpha: 0.95, lineWidth: 2 * k)
        }
    }
    previewTargets = targets
    // Each drawn button gets its reachable twin, every job line's too: a fixed list of buttons, eight jobs long, left
    // the ninth job's Pause and Stop... unpressable (W4). One drawn before and not now (the warning row's, a job that
    // ended or scrolled away) is hidden.
    var placed = Set<Int32>()
    for (box, target) in targets where target.id <= GamerJobIDs.largest {
        placeReachable(on: window, id: target.id, place: box.rect) { target.name }
        placed.insert(target.id)
    }
    for id in placedPreviewIDs.subtracting(placed) { placeReachable(on: window, id: id, place: nil) { "" } }
    placedPreviewIDs = placed
    // Tab and a screen reader follow the buttons' order among the window's children, which is the order they were made:
    // a job's buttons, made when its line was first drawn, went after Quit ticked. Put back in drawn order, only when
    // that order changed (the main window's rule).
    let order = targets.map(\.1.id).filter { $0 <= GamerJobIDs.largest }
    if order != previewTabOrder, let buttons = reachable[window] {
        WindowOrder.arrange(order.compactMap { buttons[$0]?.button })
        previewTabOrder = order
    }
}

/// The preview's buttons placed by its last paint, and the order they were last arranged in.
nonisolated(unsafe) var placedPreviewIDs = Set<Int32>()
nonisolated(unsafe) var previewTabOrder: [Int32] = []

/// The button with control id `id` as last drawn: a press reaches what was on the screen (T113 change scan of T115),
/// and a job line's buttons exist only while it is drawn (W4).
func previewTarget(id: Int32) -> PreviewTarget? {
    previewTargets.first { $0.1.id == id }?.1
}

/// One of the label's values on or off, from the preview or Settings; the shared rule keeps the last one shown on.
func toggleLabelItem(_ item: LabelItem) {
    labelItems = labelItems.toggling(item)
    Settings.write(LabelItems.storageKey, labelItems.stored)
    refreshLabel()
    if let preview { InvalidateRect(preview, nil, false) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

let previewDeactivateTimer: UINT_PTR = 5

/// The window that was in front as the preview opened.
nonisolated(unsafe) var previewCameFrom: HWND?

/// Hides the preview; the next opening starts without the keyboard's focus ring. The front it had goes back to the window it came from: left to Windows, one of
/// Steinra's own could get it (T267).
func hidePreview(_ window: HWND) {
    let hadFront = GetForegroundWindow() == window
    ShowWindow(window, SW_HIDE)
    keyboardCues = false
    if hadFront, let from = previewCameFrom, IsWindowVisible(from), GetForegroundWindow() != from { SetForegroundWindow(from) }
}

/// A click on the strip beside the label, or its menu, closes the open preview as a click anywhere else does. No click brings the strip to the front (T267), so the
/// preview does not hear of one by itself. A question asked from it keeps it open.
func closePreviewAtClick() {
    if let preview, IsWindowVisible(preview), !previewAsking { hidePreview(preview) }
}

/// A click, Space, Enter or a screen reader's Invoke on one of the preview's buttons.
func activate(_ target: PreviewTarget) {
    guard !measuringCopy || target.isLook else { return }
    switch target {
    case .mainWindow:
        showMain()
    case .settings:
        showPage(.settings)
        showMain()
    case .quit:
        ownerQuits()
    case .warningAction:
        showPage(warnings.first?.page ?? .freeUp)
        showMain()
    case .fillingJobs:
        showPage(.jobs)
        showMain()
    case .optimize:
        showPage(.freeUp)
        showMain()
    case .gameMode:
        // On: the frame opens above the button (T115); the panel grows to hold it.
        toggleGameMode()
        keepPreviewFitted()
    case .gamerJobPause(let i): toggleGamerJob(i)
    case .gamerJobStop(let i): stopGamerJob(i); keepPreviewFitted()  // the frame's lines changed, as after Quit
    case .gamerTick(let i): toggleGamerTick(i)
    case .gamerPauseAll: gamerPauseTicked.toggle()
    case .gamerSave: saveGamerChoice(); keepPreviewFitted()
    case .gamerTickAll: toggleGamerTickAll()
    case .gamerQuit: quitTickedGamer(); keepPreviewFitted()
    case .gamerScrollUp: scrollGamer(by: -1, shown: gamerLayout(above: gamerFrameTopShown, scale: previewScale(preview)).shown)
    case .gamerScrollDown: scrollGamer(by: 1, shown: gamerLayout(above: gamerFrameTopShown, scale: previewScale(preview)).shown)
    case .chip(let item):
        toggleLabelItem(item)
    case .laptopMode(let mode):
        pickLaptopMode(mode)
    case .laptopGPU(let gpu):
        pickLaptopGPU(gpu)
    case .laptopScreen(let screen):
        pickLaptopScreen(screen)
    case .laptopKeyboard(let level):
        pickLaptopKeyboard(level)
    }
    if let preview { InvalidateRect(preview, nil, false) }
}

let previewProcedure: WNDPROC = { window, message, wParam, lParam in
    guard let window else { return 0 }
    switch message {
    case UINT(WM_ERASEBKGND):
        return 1
    case UINT(WM_PAINT):
        paintPreview(window)
        return 0
    case UINT(WM_COMMAND):
        // From the reachable buttons, and the dialog manager's Enter (IDOK) and Esc (IDCANCEL) - main.swift sends the
        // open preview's keys through IsDialogMessage.
        let id = Int32(wParam & 0xFFFF), code = UINT((wParam >> 16) & 0xFFFF)
        switch (id, code) {
        case (Int32(IDCANCEL), _):
            hidePreview(window)
        case (Int32(IDOK), _):
            if let focused = focusedReachable(in: window), let target = previewTarget(id: focused) { activate(target) }
        case (_, buttonClicked):
            if let target = previewTarget(id: id) { activate(target) }
        case (_, buttonGotFocus), (_, buttonLostFocus):
            InvalidateRect(window, nil, false)  // the focus ring moves
        default:
            break
        }
        return 0
    case UINT(WM_DRAWITEM):
        return 1  // the reachable buttons draw nothing: the panel's drawing is their look
    case UINT(WM_GETTEXT), UINT(WM_GETTEXTLENGTH):
        // The panel's name is the spoken label, as the strip's: what a screen reader says on entering it.
        return answerText(menuLabel.spoken(for: .windows), message, wParam, lParam)
    case UINT(WM_ACTIVATE):
        // Like a macOS popover: it goes away when anything else is clicked - checked 150 ms later, because a screen
        // reader's Invoke on one of its buttons passes the activation through the button and the reader's own window
        // and back (logged 2026-11-22: inactive → Button, inactive → the foreground app, active), and hiding at the
        // first step closed the preview on every press.
        if wParam & 0xFFFF == WPARAM(WA_INACTIVE) {
            if IsWindowVisible(window) { SetTimer(window, previewDeactivateTimer, 150, nil) }
        } else {
            KillTimer(window, previewDeactivateTimer)
        }
        return 0
    case UINT(WM_TIMER) where wParam == previewDeactivateTimer:
        KillTimer(window, previewDeactivateTimer)
        // A confirmation opened from the game frame keeps the preview open behind it.
        if IsWindowVisible(window), GetForegroundWindow() != window, !previewAsking {
            hidePreview(window)
            previewHiddenAt = GetTickCount64()
        }
        return 0
    case UINT(WM_KEYDOWN):
        if wParam == WPARAM(VK_ESCAPE) { hidePreview(window) }
        return 0
    case UINT(WM_MOUSEWHEEL) where gamerFrameShown:
        // The game frame's list, a line per notch (WHEEL_DELTA 120; a precise touchpad's smaller steps add up).
        gamerWheel += Int(Int16(truncatingIfNeeded: (wParam >> 16) & 0xFFFF))
        let notches = gamerWheel / 120
        gamerWheel -= notches * 120
        if notches != 0 {
            scrollGamer(by: -notches, shown: gamerLayout(above: gamerFrameTopShown, scale: previewScale(preview)).shown)
            InvalidateRect(window, nil, false)
        }
        return 0
    default:
        return DefWindowProcW(window, message, wParam, lParam)
    }
}
