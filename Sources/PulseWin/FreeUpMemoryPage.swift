// Free up memory, the Mac's Optimize page on Windows (T51), drawn in the Mac's look (owner's photo, 2026-11-22): the
// tiles, the suggestions with their Quit, what is never suggested, and everything running, biggest first, each with its
// note. The suggestions are `FreeUpPlanner`'s through `WinFreeUp`. Quit is a normal quit (`WM_CLOSE`, the window's own
// close button) after the owner's confirmation; a program still open after the wait gets Force Quit…, which asks a
// second time (owner, 2026-11-12). The confirmations are Windows' task dialogs with the catalog's words.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

nonisolated(unsafe) var rows: [WinFreeUp.Row] = []
/// The rows as last drawn, each by the place it keeps for itself (`RowSlots`): Quit acts on the program it was drawn beside
/// or that had the keyboard. They are read and sorted again every 5 s, also between the press and the release (T229).
nonisolated(unsafe) private var rowSlots = RowSlots<String>(capacity: Int(MainIDBand.row.layout.capacity))
nonisolated(unsafe) private var suggestionSlots = RowSlots<String>(capacity: Int(MainIDBand.suggestedQuit.layout.capacity))
nonisolated(unsafe) private var pagedSlots = RowSlots<String>(capacity: Int(MainIDBand.pagedRow.layout.capacity))
nonisolated(unsafe) var drawnPaged: [Int: WinFreeUp.Row] = [:]
nonisolated(unsafe) var drawnRows: [Int: WinFreeUp.Row] = [:]
nonisolated(unsafe) var drawnSuggestions: [Int: WinFreeUp.Row] = [:]

/// Each program is one row by its file's name, whatever its case (`RunningPrograms.read`).
private func rowKey(_ row: WinFreeUp.Row) -> String { row.program.name.lowercased() }
/// Rows under 50 MB fold away, as the Mac's Running list folds them (`RunningListView.foldBelow`).
nonisolated(unsafe) var showSmall = false
let foldBelow: UInt64 = 50 << 20

/// What the page says about the last Quit (`quitAsking`, `quitDone`, ...); nil before the first one.
nonisolated(unsafe) var pageMessage: String?
/// The page whose Quit `pageMessage` answers (Free up memory, or Open at login's Quit now): each shows only its own.
nonisolated(unsafe) var pageMessagePage: RailPage?
/// The program the answer is about while its rows can still show it (asked, still open, came back); nil once it
/// ended, so a copy opened later never reads "quit" beside it (T51-msg).
nonisolated(unsafe) var quitName: String? {
    // Its processes go with it: Windows gives a number out again, and another program's row said that this one was quit (T223, G3-5).
    didSet { if quitName == nil { quitPIDs = [] } }
}
/// Its processes, those of the copy that came back too: two programs of one name are two rows on Open at login (T223).
nonisolated(unsafe) var quitPIDs: Set<UInt32> = []

/// The answer's words and colour beside a row that carries it: amber while the program stays open.
func quitAnswerInk() -> UInt32 { forceOffer == nil ? Graphite.accent : Ink.amber }

/// A confirmed normal quit whose answer is not in yet. One at a time: Quit waits while one is out.
struct AskedQuit { var program: WinProgram; var askedAt: DWORD }
nonisolated(unsafe) var asked: AskedQuit?
/// The program still open after its normal quit: Force Quit… acts on it, after the second confirmation.
nonisolated(unsafe) var forceOffer: WinProgram?

/// How long a normal quit is given before the page says the program is still open. A program asking to save keeps
/// its process, so this only decides when Force Quit… is offered, never that anything is forced.
let quitGraceMilliseconds: DWORD = 6000

let windowsFolder = RunningPrograms.windowsFolder()
/// Steinra's own executable name, kept without Quit.
let ownName: String = {
    var buffer = [WCHAR](repeating: 0, count: 1024)
    let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
    let path = String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    return path.split(separator: "\\").last.map(String.init) ?? "Steinra.exe"
}()

/// What each process holds compressed or in the page file, as a worker last found it (T301).
nonisolated(unsafe) var pagedHeld: [UInt32: WinFreeUp.Held] = [:]
/// nil: to be asked at the page's next read.
nonisolated(unsafe) var pagedAskedAt: Date?
nonisolated(unsafe) private var pagedIsAsked = false
private let pagedInbox = NewestInbox<[UInt32: WinFreeUp.Held]>()
/// It moves slowly and takes up to a second of a core to ask (`PagedMemory`): as the page opens, after a Quit, and every two minutes while he looks.
let pagedPace: TimeInterval = 120

func readPaged(now: Date = Date()) {
    guard !pagedIsAsked, !rows.isEmpty, !(pagedAskedAt?.isWithin(pagedPace, of: now) ?? false) else { return }
    (pagedAskedAt, pagedIsAsked) = (now, true)
    let pids = rows.flatMap(\.program.pids), window = UInt(bitPattern: mainWindow)
    let starts = rows.reduce(into: [UInt32: Double]()) { all, row in all.merge(row.program.starts) { a, _ in a } }
    Thread {
        let found = PagedMemory.read(pids)
        pagedInbox.put(0, Dictionary(uniqueKeysWithValues: found.map { ($0, WinFreeUp.Held(bytes: $1, started: starts[$0])) }))
        InvalidateRect(HWND(bitPattern: window), nil, false)
    }.start()
}

private func takePaged() {
    guard let found = pagedInbox.take() else { return }
    (pagedHeld, pagedIsAsked) = (found.answer, false)
}

/// Reads how the confirmed quit ended: gone and came back are told at once, still open only after the grace.
func settleQuit(_ programs: [WinProgram]) {
    if let offer = forceOffer, Set(WinFreeUp.runningNow(offer, in: programs)).isDisjoint(with: offer.pids) {
        // It ended by itself (a save prompt answered), or the owner closed it: "still open" is no longer true.
        forceOffer = nil
        pageMessage = tf(.quitDone, ["app": offer.name])
        quitName = nil
    }
    guard let waiting = asked else { return }
    let now = WinFreeUp.runningNow(waiting.program, in: programs)
    let outcome = WinFreeUp.outcome(asked: waiting.program.pids, runningNow: now)
    if outcome == .stillOpen && GetTickCount() &- waiting.askedAt < quitGraceMilliseconds { return }
    asked = nil
    KillTimer(mainWindow, quitTimer)
    let name = waiting.program.name
    pagedAskedAt = nil
    switch outcome {
    case .gone:
        pageMessage = tf(.quitDone, ["app": name])
        quitName = nil
    case .cameBack:
        pageMessage = tf(.quitCameBack, ["app": name])
        quitPIDs = Set(now)  // other processes, the same row
    case .stillOpen:
        pageMessage = tf(.quitStillOpen, ["app": name])
        var still = waiting.program
        still.pids = waiting.program.pids.filter(Set(now).contains)
        forceOffer = still
    }
}

// MARK: - Quit and Force Quit, each behind its own confirmation

/// Windows' task dialog with the catalog's words on both buttons; Cancel is the default, Esc cancels. `parent` nil: the
/// dialog stands alone in the screen's middle (a quit from the preview, with the main window hidden).
func confirm(title: String, body: String, action: String, parent: HWND? = mainWindow) -> Bool {
    questionsOpen += 1  // the timers run on under the dialog: no update installs itself meanwhile (T204)
    defer { questionsOpen -= 1 }
    let actionID: Int32 = 1001
    return withWide(ThisApp.name) { caption in withWide(OlderMarks.forGDI(title)) { instruction in withWide(OlderMarks.forGDI(body)) { content in
        withWide(action) { actionText in withWide(t(.commonCancel)) { cancelText in
            let buttons = [TASKDIALOG_BUTTON(nButtonID: actionID, pszButtonText: actionText),
                           TASKDIALOG_BUTTON(nButtonID: Int32(IDCANCEL), pszButtonText: cancelText)]
            return buttons.withUnsafeBufferPointer { list -> Bool in
                var config = TASKDIALOGCONFIG()
                config.cbSize = UINT(MemoryLayout<TASKDIALOGCONFIG>.size)
                config.hwndParent = parent
                // TDF_ALLOW_DIALOG_CANCELLATION, and TDF_POSITION_RELATIVE_TO_WINDOW when there is a window to sit on.
                config.dwFlags = parent == nil ? 0x0008 : 0x0008 | 0x1000
                // TDF_RTL_LAYOUT: an Arabic question stood from left to right, its full stops at the wrong end (T309).
                if Language.current.writesRightToLeft { config.dwFlags |= 0x2000 }
                config.pszWindowTitle = caption
                config.pszMainInstruction = instruction
                config.pszContent = content
                config.cButtons = UINT(list.count)
                config.pButtons = list.baseAddress
                config.nDefaultButton = Int32(IDCANCEL)
                var pressed: Int32 = 0
                return TaskDialogIndirect(&config, &pressed, nil, nil) == S_OK && pressed == actionID
            }
        }}
    }}}
}

func quitDrawnRow(_ index: Int) {
    guard let row = drawnRows[index] else { return }
    quit(row)
}

func quitSuggestion(_ index: Int) {
    guard let row = drawnSuggestions[index] else { return }
    quit(row)
}

func quitPagedRow(_ index: Int) {
    guard let row = drawnPaged[index] else { return }
    quit(row)
}

/// What of his runs in a program, read anew: the list he pressed on, or a question he answers, may have stood for minutes.
private func workNow(in program: WinProgram) -> WinFreeUp.Note? {
    readJobs()
    return WinFreeUp.work(in: program, sessions: sessionHostPIDs(), jobs: jobHostPIDs())
}

/// The question before a program goes, on whichever page he pressed Quit, says what of his runs in it (T302, the Mac's T282 and T285). His yes is to what it said: a program in which a job
/// has begun meanwhile stays open and is named, and asked again its question says so.
private func mayGo(_ program: WinProgram, title: String, body: String, action: String) -> Bool {
    let told = workNow(in: program)
    guard confirm(title: title, body: [told?.text, body].compactMap { $0 }.joined(separator: "\n\n"), action: action) else { return false }
    guard let now = workNow(in: program), now != told else { return true }
    (pageMessage, pageMessagePage) = (factLine([program.name, now.text]), currentPage)
    // Another program's Force Quit does not stand beside this one's name.
    if let offer = forceOffer, offer.pids != program.pids { forceOffer = nil }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
    return false
}

/// False when nothing was asked: he said no, a job has begun in it, or another Quit is still out.
@discardableResult
func quit(_ row: WinFreeUp.Row) -> Bool {
    guard asked == nil, row.canQuit else { return false }
    let name = row.program.name
    guard mayGo(row.program, title: tf(.jobsQuitTitle, ["app": name]), body: t(.jobsQuitBody), action: t(.commonQuit)) else { return false }
    tellGateHeStops(row.program)
    if ProgramControl.askToClose(row.program) == 0 { tellGateHeStops(row.program, takeBack: true) }
    asked = AskedQuit(program: row.program, askedAt: GetTickCount())
    forceOffer = nil
    pageMessage = tf(.quitAsking, ["app": name])
    pageMessagePage = currentPage
    quitName = name
    quitPIDs = Set(row.program.pids)
    SetTimer(mainWindow, quitTimer, quitPaceMilliseconds, nil)
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
    return true
}

func forceQuitOffered() {
    guard let offer = forceOffer else { return }
    guard mayGo(offer, title: tf(.forceQuitTitle, ["job": offer.name]), body: t(.forceQuitBody), action: t(.forceQuitButton)) else { return }
    tellGateHeStops(offer)
    let end = ProgramControl.forceEnd(offer)
    switch WinFreeUp.forced(ran: end.ran, ended: end.ended) {
    case .done: pageMessage = tf(.jobForceQuitDone, ["job": offer.name])
    // It closed by itself while the question stood.
    case .wasGone: pageMessage = tf(.quitDone, ["app": offer.name])
    case .stillOpen:
        pageMessage = tf(.quitStillOpen, ["app": offer.name])
        return refreshMain()
    }
    forceOffer = nil
    quitName = nil
    refreshMain()
}

// MARK: - The page

/// Draws the page from `p`'s origin; returns its height in points and its drawn parts.
func drawFreeUp(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    takePaged()
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    let r = readings, dash = "\u{2014}"
    var y = pad

    // The Mac's PageHeader: the title and what the page does.
    p.pageTitle(t(.sectionOptimize), p.box(pad, y, inner, 34))
    y += 38
    y += p.wrapped(tf(.optSubtitleWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18

    // Four tiles, the Mac's StatTiles: used, free now, the page file (Windows' swap) and what the suggestions free.
    // `--fit-check` measures the widest a size gets, not what this PC happens to use: a cut in Georgian showed only when 1,000 MB were in
    // use (2026-12-22).
    let size = { (b: UInt64) in Format.bytes(arguments.contains("--fit-check") ? 1_072_693_248 : b) }
    let tiles: [(String, String, UInt32)] = [
        (r.total > 0 ? size(r.used) : dash, t(.optTileUsed), Ink.red),
        (r.total > 0 ? size(r.free) : dash, t(.optTileFree), Ink.green),
        (r.pageFileUsed.map(size) ?? dash, t(.panelPageFile), Ink.amber),
        (rows.isEmpty || jobItems == nil ? dash : size(WinFreeUp.freedBytes(rows)), t(.optTileCouldFree), Graphite.accent),
    ]
    y += p.tiles(tiles, x: pad, y: y, w: inner, parts: &parts) + 18
    y += drawCompression(p, pad: pad, inner: inner, y: y, parts: &parts)

    // Suggestions and the running rows on screen; the last Quit's answer sits beside its program's rows there.
    let suggestions = rows.filter { $0.note == .suggested }
    let big = rows.filter { $0.program.bytes >= foldBelow }, small = rows.filter { $0.program.bytes < foldBelow }
    let shown = big + (showSmall ? small : [])
    let paged = WinFreeUp.paged(rows, held: pagedHeld)
    let answer = pageMessagePage == .freeUp ? pageMessage : nil
    let carriers = answer == nil ? [] : WinFreeUp.answerRows(quitName: quitName, shown: (suggestions + paged.map(\.row) + shown).map(\.program.name))
    let forceTitle = t(.forceQuitEllipsis)
    // Force Quit… goes on the first row that carries the answer (one button, one id).
    var forceAt = forceOffer == nil ? nil : carriers.first

    // No row on screen is that program (it ended, or it is folded away): the answer at the top, as before.
    if let message = answer, carriers.isEmpty {
        let reserve = forceOffer == nil ? 0 : p.width(forceTitle, 12, FW_SEMIBOLD) + 28 + 16
        let textW = inner - 28 - reserve
        let textH = wrappedHeight(p.context, message, p.f(12, FW_NORMAL), width: textW * p.k) / p.k
        let h = max(48, textH + 24)
        let b = p.box(pad, y, inner, h)
        p.card(b, corner: Graphite.note)
        drawWrapped(p.context, message, p.f(12, FW_NORMAL), p.box(pad + 14, y, textW, h), Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner - reserve, h), target: .message) { message })
        if forceOffer != nil {
            let force = p.pill(forceTitle, x: pad + inner - 14, y: y + (h - 28) / 2, fromRight: true, kind: .destructive)
            parts.append(Drawn(box: force, target: .force) { forceTitle })
        }
        y += h + 18
    }

    /// The answer under a row's name, wrapped; returns its height (0 when the row carries none).
    func answerHeight(_ place: Int, width: Double) -> Double {
        guard let answer, carriers.contains(place) else { return 0 }
        return wrappedHeight(p.context, answer, p.f(11, FW_SEMIBOLD), width: width * p.k) / p.k
    }

    // Suggested: the biggest idle programs, each with its Quit.
    y += p.eyebrow(t(.optSuggested), x: pad, y: y, room: inner) + 10
    let now = Date(), suggested = suggestionSlots.take(suggestions, by: rowKey, now: now)
    drawnSuggestions = suggested.rows
    // Before the first list of programs nothing is known, so nothing is claimed; the heading below says it is being read.
    if suggestions.isEmpty, !rows.isEmpty, jobItems != nil {
        y += p.state(tf(.jobsNothingToClose, ["size": Format.bytes(300 << 20)]), x: pad, y: y, w: inner) + 10
    }
    for (index, row) in suggestions.enumerated() {
        let carriesForce = forceAt == index, slot = suggested.places[rowKey(row)] ?? noPlace
        let buttonTitle = carriesForce ? forceTitle : t(.commonQuit)
        let buttonW = p.width(buttonTitle, 12, FW_SEMIBOLD) + 28
        let textX = pad + 48, textW = inner - 48 - 12 - buttonW - 12 - 90 - 8
        let said = answerHeight(index, width: textW)
        let h = said == 0 ? 48.0 : 30 + said + 10
        p.card(p.box(pad, y, inner, h), corner: Graphite.row)
        drawText(p.context, "\u{E737}", p.f(18, FW_NORMAL, Face.icons), p.box(pad + 12, y, 28, said == 0 ? h : 40), DT_CENTER | DT_VCENTER, Graphite.accent)
        let button = p.pill(buttonTitle, x: pad + inner - 12, y: y + 10, fromRight: true, kind: .destructive)
        let size = Format.bytes(row.program.bytes)
        let sizeX = button.x / p.k - p.originX - 12 - 90
        p.fitted(size, p.box(sizeX, y, 90, said == 0 ? h : 48), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER)
        p.text(row.program.name, p.box(textX, y, sizeX - textX - 8, said == 0 ? h : 48), 13, FW_SEMIBOLD, Ink.white, mayCut: true)
        if said > 0, let answer {
            drawWrapped(p.context, answer, p.f(11, FW_SEMIBOLD), p.box(textX, y + 30, textW, said + 2), quitAnswerInk(), centred: false)
            parts.append(Drawn(box: p.box(pad, y, button.x / p.k - p.originX - pad, h), target: .group(10 + index)) {
                row.program.name + ", " + answer
            })
        }
        if carriesForce {
            parts.append(Drawn(box: button, target: .force) { forceTitle + ", " + row.program.name })
            forceAt = nil
        } else {
            parts.append(Drawn(box: button, target: .suggestedQuit(slot)) { tf(.commonQuitApp, ["app": row.program.name]) + ", " + size })
        }
        y += h + 8
    }
    y += 4
    y += p.wrapped(tf(.optNeverSuggestedWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 11, FW_NORMAL, Graphite.dim) + 22

    /// The widest a size gets, four digits of either unit: Georgian's "1000 მეგაბაიტი" is wider than the 80 pt that do for every other language.
    let sizeRoom = [UInt64(1000) << 20, 107_266_808_217].map { p.width(Format.bytes($0), 12, FW_SEMIBOLD).rounded(.up) }.reduce(80, max)
    /// One program's row with its Quit, or why it has none.
    /// - place: among all the rows that can carry a Quit's answer. - detail: said before the note.
    func programRow(_ row: WinFreeUp.Row, place: Int, detail: String? = nil, size: String, ink: UInt32, processes: String, target: MainTarget, quit: MainTarget) {
        let carriesForce = forceAt == place
        let carries = answer != nil && carriers.contains(place)
        let told = [detail, row.note?.text].compactMap { $0 }
        let note = carries ? answer : told.isEmpty ? nil : told.joined(separator: "\n")
        // Laid out always, drawn only in view (Painter.isVisible); the size of the right end is known before drawing.
        var right = pad + inner - 12
        let buttonTitle: String? = carriesForce ? forceTitle : row.canQuit ? t(.commonQuit) : nil
        if let buttonTitle { right -= p.width(buttonTitle, 12, FW_SEMIBOLD) + 28 + 12 }
        right -= sizeRoom + 12
        if !processes.isEmpty { right -= 110 + 8 }
        let nameW = right - pad - 14
        let said = carries ? answerHeight(place, width: nameW) : 0
        // A note under the name wraps and grows its row: Malayalam's Claude note is 507 pt in 472 at 820 (T185).
        let noteH = note.map { wrappedHeight(p.context, $0, p.f(11, FW_NORMAL), width: nameW * p.k) / p.k } ?? 0
        let h = note == nil ? 44.0 : carries ? 30 + said + 10 : max(54, 28 + noteH + 10)
        let shows = p.isVisible(p.box(pad, y, inner, h))
        if shows { p.card(p.box(pad, y, inner, h), corner: Graphite.row) }
        // A row that carries the answer keeps its button and size on its first line; the answer wraps below.
        let line = carries ? 48.0 : h
        var edge = pad + inner - 12
        var buttonBox: Box?
        if let buttonTitle {
            let b = p.pill(buttonTitle, x: edge, y: y + (line - 28) / 2, fromRight: true, kind: .destructive, draw: shows)
            buttonBox = b
            edge = b.x / p.k - p.originX - 12
        }
        if shows { p.fitted(size, p.box(edge - sizeRoom, y, sizeRoom, line), 12, FW_SEMIBOLD, ink, DT_RIGHT | DT_VCENTER) }
        edge -= sizeRoom + 12
        if !processes.isEmpty, shows {
            p.fitted(processes, p.box(edge - 110, y, 110, line), 11, FW_NORMAL, Graphite.dim, DT_RIGHT | DT_VCENTER)
        }
        if shows, carries, let note {
            p.text(row.program.name, p.box(pad + 14, y + 8, nameW, 20), 13, FW_SEMIBOLD, Ink.white, mayCut: true)
            drawWrapped(p.context, note, p.f(11, FW_SEMIBOLD), p.box(pad + 14, y + 30, nameW, said + 2), quitAnswerInk(), centred: false)
        } else if shows, let note {
            p.text(row.program.name, p.box(pad + 14, y + 8, nameW, 20), 13, FW_SEMIBOLD, Ink.white, mayCut: true)
            p.wrapped(note, x: pad + 14, y: y + 28, w: nameW, 11, FW_NORMAL, row.note == .suggested ? Graphite.accent : Graphite.dim)
        } else if shows {
            p.text(row.program.name, p.box(pad + 14, y, nameW, h), 13, FW_SEMIBOLD, Ink.white, mayCut: true)
        }
        let spoken = ([row.program.name, processes, size] + (carries ? [answer ?? ""] : told)).filter { !$0.isEmpty }.joined(separator: ", ")
        let rowBox = p.box(pad, y, (buttonBox.map { $0.x / p.k - p.originX } ?? pad + inner) - pad, h)
        parts.append(Drawn(box: rowBox, target: target) { spoken })
        if let buttonBox, carriesForce {
            parts.append(Drawn(box: buttonBox, target: .force) { forceTitle + ", " + row.program.name })
            forceAt = nil
        } else if let buttonBox {
            parts.append(Drawn(box: buttonBox, target: quit) { tf(.commonQuitApp, ["app": row.program.name]) })
        }
        y += h + 8
    }

    // Before the whole list, as on the Mac: whose memory Windows has compressed or moved into the page file.
    let pagedPlaces = pagedSlots.take(paged.map(\.row), by: rowKey, now: now)
    drawnPaged = pagedPlaces.rows
    if !paged.isEmpty {
        y += p.eyebrow(t(.swapTitle), x: pad, y: y, room: inner) + 6
        y += p.wrapped(t(.swapNoteWindows), x: pad, y: y, w: inner, 11, FW_NORMAL, Graphite.dim) + 10
    }
    for (index, one) in paged.enumerated() {
        let slot = pagedPlaces.places[rowKey(one.row)] ?? noPlace, part = Format.bytes(one.bytes)
        programRow(one.row, place: suggestions.count + index, detail: tf(.swapRow, ["part": part, "whole": Format.bytes(one.row.program.bytes + one.bytes)]), size: part, ink: Ink.amber,
                   processes: "", target: .pagedRow(slot), quit: .pagedQuit(slot))
    }
    if !paged.isEmpty { y += 14 }

    // Everything running, biggest first; the small ones fold away.
    y += p.eyebrow(rows.isEmpty ? t(.runningReading) : tf(.runningHeading, ["count": numberText(rows.count)]), x: pad, y: y, room: inner) + 10
    let listed = rowSlots.take(shown, by: rowKey, now: now)
    drawnRows = listed.rows
    for (index, row) in shown.enumerated() {
        let slot = listed.places[rowKey(row)] ?? noPlace
        programRow(row, place: suggestions.count + paged.count + index, size: Format.bytes(row.program.bytes), ink: Graphite.accent,
                   processes: row.program.pids.count > 1 ? tf(.runningProcesses, ["count": numberText(row.program.pids.count)]) : "", target: .row(slot), quit: .quit(slot))
    }
    if !small.isEmpty {
        let title = showSmall ? t(.runningHideSmall)
            : tf(.runningShowSmall, ["count": numberText(small.count),
                                     "size": Format.bytes(small.reduce(0) { $0 + $1.program.bytes })])
        let toggle = p.pill(title, x: pad, y: y + 4, kind: .plain)
        parts.append(Drawn(box: toggle, target: .toggleSmall) { title })
        y += 4 + 28 + 8
    }
    return (y + pad, parts)
}
