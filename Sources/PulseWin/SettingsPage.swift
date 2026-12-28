// The Mac's Settings page on Windows (T60's page; DECISIONS "T51 Settings on Windows"): a column of cards no wider than
// 640 pt - the look (Graphite or Glass, T324), the language, what the strip's label shows, easing off jobs when memory is red, the sound and the notification at a job's end and Steinra's own updates.
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The Mac's UserDefaults key for the language pick; not words.
let languageKey = "language"
/// The language button's words as another language says them while it follows Windows (`--fit-check` alone sets it).
nonisolated(unsafe) var forcedLanguageTitle: String?
/// Whether the language card shows its list of choices (the Mac's pop-up menu, drawn in the card).
nonisolated(unsafe) var languageListOpen = false

/// The main window and the preview lie right to left in a right-to-left language, as the Mac's windows do: Windows
/// mirrors their mouse, buttons and title bar (WS_EX_LAYOUTRTL), `paintOnGlass` their drawing. The strip keeps its
/// label at the screen's right end (the owner's T63 place for it).
func applyLayoutDirection() {
    let rightToLeft = Language.current.writesRightToLeft
    for case let window? in [mainWindow, preview] {
        let style = GetWindowLongPtrW(window, GWL_EXSTYLE)
        let wanted = rightToLeft ? style | LONG_PTR(WS_EX_LAYOUTRTL) : style & ~LONG_PTR(WS_EX_LAYOUTRTL)
        guard wanted != style else { continue }
        SetWindowLongPtrW(window, GWL_EXSTYLE, wanted)
        SetWindowPos(window, nil, 0, 0, 0, 0, UINT(SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE))
        InvalidateRect(window, nil, false)
    }
}

/// The stored pick, read once at launch before any word is drawn.
func loadLanguagePick() {
    Language.choice = LanguageMenu.choice(stored: Settings.read(languageKey))
}

func drawSettings(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, w = min(width - 2 * pad, 640)
    var y = pad
    p.pageTitle(RailPage.settings.title, p.box(pad, y, w, 34))
    y += 34 + 18
    y = drawChoiceCard(p, x: pad, y: y, w: w, title: t(.settingsAppearance), names: WindowLook.allCases.map(\.title), picked: WindowLook.allCases.firstIndex(of: windowLook),
                       note: t(.settingsThemeNoteWindows), parts: &parts) { .windowLook($0) } + 14
    y = drawLanguageCard(p, x: pad, y: y, w: w, parts: &parts) + 14
    y = drawLabelCard(p, x: pad, y: y, w: w, parts: &parts) + 14
    y = drawConductorSwitch(p, x: pad, y: y, w: w, parts: &parts) + 14
    y = drawJobSoundCard(p, x: pad, y: y, w: w, parts: &parts) + 14
    y = drawJobMessageCard(p, x: pad, y: y, w: w, parts: &parts) + 14
    y = drawSelfUpdate(p, x: pad, y: y, w: w, parts: &parts)
    return (y + pad, parts)
}

func pickWindowLook(_ index: Int) {
    guard WindowLook.allCases.indices.contains(index), WindowLook.allCases[index] != windowLook else { return }
    windowLook = WindowLook.allCases[index]
    Settings.write(WindowLook.key, windowLook.rawValue)
    guard let mainWindow else { return }
    makeMainGlass(mainWindow)
    InvalidateRect(mainWindow, nil, false)
}

/// A card with a few choices, the one in force on the accent's wash, as many beside each other as every one of them has room for, and what they do under them.
func drawChoiceCard(_ p: Painter, x: Double, y: Double, w: Double, title: String, names: [String], picked: Int?, note: String, parts: inout [Drawn], target: (Int) -> MainTarget) -> Double {
    let inner = w - 32, gap = 8.0, cellH = 28.0
    let widest = (names.map { p.width($0, 12, FW_SEMIBOLD) }.max() ?? 0) + 24 + 4
    func cell(_ columns: Int) -> Double { (inner - Double(columns - 1) * gap) / Double(columns) }
    let columns = [4, 2].first { $0 <= names.count && cell($0) >= widest } ?? 1
    let cellW = cell(columns), lines = (names.count + columns - 1) / columns
    let titleH = max(20, wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: inner * p.k) / p.k), noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: inner * p.k) / p.k
    let gridH = Double(lines) * (cellH + 6) - 6, h = 14 + titleH + 10 + gridH + 10 + noteH + 14, card = p.box(x, y, w, h), shows = p.isVisible(card)
    if shows {
        p.card(card)
        drawWrapped(p.context, title, p.f(13, FW_SEMIBOLD), p.box(x + 16, y + 14, inner, titleH), Ink.white)
    }
    let top = y + 14 + titleH + 10
    for (index, name) in names.enumerated() {
        let on = index == picked
        let b = p.box(x + 16 + Double(index % columns) * (cellW + gap), top + Double(index / columns) * (cellH + 6), cellW, cellH)
        if p.isVisible(b) { p.choice(name, b, on: on) }
        parts.append(Drawn(box: b, target: target(index)) { [title, name, t(on ? .commonSelected : .commonNotSelected)].joined(separator: ", ") })
    }
    if shows { p.wrapped(note, x: x + 16, y: top + gridH + 10, w: inner, 11, FW_NORMAL, Graphite.dim) }
    parts.append(Drawn(box: p.box(x + 16, top + gridH + 10, inner, noteH), target: .message) { note })
    return y + h
}

/// "Language" with the choice in force as a button; pressed, the card lists every choice, the one in force in cyan.
private func drawLanguageCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let inner = w - 32, title = t(.languageTitle)
    let picked = Language.choice
    let current = forcedLanguageTitle ?? LanguageMenu.title(picked)
    let choices = LanguageMenu.choices
    let cellH = 28.0, gap = 6.0
    let columns = LanguageMenu.columns(width: inner, minimum: 170, gap: 8)
    let cellW = (inner - Double(columns - 1) * 8) / Double(columns)
    // The first choice ("Same as Windows - ...") has a row of its own: it is the longest and the one most kept.
    let gridRows = (choices.count - 1 + columns - 1) / columns
    let listH = languageListOpen ? 12 + cellH + gap + Double(gridRows) * (cellH + gap) : 0
    let h = 14 + 28 + listH + 14
    let card = p.box(x, y, w, h)
    let shows = p.isVisible(card)
    if shows {
        p.card(card)
        p.text(title, p.box(x + 16, y + 14, inner / 2, 28), 13, FW_SEMIBOLD, Ink.white)
    }

    let titleW = p.width(title, 13, FW_SEMIBOLD)
    let buttonW = min(p.width(current, 12, FW_SEMIBOLD) + 28 + 18, inner - titleW - 12)
    let button = p.box(x + w - 16 - buttonW, y + 14, buttonW, 28)
    if p.isVisible(button) {
        p.canvas.plain(button, corner: Graphite.control, k: p.k)
        p.text(current, p.box(x + w - 16 - buttonW + 14, y + 14, buttonW - 28 - 14, 28), 12, FW_SEMIBOLD, Ink.white)
        drawText(p.context, languageListOpen ? "\u{E70E}" : "\u{E70D}", p.f(10, FW_NORMAL, Face.icons),
                 p.box(x + w - 16 - 30, y + 14, 18, 28), DT_CENTER | DT_VCENTER, Graphite.dim)
    }
    parts.append(Drawn(box: button, target: .languageMenu) { title + ": " + current })

    guard languageListOpen else { return y + h }
    var top = y + 14 + 28 + 12
    for (index, choice) in choices.enumerated() {
        let b: Box
        if index == 0 {
            b = p.box(x + 16, top, inner, cellH)
            top += cellH + gap
        } else {
            let slot = index - 1, column = slot % columns, row = slot / columns
            b = p.box(x + 16 + Double(column) * (cellW + 8), top + Double(row) * (cellH + gap), cellW, cellH)
        }
        let on = choice == picked, name = LanguageMenu.title(choice)
        if p.isVisible(b) { p.choice(name, b, on: on) }
        parts.append(Drawn(box: b, target: .languageChoice(index)) {
            name + ", " + t(on ? .commonSelected : .commonNotSelected)
        })
    }
    return y + h
}

/// The strip's label: the preview's five switches, the label as it is drawn now and the Mac's note, naming the top bar
/// (owner 2026-12-06: the strip's name on Windows, which has no menu bar).
private func drawLabelCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let inner = w - 32, title = t(.settingsTopBarWindows), note = t(.settingsTopBarNoteWindows)
    let label = menuLabel, pieces = labelPieces(label)
    let size = labelSize(pieces, on: p.window)
    let labelH = Double(size.cy) / p.k
    let noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: inner * p.k) / p.k
    let h = 14 + 20 + 10 + 26 + 12 + labelH + 10 + noteH + 14
    let card = p.box(x, y, w, h)
    let shows = p.isVisible(card)
    if shows {
        p.card(card)
        p.text(title, p.box(x + 16, y + 14, inner, 20), 13, FW_SEMIBOLD, Ink.white)
    }

    let chipsW = min(inner, 360.0), chipW = (chipsW - 4 * 6) / 5
    var top = y + 14 + 20 + 10
    for (index, item) in LabelItem.allCases.enumerated() {
        let on = labelItems.contains(item)
        let b = p.box(x + 16 + Double(index) * (chipW + 6), top, chipW, 26)
        if p.isVisible(b) {
            if on { p.canvas.picked(b, corner: Graphite.control, k: p.k) } else { p.canvas.plain(b, corner: Graphite.control, k: p.k) }
            p.fitted(item.title, b, 12, FW_SEMIBOLD, on ? Graphite.accent : Graphite.dim, DT_CENTER | DT_VCENTER)
        }
        parts.append(Drawn(box: b, target: .labelChip(index)) {
            item.title + ", " + t(on ? .commonSelected : .commonNotSelected)
        })
    }
    top += 26 + 12

    // The label as the strip shows it over a dark photo; its capsules red on a warning, as there.
    let bar = p.box(x + 16, top, Double(size.cx) / p.k, labelH)
    if p.isVisible(bar) {
        // The strip keeps its label left to right in every language, so its copy here does too.
        keepingLeftToRight(bar) {
            drawGlassLabel(pieces, p.context, p.canvas, left: Int32(bar.x.rounded()), top: Int32(bar.y.rounded()),
                           warn: !label.warnings.isEmpty, glass: .over([], blur: 0), glassLeft: 0, on: p.window)
        }
    }
    parts.append(Drawn(box: bar, target: .message) { tf(.settingsTopBarNowWindows, ["label": menuLabel.spoken(for: .windows)]) })
    top += labelH + 10
    if shows { p.wrapped(note, x: x + 16, y: top, w: inner, 11, FW_NORMAL, Graphite.dim) }
    return y + h
}

func toggleLanguageList() {
    languageListOpen.toggle()
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// A pick takes effect at once in every window, as on the Mac: the strip's label, the preview, the main window and
/// its title; the list closes.
func pickLanguage(_ index: Int) {
    let choices = LanguageMenu.choices
    guard choices.indices.contains(index) else { return }
    Language.choice = choices[index]
    Settings.write(languageKey, LanguageMenu.stored(choices[index]))
    languageListOpen = false
    refreshLabel()
    applyLayoutDirection()
    if let preview { InvalidateRect(preview, nil, false) }
    if let mainWindow {
        withWide(currentPage.title) { _ = SetWindowTextW(mainWindow, $0) }
        InvalidateRect(mainWindow, nil, false)
    }
}
