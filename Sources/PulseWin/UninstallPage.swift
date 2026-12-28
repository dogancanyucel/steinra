// Uninstall apps, the Mac's T7 page on Windows (T51), drawn in the Mac's look. The list is Settings' Installed apps:
// desktop programs from the Uninstall keys, then this user's Store apps. Picking one shows what of it is on the PC;
// Uninstall… asks once, then starts the program's own uninstaller (a desktop program registers services, drivers and
// shell extensions only it undoes) or Windows' own removal for a Store app, and waits for it. Steinra then looks again
// and offers what is left, the entry's own pieces ticked, those found by name not (owner, 2026-11-12: everything, like
// IObit, listed first, the owner ticks); Move to Recycle Bin… asks again. Rules: `WinUninstallRules`; reads and moves:
// `InstalledApps`, on worker threads (a big install folder takes seconds to measure).
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// Where the chosen program stands.
enum UninstallStage { case before, running, after, moving }

/// An uninstaller runs or something moves: the page stays with it, so meanwhile no other row is picked, and the rows are pale, as the Mac's list is.
var uninstallHolds: Bool { uninstallStage == .running || uninstallStage == .moving || goneMoving }
/// Whether the card offers Uninstall…: before it has run, and again when it ended with the program still installed - he closed it, or it failed.
var uninstallAsks: Bool { uninstallStage == .before || uninstallStage == .after && uninstallStillThere }

/// The page's state; touched only on the window's thread. Workers hand their results over through `uninstallInbox`.
nonisolated(unsafe) var uninstallPrograms: [WinInstalled]?
nonisolated(unsafe) var uninstallStore: [WinInstalled]?
/// Programs never installed, run from a folder (T85): their own section after the Store apps.
nonisolated(unsafe) var uninstallPortable: [WinInstalled]?
/// What is typed in the search field (owner 2026-11-29); the list shows only programs that match it.
nonisolated(unsafe) var uninstallSearch = ""
nonisolated(unsafe) var uninstallStoreRefusal: Refusal?
nonisolated(unsafe) var uninstallReading = false
/// The list was asked for while it was being read: what was removed meanwhile may be on it, so it is read once more.
nonisolated(unsafe) var uninstallReadAgain = false
nonisolated(unsafe) var uninstallChosen: WinInstalled?
nonisolated(unsafe) var uninstallPieces: [WinFoundPiece]?
/// The chosen program's pieces as last read, while `uninstallPieces` is being read again (`WinUninstallRules.ticks`).
nonisolated(unsafe) var uninstallPiecesBefore: [WinFoundPiece] = []
nonisolated(unsafe) var uninstallStage = UninstallStage.before
/// After its uninstaller the picked program is installed all the same, by Windows' list as the last look at its pieces read it.
nonisolated(unsafe) var uninstallStillThere = false
nonisolated(unsafe) var uninstallRunning: InstalledApps.Running?
/// Ticked pieces by id; a piece seen before keeps the owner's tick when the page looks again (the Mac's rule).
nonisolated(unsafe) var uninstallTicked: Set<String> = []
nonisolated(unsafe) var uninstallSeen: Set<String> = []
/// Counts the looks at the chosen program's pieces: only the latest one's answer is taken. A look started before the
/// uninstaller can end after the look started when it ended (a big install folder takes seconds to measure).
nonisolated(unsafe) var uninstallPiecesGeneration = 0
nonisolated(unsafe) var uninstallMessage: String?
nonisolated(unsafe) var drawnPrograms: [WinInstalled] = []
nonisolated(unsafe) var drawnPieces: [WinFoundPiece] = []

let uninstallWorkMessage = UINT(WM_APP) + 13

enum UninstallNews: @unchecked Sendable {
    case desktop([WinInstalled])
    case store(Result<[WinInstalled], Refusal>)
    case portable([WinInstalled])
    case pieces(String, generation: Int, [WinFoundPiece], isInstalled: Bool)
    case started(String, Result<InstalledApps.Running, Refusal>)
    case ended(String)
    case storeRemoved(String, Refusal?)
    case moved(String, moved: Int, [InstalledApps.Failure])
    case pictures([(String, ProgramPicture?)])
}

final class UninstallInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var news: [UninstallNews] = []
    func post(_ n: UninstallNews, to window: UInt) {
        lock.lock(); news.append(n); lock.unlock()
        PostMessageW(HWND(bitPattern: window), uninstallWorkMessage, 0, 0)
    }
    func take() -> [UninstallNews] { lock.lock(); defer { lock.unlock() }; let out = news; news = []; return out }
}
let uninstallInbox = UninstallInbox()

/// The places, read for each look and each move: Steinra runs from sign-in, and a folder he moved since (the Location tab, OneDrive's backup)
/// was not among the ones no uninstall may take (T223).
var uninstallPlaces: WinPlaces? { InstalledApps.places() }

func uninstallAll() -> [WinInstalled] { (uninstallPrograms ?? []) + (uninstallStore ?? []) + (uninstallPortable ?? []) }

/// Reads the list again on every visit, as the Mac's page does; a program installed meanwhile shows.
/// - changed: something was just removed, so a list that is being read now does not do.
func startUninstallRead(changed: Bool = false) {
    guard !uninstallReading else { uninstallReadAgain = uninstallReadAgain || changed; return }
    guard let mainWindow, let places = uninstallPlaces else { return }
    uninstallReading = true
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        let registered = InstalledApps.registered()
        uninstallInbox.post(.desktop(registered.listed), to: window)
        uninstallInbox.post(.store(InstalledApps.store(windows: places.windows)), to: window)
        // The task read in the search uses COM, which wants its own apartment on this thread.
        uninstallInbox.post(.portable(withCOMApartment { PortablePrograms.find(places: places, installed: registered) }), to: window)
    }.start()
}

func startPiecesRead() {
    guard let entry = uninstallChosen, let mainWindow, let places = uninstallPlaces else { return }
    uninstallPieces = nil
    uninstallPiecesGeneration += 1
    let all = uninstallAll(), window = UInt(bitPattern: mainWindow), generation = uninstallPiecesGeneration
    Thread {
        let now = InstalledApps.registered()
        uninstallInbox.post(.pieces(entry.id, generation: generation, InstalledApps.pieces(entry, all: all, places: places, now: now),
                                    isInstalled: InstalledApps.isBack(entry, shownInstalled: false, now: now)), to: window)
    }.start()
}

func takeUninstallNews() {
    for news in uninstallInbox.take() {
        switch news {
        case .desktop(let list):
            uninstallPrograms = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .portable(let list):
            uninstallReading = false
            if uninstallReadAgain { uninstallReadAgain = false; startUninstallRead() }
            uninstallPortable = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .store(let result):
            switch result {
            case .success(let list):
                uninstallStore = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                uninstallStoreRefusal = nil
            case .failure(let why): uninstallStore = []; uninstallStoreRefusal = why
            }
        case .pictures(let read): takePictures(read)
        case .pieces(let id, let generation, let found, let isInstalled):
            guard id == uninstallChosen?.id, generation == uninstallPiecesGeneration else { continue }
            uninstallPieces = found
            uninstallStillThere = isInstalled
            (uninstallTicked, uninstallSeen) = WinUninstallRules.ticks(
                found: found, uninstalled: uninstallStage == .after || uninstallStage == .moving,
                ticked: uninstallTicked, seen: uninstallSeen, before: uninstallPiecesBefore)
            uninstallPiecesBefore = found
        case .started(let id, let result):
            guard id == uninstallChosen?.id else { continue }
            switch result {
            case .success(let running): uninstallRunning = running
            case .failure(let why):
                uninstallStage = .before
                if let name = uninstallChosen?.name {
                    uninstallMessage = why == .cancelled ? nil : tf(.unStartFailedWindows, ["program": name, "reason": why.text])
                }
                // An uninstaller that is gone leaves only its pieces: offer them, as after an uninstall.
                if why == .systemCode(Int(ERROR_FILE_NOT_FOUND)) || why == .systemCode(Int(ERROR_PATH_NOT_FOUND)) {
                    (uninstallStage, uninstallStillThere) = (.after, false)
                    startPiecesRead()
                }
            }
        case .ended(let id):
            guard id == uninstallChosen?.id else { continue }
            uninstallRunning = nil
            (uninstallStage, uninstallStillThere) = (.after, false)
            startPiecesRead()
            startUninstallRead(changed: true)
        case .storeRemoved(let id, let why):
            guard id == uninstallChosen?.id, let name = uninstallChosen?.name else { continue }
            if let why {
                uninstallStage = .before
                uninstallMessage = tf(.unStoreFailedWindows, ["program": name, "reason": why.text])
            } else {
                (uninstallStage, uninstallStillThere) = (.after, false)
                startPiecesRead()
                startUninstallRead(changed: true)
            }
        case .moved(let id, let moved, let failures):
            guard id == uninstallChosen?.id, let name = uninstallChosen?.name else { continue }
            uninstallStage = .after
            uninstallMessage = WinUninstallWords.result(program: name, moved: moved, failures: failures.map { ($0.piece, $0.why) })
            startPiecesRead()
            startUninstallRead(changed: true)
        }
    }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func chooseDrawnProgram(_ index: Int) {
    guard index < drawnPrograms.count, !uninstallHolds else { return }
    guard goneOpen || uninstallChosen?.id != drawnPrograms[index].id else { return }
    goneOpen = false
    goneMessage = nil
    uninstallChosen = drawnPrograms[index]
    uninstallStage = .before
    uninstallMessage = nil
    uninstallTicked = []
    uninstallSeen = []
    uninstallPiecesBefore = []
    regionScroll[uninstallDetailRegion] = 0
    startPiecesRead()
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func uninstallChosenProgram() {
    guard let entry = uninstallChosen, uninstallAsks, WinUninstallRules.canUninstall(entry),
          let mainWindow, let places = uninstallPlaces else { return }
    let body = entry.isStore ? tf(.unConfirmStoreBodyWindows, ["program": entry.name])
        : entry.isPortable ? tf(.unPortableBodyWindows, ["app": ThisApp.name])
        : tf(.unConfirmBodyWindows, ["app": ThisApp.name])
    guard confirm(title: tf(.unConfirmTitleWindows, ["program": entry.name]), body: body, action: t(.unUninstallActionWindows)) else { return }
    // A portable program has nothing to run (T85): its pieces are offered at once, as after an uninstaller.
    if entry.isPortable {
        (uninstallStage, uninstallStillThere) = (.after, false)
        uninstallMessage = nil
        startPiecesRead()
        InvalidateRect(mainWindow, nil, false)
        return
    }
    uninstallStage = .running
    uninstallMessage = nil
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    if entry.isStore {
        Thread {
            uninstallInbox.post(.storeRemoved(entry.id, InstalledApps.removeStoreApp(entry.key, windows: places.windows)), to: window)
        }.start()
        return
    }
    Thread {
        let started = InstalledApps.startUninstaller(entry.uninstallCommand ?? "", owner: window)
        uninstallInbox.post(.started(entry.id, started), to: window)
        guard case .success(let running) = started else { return }
        InstalledApps.waitForUninstaller(running)
        uninstallInbox.post(.ended(entry.id), to: window)
    }.start()
}

/// Stops waiting for an uninstaller Steinra cannot follow (one that hands its work to a process it did not start).
func lookForLeftoversNow() {
    uninstallRunning?.stopWaiting()
}

func togglePiece(_ index: Int) {
    guard index < drawnPieces.count, uninstallStage == .after else { return }
    let id = drawnPieces[index].id
    if uninstallTicked.contains(id) { uninstallTicked.remove(id) } else { uninstallTicked.insert(id) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func moveTickedPieces() {
    guard let entry = uninstallChosen, uninstallStage == .after, let pieces = uninstallPieces,
          let mainWindow, let places = uninstallPlaces else { return }
    let chosen = pieces.filter { uninstallTicked.contains($0.id) }
    guard !chosen.isEmpty else { return }
    let size = DiskWords.total(chosen.filter(\.piece.isOnDisk).map(\.bytes))
    var body = tf(.diskConfirmToRecycleBinWindows, ["size": size])
    if let room = BinRoom.short(chosen.filter(\.piece.isOnDisk).map { ($0.piece.path, $0.bytes ?? 0) }, emptied: false) { body += "\n\n" + Refusal.recycleBinFull(room: room).text }
    let keyed: Set<WinPiece.Kind> = [.registry, .machineRegistry, .startup, .service]
    if chosen.contains(where: { keyed.contains($0.piece.kind) }) { body += "\n\n" + t(.unRegistryNoteWindows) }
    if chosen.contains(where: { $0.piece.kind == .task }) { body += "\n\n" + t(.lfTaskNoteWindows) }
    // T83: what needs an administrator goes to one elevated copy, one permission prompt; a folder the copy does not
    // take (outside the program places, or still owned) keeps Windows' own question.
    let viaCopy = chosen.compactMap(WinUninstallRules.gonePiece).filter { WinGoneRules.needsAdmin($0, places: places) }.count
    if viaCopy > 0 { body += "\n\n" + tf(.lfAdminOnceWindows, ["count": numberText(viaCopy)]) }
    if chosen.contains(where: { $0.needsAdmin && WinUninstallRules.gonePiece($0) == nil }) { body += "\n\n" + t(.unAdminNoteWindows) }
    body += "\n\n" + DiskWords.permanentList(chosen.map { WinUninstallWords.label($0.piece) })
    guard confirm(title: tf(.unMoveTitleWindows, ["count": numberText(chosen.count), "size": size]), body: body,
                  action: t(.diskMoveToRecycleBinWindows)) else { return }
    uninstallStage = .moving
    uninstallMessage = nil
    InvalidateRect(mainWindow, nil, false)
    let all = uninstallAll(), window = UInt(bitPattern: mainWindow)
    Thread {
        // The shell's file operations use COM, which wants its own apartment on this thread.
        CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { CoUninitialize() }
        // T51's own pieces first (the user's folders and keys), then T96's pass for T83's kinds and the folders the
        // elevated copy takes: what needs no administrator here, the rest in one elevated copy.
        // Installed again while the page stood open: nothing of it goes, its keys and tasks no more than its folders.
        let shown = chosen.contains { $0.stillInstalled != nil }, back = InstalledApps.isBack(entry, shownInstalled: shown)
        let shell = back ? chosen.map(\.piece) : chosen.filter { WinUninstallRules.gonePiece($0) == nil }.map(\.piece)
        let gone = back ? [] : chosen.compactMap { f in WinUninstallRules.gonePiece(f).map { (piece: f.piece, as: $0) } }
        var failures = InstalledApps.remove(shell, entry: entry, all: all, places: places, owner: window, shownInstalled: shown,
                                            byHand: Set(chosen.filter { !$0.tickedByDefault }.map(\.id)), saidUsed: Set(chosen.filter { $0.startedBy != nil }.map(\.id)))
        if !gone.isEmpty {
            let own = GoneLeftovers.removeOwn(gone.map(\.as), places: places)
            var refused = own.failures.map { ($0.piece, $0.why) }
            if !own.elevate.isEmpty {
                refused = refused.filter { if case .stillInstalled = $0.1 { return false }; return true } + removeElevated(own.elevate, owner: window)
                // A startup entry or task whose program sat in a folder the elevated copy just moved goes now (T85).
                let again = own.failures.filter { if case .stillInstalled = $0.why { return true }; return false }.map(\.piece)
                if !again.isEmpty { refused += GoneLeftovers.removeOwn(again, places: places).failures.map { ($0.piece, $0.why) } }
            }
            let byId = Dictionary(gone.map { ($0.as.id, $0.piece) }, uniquingKeysWith: { first, _ in first })
            failures += refused.compactMap { g, why in byId[g.id].map { InstalledApps.Failure(piece: $0, why: why) } }
        }
        uninstallInbox.post(.moved(entry.id, moved: chosen.count - failures.count, failures), to: window)
    }.start()
}

// MARK: - The page

/// The page's two columns, the Mac's (T333; owner, 2026-12-27): the programs at the left, what is picked there at the right, each scrolling by itself as on Clean up disk.
let uninstallSideRegion = 3, uninstallDetailRegion = 4

func drawUninstall(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    p.pageTitle(RailPage.uninstall.title, p.box(pad, y, inner, 34))
    y += 38
    y += p.wrapped(tf(.unSubtitleWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18
    let c = UninstallColumns(pad: pad, inner: inner, top: y, view: pageViewHeight(p))

    /// What `draw` lays out from `top` on, scrolled by itself between `top` and `bottom`; returns its parts, marked with what scrolls them.
    func column(_ id: Int, x: Double, w: Double, top: Double, bottom: Double, takesKeys: Bool = false, _ draw: (Painter) -> (Double, [Drawn])) -> [Drawn] {
        let offset = regionScroll[id] ?? 0, (end, drawn) = p.clipped(top: top, bottom: bottom, scrolled: offset, draw)
        // `draw` says where it ended on the page and a region is asked how tall it is: by the end itself a column scrolled past its last row by all that stands above it.
        let content = end - top
        scrollRegions.append(ScrollRegion(id: id, box: p.box(x, top, w, bottom - top), content: content, takesKeys: takesKeys))
        // One that grew shorter while scrolled is scrolled back, and painted once more at its new place.
        if regionOffset(id, content: content, view: bottom - top) != offset, let mainWindow { InvalidateRect(mainWindow, nil, false) }
        return drawn.map { var part = $0; part.region = id; return part }
    }

    p.card(p.box(c.listX, c.top, c.listWidth, c.bottom - c.top))
    let x = c.listX + 10, w = c.listWidth - 20
    y = c.top + 10
    y += drawGoneRow(p, x: x, y: y, w: w, parts: &parts) + 8
    y += drawProgramSearch(p, x: x, y: y, w: w, parts: &parts) + 8
    let listTop = y, above = parts.count
    parts += column(uninstallSideRegion, x: c.listX, w: c.listWidth, top: listTop, bottom: c.bottom - 8) { drawProgramList($0, x: x, y: listTop, w: w) }
    let detail = column(uninstallDetailRegion, x: c.detailX, w: c.detailWidth, top: c.top, bottom: c.bottom, takesKeys: true) { dp in
        goneOpen ? drawGone(dp, x: c.detailX, y: c.top, w: c.detailWidth)
            : uninstallChosen != nil ? drawChosenProgram(dp, x: c.detailX, y: c.top, w: c.detailWidth)
            : drawNothingPicked(dp, x: c.detailX, y: c.top, w: c.detailWidth, h: c.bottom - c.top)
    }
    // The leftovers' row is the first part; the list's follow `above` in the order they were drawn.
    parts = UninstallColumns.order(parts, detail: detail, picked: goneOpen ? 0 : parts.indices.dropFirst(above).first { index in
        if case .unProgram(let row) = parts[index].target { return drawnPrograms[row].id == uninstallChosen?.id }
        return false
    })
    askForPictures()
    return (c.bottom + pad, parts)
}

/// The right column before anything is picked, the Mac's.
private func drawNothingPicked(_ p: Painter, x: Double, y: Double, w: Double, h: Double) -> (Double, [Drawn]) {
    let title = t(.unPickApp), body = t(.unPickAppBody)
    _ = drawInvitation(p, sign: "\u{E74D}", title: title, body: body, x: x, y: y, w: w, height: h)  // not words: Segoe Fluent's bin
    return (y + h, [Drawn(box: p.box(x, y, w, h), target: .message) { title + ". " + body }])
}

/// A one-line status card; returns its height.
func statusCard(_ p: Painter, _ text: String, x: Double, y: Double, w: Double, busy: Bool) -> Double {
    let textW = w - 28
    let h = max(44, wrappedHeight(p.context, text, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 24)
    p.card(p.box(x, y, w, h), corner: Graphite.note)
    drawWrapped(p.context, text, p.f(12, FW_NORMAL), p.box(x + 14, y, textW, h), busy ? Graphite.accent : Ink.white)
    return h
}

/// The Mac's SearchField in the list's card: a capsule drawn here, Windows' own text box inside it (SearchField.swift). Returns its height.
private func drawProgramSearch(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let h = 30.0, field = p.box(x, y, w, h)
    p.canvas.fillRounded(field, radius: Graphite.control * p.k, searchFieldFill, alpha: 1)
    p.canvas.strokeRounded(field, radius: Graphite.control * p.k, Ink.white, alpha: 0.18, lineWidth: 1 * p.k)
    drawText(p.context, "\u{E721}", p.f(13, FW_NORMAL, Face.icons), p.box(x + 6, y, 24, h), DT_CENTER | DT_VCENTER, Graphite.dim)  // not words: Segoe Fluent's magnifier
    let fieldBox = p.box(x + 34, y + 6, w - 34 - 10, h - 12)
    // Hidden while any of it is under the title band (a low window whose page scrolls): a text box there would take clicks meant for dragging.
    searchFieldPlace = field.y >= titleBand * p.k ? fieldBox.rect : nil
    // Windows' own text box says what it is; the part only keeps its place in the order Tab goes.
    parts.append(Drawn(box: field, target: .searchField) { t(.unSearchApps) })
    // Windows draws the box's own grey words, so the text check holds them against its room here.
    if fitCuts != nil { fitCuts?.check(t(.unSearchApps), width: textWidth(p.context, t(.unSearchApps), p.f(13, FW_NORMAL)), room: fieldBox.w - 8 * p.k, .cut) }
    return h
}

/// A row of the left card on the accent's wash while it is picked.
func drawSideRow(_ p: Painter, _ b: Box, isPicked: Bool) {
    if isPicked { p.canvas.fillRounded(b, radius: Graphite.control * p.k, Graphite.accent, alpha: 0.16) }
}

func drawProgramList(_ p: Painter, x: Double, y top: Double, w: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = [], drawn: [WinInstalled] = [], y = top + 4
    let holds = uninstallHolds

    func section(_ title: String, _ list: [WinInstalled]?, refusal: Refusal?) {
        let shown = list?.filter { WinUninstallRules.matches($0, search: uninstallSearch) }
        // A heading over nothing says nothing: a kind this PC has none of, or one the search finds none of.
        if refusal == nil, shown?.isEmpty == true { return }
        y += p.eyebrow(title, x: x + 4, y: y, room: w - 8) + 6
        if let refusal {
            let text = tf(.unStoreUnreadWindows, ["reason": refusal.text]), top = y
            y += p.wrapped(text, x: x + 4, y: y, w: w - 8, 12, FW_SEMIBOLD, Ink.amber) + 12
            parts.append(Drawn(box: p.box(x, top, w, y - top), target: .message) { text })
            return
        }
        guard let shown else {
            y += p.state(t(.unReadingWindows), x: x + 4, y: y, w: w - 8) + 12
            return
        }
        for entry in shown {
            let h = 34.0, row = drawn.count, b = p.box(x, y, w, h), locked = !WinUninstallRules.canUninstall(entry), picked = !goneOpen && uninstallChosen?.id == entry.id
            drawn.append(entry)
            if p.isVisible(b) {
                drawSideRow(p, b, isPicked: picked)
                drawProgramPicture(p, entry, x: x + 8, y: y + (h - 24) / 2, side: 24, sign: 16, isPale: locked || holds)
                p.text(entry.name, p.box(x + 42, y, w - 42 - (locked ? 28 : 8), h), 13, picked ? FW_SEMIBOLD : FW_NORMAL, locked || holds ? Graphite.dim : Ink.white, mayCut: true)
                if locked { drawText(p.context, "\u{E72E}", p.f(10, FW_NORMAL, Face.icons), p.box(x + w - 26, y, 18, h), DT_CENTER | DT_VCENTER, Graphite.dim) }  // not words: Segoe Fluent's lock
            } else { expectProgramPicture(p, entry, side: 24) }
            let said = [entry.name, locked ? t(.unLockedWindows) : nil].compactMap { $0 }.joined(separator: ", ")
            parts.append(Drawn(box: b, target: .unProgram(row)) { picked ? tf(.diskRowSelected, ["item": said]) : said })
            y += h + 2
        }
        y += 12
    }
    section(t(.unSectionProgramsWindows), uninstallPrograms, refusal: nil)
    section(t(.unSectionStoreWindows), uninstallStore, refusal: uninstallStoreRefusal)
    section(t(.unSectionPortableWindows), uninstallPortable, refusal: nil)
    if drawn.isEmpty, !uninstallSearch.trimmingCharacters(in: .whitespaces).isEmpty, uninstallPrograms != nil {
        let none = t(.bgNothingMatches), h = p.state(none, x: x + 4, y: y, w: w - 8)
        parts.append(Drawn(box: p.box(x, y, w, h), target: .message) { none })
        y += h + 12
    }
    drawnPrograms = drawn
    return (y, parts)
}

/// How a card's name, a program's of any length or the leftovers' title, stands in `w` points of it: 20 pt, smaller down to 14 while it takes more than two lines, then on as many lines as it needs, as the Mac's.
/// `isCut`: a word of it alone is wider than that at 14, and GDI breaks none (a Store app without a name of its own is one long word): one line, its end cut.
func nameFit(_ p: Painter, _ name: String, w: Double) -> (size: Int32, height: Double, isCut: Bool) {
    func taken(_ size: Int32) -> (w: Double, h: Double) { wrappedSize(p.context, name, p.f(size, FW_BOLD), width: w * p.k) }
    // A line is 1.33 of its size high, so three are 4 and two are 2.7.
    let size = FontFit.size(20, smallest: 14) { taken($0).w <= w * p.k && taken($0).h <= Double($0) * 3 * p.k }
    let isCut = taken(size).w > w * p.k
    return (size, isCut ? Double(size) * 1.4 : taken(size).h / p.k, isCut)
}

/// A button on the card over the right column. - isDrawn: false while it may not be pressed; its room stays.
struct HeadButton {
    let words: String, spoken: String, kind: Painter.PillKind, target: MainTarget
    var isDrawn = true
}

/// The card over the right column, the Mac's: a picture, the name, what is known of it, how much is ticked, and the buttons at its right end; under the words where those would be squeezed, and
/// one under the other where even that line is too short (Malayalam's two ran 19 pt past the column in the narrowest window). Returns its height.
/// - tag: a chip in place of the buttons. - buttons: the rightmost first. - picture: drawn from the corner given, `headPicture` wide.
func drawHeadCard(_ p: Painter, x: Double, y: Double, w: Double, name: String, facts: String = "", counts: String? = nil, tag: String? = nil, buttons: [HeadButton],
                  parts: inout [Drawn], picture: (Double, Double) -> Void) -> Double {
    // 16 around, 14 from the picture to the words: the Mac's.
    let left = x + 16 + headPicture + 14, tagW = tag.map { p.width($0, 11, FW_SEMIBOLD) + 18 + 12 } ?? 0
    let controls = RowControls(widths: buttons.map { p.width($0.words, 12, FW_SEMIBOLD) + 28 }, left: left, end: x + w - 16, minimum: buttons.isEmpty ? 0 : 200)
    let textW = controls.textRight - left - tagW, title = nameFit(p, name, w: textW)
    let factsH = facts.isEmpty ? 0 : wrappedHeight(p.context, facts, p.f(11, FW_NORMAL), width: textW * p.k) / p.k + 4
    let countsH = counts.map { wrappedHeight(p.context, $0, p.f(12, FW_SEMIBOLD), width: textW * p.k) / p.k + 4 } ?? 0
    let wordsH = title.height + factsH + countsH, room = max(headPicture, wordsH)
    let h = 16 + room + (controls.inline ? 0 : 12 + Double(controls.lines) * 36 - 8) + 16, b = p.box(x, y, w, h), shows = p.isVisible(b)
    if shows {
        p.card(b)
        picture(x + 16, y + 16 + (room - headPicture) / 2)
        let at = y + 16 + (room - wordsH) / 2
        if title.isCut { p.text(name, p.box(left, at, textW, title.height), title.size, FW_BOLD, Ink.white, mayCut: true) }
        else { p.wrapped(name, x: left, y: at, w: textW, title.size, FW_BOLD, Ink.white) }
        if !facts.isEmpty { p.wrapped(facts, x: left, y: at + title.height + 4, w: textW, 11, FW_NORMAL, Graphite.dim) }
        if let counts { p.wrapped(counts, x: left, y: at + title.height + factsH + 4, w: textW, 12, FW_SEMIBOLD, Ink.white) }
        if let tag { _ = chip(p, tag, right: x + w - 16, y: y + (h - 22) / 2, Graphite.dim, draw: true) }
    }
    parts.append(Drawn(box: b, target: .message) { [name, facts, counts ?? "", tag ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") })
    // Drawn from the left, the order they are read and Tab goes in.
    for (button, place) in zip(buttons, controls.places).reversed() where button.isDrawn {
        let at = controls.inline ? y + (h - 28) / 2 : y + 16 + room + 12 + Double(place.line) * 36
        let pill = p.pill(button.words, x: place.right, y: at, fromRight: true, kind: button.kind, draw: shows)
        parts.append(Drawn(box: pill, target: button.target) { button.spoken })
    }
    return h
}

/// The picture on that card, the Mac's 56 pt.
let headPicture = 56.0

func drawChosenProgram(_ p: Painter, x pad: Double, y top: Double, w inner: Double) -> (Double, [Drawn]) {
    guard let entry = uninstallChosen else { return (top, []) }
    var parts: [Drawn] = [], y = top
    let busy = uninstallStage == .running || uninstallStage == .moving, locked = !WinUninstallRules.canUninstall(entry)
    let pieces = uninstallPieces ?? []
    let ticked = pieces.filter { uninstallTicked.contains($0.id) }
    let after = uninstallStage == .after || uninstallStage == .moving

    // Nothing left: the line under the list says so; no count and no button for nothing. Nor while it is still being looked for, when "0 of 0" stood over "Reading" (T215, the Mac's 8ff13ba8).
    let counts = !after || pieces.isEmpty ? nil : tf(.unParts, ["chosen": numberText(ticked.count), "all": numberText(pieces.count), "size": DiskWords.total(ticked.filter(\.piece.isOnDisk).map(\.bytes))])
    var buttons: [HeadButton] = []
    if uninstallAsks, !locked { buttons.append(HeadButton(words: t(.unUninstall), spoken: t(.unUninstall) + ", " + entry.name, kind: .filledDestructive, target: .unUninstall)) }
    if counts != nil { buttons.append(HeadButton(words: t(.unMoveButtonWindows), spoken: t(.unMoveButtonWindows), kind: busy || ticked.isEmpty ? .plain : .destructive, target: .unMove)) }
    y += drawHeadCard(p, x: pad, y: y, w: inner, name: entry.name, facts: factLine([entry.publisher, entry.version, entry.estimatedBytes.map { Format.diskBytes($0) }]), counts: counts,
                      tag: locked ? t(.unLockedWindows) : nil, buttons: buttons, parts: &parts) { x, y in
        drawProgramPicture(p, entry, x: x, y: y, side: headPicture, sign: 40, isPale: locked)
    } + 14

    // What the page says of the stage it is in.
    switch uninstallStage {
    case .before:
        let found = entry.isPortable ? tf(.unPortableBodyWindows, ["app": ThisApp.name]) : tf(.unFoundBodyWindows, ["app": ThisApp.name])
        y += p.wrapped(found, x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 14
    case .running:
        let text = entry.isStore ? tf(.unRemovingStoreWindows, ["program": entry.name])
            : tf(.unWaitingWindows, ["program": entry.name, "app": ThisApp.name])
        let h = statusCard(p, text, x: pad, y: y, w: inner, busy: true)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { text })
        y += h + 12
        if !entry.isStore {
            let b = p.pill(t(.unLookNowWindows), x: pad, y: y, kind: .plain)
            parts.append(Drawn(box: b, target: .unLookNow) { t(.unLookNowWindows) })
            y += 28 + 18
        }
    case .after, .moving:
        if pieces.isEmpty { break }
        // Still installed, it left nothing behind yet: what is there is the program's own.
        y += p.wrapped(uninstallStillThere ? tf(.unFoundBodyWindows, ["app": ThisApp.name]) : t(.unLeftoversBodyWindows), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 14
    }
    if uninstallStage == .moving {
        let h = statusCard(p, t(.unMoveButtonWindows), x: pad, y: y, w: inner, busy: true)
        y += h + 18
    }
    if let message = uninstallMessage {
        let h = statusCard(p, message, x: pad, y: y, w: inner, busy: false)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { message })
        y += h + 18
    }

    // The pieces by kind; ticks only once the uninstaller has run.
    guard let found = uninstallPieces else {
        let said = p.state(t(.unReadingWindows), x: pad, y: y, w: inner)
        drawnPieces = []
        return (y + said + 8, parts)
    }
    if found.isEmpty {
        let text = after && !uninstallStillThere ? tf(.unNothingLeftWindows, ["program": entry.name]) : tf(.unNothingFoundWindows, ["app": ThisApp.name])
        let h = p.state(text, x: pad, y: y, w: inner)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { text })
        y += h + 10
    }
    var drawn: [WinFoundPiece] = []
    var heading: String?
    for kind in WinPiece.Kind.allCases {
        let group = found.filter { $0.piece.kind == kind }
        guard !group.isEmpty else { continue }
        // The user's and the machine's keys share one heading: the rows say which hive.
        if WinUninstallWords.kind(kind) == heading {
            y -= 14
        } else {
            heading = WinUninstallWords.kind(kind)
            y += p.eyebrow(WinUninstallWords.kind(kind), x: pad, y: y, room: inner) + 10
        }
        for f in group {
            let row = drawn.count
            drawn.append(f)
            let tags = WinUninstallWords.tags(f, after: after), facts = factLine(tags)
            // What is known of a piece wraps and its row grows: two facts of one were 752 pt in 650, in English (T261).
            let textX = after ? pad + 44 : pad + 14, factsW = inner - 14 - (textX - pad)
            let h = 44 + (tags.isEmpty ? 0 : max(16, wrappedHeight(p.context, facts, p.f(11, FW_SEMIBOLD), width: factsW * p.k) / p.k))
            let b = p.box(pad, y, inner, h)
            let on = uninstallTicked.contains(f.id)
            let size = f.bytes.map { Format.diskBytes($0) }
            if p.isVisible(b) {
                p.card(b, corner: Graphite.row)
                if after {
                    let tick = p.box(pad + 14, y + (h - 18) / 2, 18, 18)
                    if on {
                        p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
                        drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
                    } else {
                        p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                    }
                }
                if let size { p.text(size, p.box(pad + inner - 14 - 110, y, 110, 44), 11, FW_SEMIBOLD, Graphite.dim, DT_RIGHT | DT_VCENTER) }
                p.pathText(WinUninstallWords.label(f.piece), p.box(textX, y, pad + inner - 14 - 118 - textX, 44), 12, FW_NORMAL, Ink.white)
                if !tags.isEmpty {
                    p.wrapped(facts, x: textX, y: y + 34, w: factsW, 11, FW_SEMIBOLD,
                              (after && (f.holdsPrograms || f.startedBy != nil)) || f.piece.match == .name || f.hold != nil ? Ink.amber : Graphite.dim)
                }
            }
            let spoken = ([WinUninstallWords.label(f.piece), size].compactMap { $0 } + tags).joined(separator: ", ")
            parts.append(Drawn(box: b, target: .unPiece(row)) {
                after ? tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": spoken]) : spoken
            })
            y += h + 8
        }
        y += 14
    }
    drawnPieces = drawn
    return (y, parts)
}
