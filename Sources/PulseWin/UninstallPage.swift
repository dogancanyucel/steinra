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

/// The page's state; touched only on the window's thread. Workers hand their results over through `uninstallInbox`.
nonisolated(unsafe) var uninstallPrograms: [WinInstalled]?
nonisolated(unsafe) var uninstallStore: [WinInstalled]?
/// Programs never installed, run from a folder (T85): their own section after the Store apps.
nonisolated(unsafe) var uninstallPortable: [WinInstalled]?
/// What is typed in the search field (owner 2026-11-29); the list shows only programs that match it.
nonisolated(unsafe) var uninstallSearch = ""
nonisolated(unsafe) var uninstallStoreRefusal: Refusal?
nonisolated(unsafe) var uninstallReading = false
nonisolated(unsafe) var uninstallChosen: WinInstalled?
nonisolated(unsafe) var uninstallPieces: [WinFoundPiece]?
/// The chosen program's pieces as last read, while `uninstallPieces` is being read again (`WinUninstallRules.ticks`).
nonisolated(unsafe) var uninstallPiecesBefore: [WinFoundPiece] = []
nonisolated(unsafe) var uninstallStage = UninstallStage.before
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
    case pieces(String, generation: Int, [WinFoundPiece])
    case started(String, Result<InstalledApps.Running, Refusal>)
    case ended(String)
    case storeRemoved(String, Refusal?)
    case moved(String, moved: Int, [InstalledApps.Failure])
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
func startUninstallRead() {
    guard !uninstallReading, let mainWindow, let places = uninstallPlaces else { return }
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
        uninstallInbox.post(.pieces(entry.id, generation: generation, InstalledApps.pieces(entry, all: all, places: places)), to: window)
    }.start()
}

func takeUninstallNews() {
    for news in uninstallInbox.take() {
        switch news {
        case .desktop(let list):
            uninstallPrograms = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .portable(let list):
            uninstallReading = false
            uninstallPortable = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .store(let result):
            switch result {
            case .success(let list):
                uninstallStore = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                uninstallStoreRefusal = nil
            case .failure(let why): uninstallStore = []; uninstallStoreRefusal = why
            }
        case .pieces(let id, let generation, let found):
            guard id == uninstallChosen?.id, generation == uninstallPiecesGeneration else { continue }
            uninstallPieces = found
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
                    uninstallStage = .after
                    startPiecesRead()
                }
            }
        case .ended(let id):
            guard id == uninstallChosen?.id else { continue }
            uninstallRunning = nil
            uninstallStage = .after
            startPiecesRead()
            startUninstallRead()
        case .storeRemoved(let id, let why):
            guard id == uninstallChosen?.id, let name = uninstallChosen?.name else { continue }
            if let why {
                uninstallStage = .before
                uninstallMessage = tf(.unStoreFailedWindows, ["program": name, "reason": why.text])
            } else {
                uninstallStage = .after
                startPiecesRead()
                startUninstallRead()
            }
        case .moved(let id, let moved, let failures):
            guard id == uninstallChosen?.id, let name = uninstallChosen?.name else { continue }
            uninstallStage = .after
            uninstallMessage = WinUninstallWords.result(program: name, moved: moved, failures: failures.map { ($0.piece, $0.why) })
            startPiecesRead()
            startUninstallRead()
        }
    }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func chooseDrawnProgram(_ index: Int) {
    guard index < drawnPrograms.count, uninstallChosen == nil else { return }
    uninstallChosen = drawnPrograms[index]
    uninstallStage = .before
    uninstallMessage = nil
    uninstallTicked = []
    uninstallSeen = []
    uninstallPiecesBefore = []
    scrollY = 0
    startPiecesRead()
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// A row's own Uninstall…: the program's page opens and its uninstall is asked for at once.
func uninstallDrawnProgram(_ index: Int) {
    chooseDrawnProgram(index)
    uninstallChosenProgram()
}

func backToPrograms() {
    guard uninstallStage != .running, uninstallStage != .moving else { return }
    uninstallChosen = nil
    uninstallPieces = nil
    uninstallMessage = nil
    scrollY = 0
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func uninstallChosenProgram() {
    guard let entry = uninstallChosen, uninstallStage == .before, WinUninstallRules.canUninstall(entry),
          let mainWindow, let places = uninstallPlaces else { return }
    let body = entry.isStore ? tf(.unConfirmStoreBodyWindows, ["program": entry.name])
        : entry.isPortable ? tf(.unPortableBodyWindows, ["app": ThisApp.name])
        : tf(.unConfirmBodyWindows, ["app": ThisApp.name])
    guard confirm(title: tf(.unConfirmTitleWindows, ["program": entry.name]), body: body, action: t(.unUninstallActionWindows)) else { return }
    // A portable program has nothing to run (T85): its pieces are offered at once, as after an uninstaller.
    if entry.isPortable {
        uninstallStage = .after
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

func drawUninstall(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    if goneOpen && uninstallChosen == nil { return drawGone(p, width: width) }
    return uninstallChosen == nil ? drawProgramList(p, width: width) : drawChosenProgram(p, width: width)
}

/// A one-line status card; returns its height.
func statusCard(_ p: Painter, _ text: String, x: Double, y: Double, w: Double, busy: Bool) -> Double {
    let textW = w - 28
    let h = max(44, wrappedHeight(p.context, text, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 24)
    p.card(p.box(x, y, w, h))
    drawWrapped(p.context, text, p.f(12, FW_NORMAL), p.box(x + 14, y, textW, h), busy ? Graphite.accent : Ink.white)
    return h
}

func drawProgramList(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    p.pageTitle(RailPage.uninstall.title, p.box(pad, y, inner, 34))
    y += 38
    y += p.wrapped(tf(.unSubtitleWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18
    y += drawGoneCard(p, x: pad, y: y, w: inner, parts: &parts) + 18

    // The Mac's SearchField: a capsule drawn here, Windows' own text box inside it (SearchField.swift).
    let fieldH = 34.0, fieldW = min(inner, 360.0)
    let field = p.box(pad, y, fieldW, fieldH)
    if p.isVisible(field) {
        p.canvas.fillRounded(field, radius: Graphite.control * p.k, searchFieldFill, alpha: 1)
        p.canvas.strokeRounded(field, radius: Graphite.control * p.k, Ink.white, alpha: 0.18, lineWidth: 1 * p.k)
        drawText(p.context, "\u{E721}", p.f(13, FW_NORMAL, Face.icons), p.box(pad + 8, y, 24, fieldH),
                 DT_CENTER | DT_VCENTER, Graphite.dim)  // not words: Segoe Fluent's magnifier
    }
    // Hidden while any of it is under the title band: a text box there would take clicks meant for dragging.
    let fieldBox = p.box(pad + 36, y + 8, fieldW - 36 - 16, fieldH - 16)
    searchFieldPlace = field.y >= titleBand * p.k ? fieldBox.rect : nil
    // Windows draws the box's own grey words, so the text check holds them against its room here.
    if fitCuts != nil { fitCuts?.check(t(.unSearchApps), width: textWidth(p.context, t(.unSearchApps), p.f(13, FW_NORMAL)), room: fieldBox.w - 8 * p.k, .cut) }
    y += fieldH + 18

    var drawn: [WinInstalled] = []
    var shown = 0

    func section(_ title: String, _ list: [WinInstalled]?, refusal: Refusal?) {
        y += p.eyebrow(title, x: pad, y: y, room: inner) + 10
        if let refusal {
            let text = tf(.unStoreUnreadWindows, ["reason": refusal.text])
            let top = y
            y += p.wrapped(text, x: pad, y: y, w: inner, 12, FW_SEMIBOLD, Ink.amber) + 14
            parts.append(Drawn(box: p.box(pad, top, inner, y - top), target: .message) { text })
            return
        }
        guard let list else {
            y += p.state(t(.unReadingWindows), x: pad, y: y, w: inner) + 14
            return
        }
        let matching = list.filter { WinUninstallRules.matches($0, search: uninstallSearch) }
        shown += matching.count
        for entry in matching {
            let h = 50.0, row = drawn.count
            drawn.append(entry)
            let b = p.box(pad, y, inner, h)
            let locked = !WinUninstallRules.canUninstall(entry)
            let size = entry.estimatedBytes.map { Format.diskBytes($0) }
            let detail = factLine([entry.publisher, entry.version])
            if p.isVisible(b) {
                p.card(b)
                var right = pad + inner - 14
                if locked {
                    right = chip(p, t(.unLockedWindows), right: right, y: y + 14, Graphite.dim, draw: true) - 8
                } else {
                    right = p.pill(t(.unUninstall), x: right, y: y + 11, fromRight: true, kind: .filledDestructive).x / p.k - p.originX - 10
                }
                if let size {
                    p.text(size, p.box(right - 110, y, 110, h), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER)
                    right -= 118
                }
                p.text(entry.name, p.box(pad + 14, y + 8, right - pad - 14, 20), 13, FW_SEMIBOLD, locked ? Graphite.dim : Ink.white, mayCut: true)
                p.text(detail, p.box(pad + 14, y + 28, right - pad - 14, 16), 11, FW_NORMAL, Graphite.dim, mayCut: true)
            }
            let said = [entry.name, detail.isEmpty ? nil : detail, size, locked ? t(.unLockedWindows) : nil]
                .compactMap { $0 }.joined(separator: ", ")
            parts.append(Drawn(box: b, target: .unProgram(row)) { said })
            if !locked {
                // Each row's own Uninstall… (owner 2026-11-29: the button was hard to find): the same step as the
                // program page's, which then shows its progress and leftovers.
                let pill = p.pill(t(.unUninstall), x: pad + inner - 14, y: y + 11, fromRight: true, kind: .filledDestructive, draw: false)
                parts.append(Drawn(box: pill, target: .unRowUninstall(row)) { t(.unUninstall) + ", " + entry.name })
            }
            y += h + 8
        }
        y += 14
    }
    section(t(.unSectionProgramsWindows), uninstallPrograms, refusal: nil)
    section(t(.unSectionStoreWindows), uninstallStore, refusal: uninstallStoreRefusal)
    // Only when there is one: most PCs have none, and an empty heading says nothing.
    if uninstallPortable?.isEmpty != true { section(t(.unSectionPortableWindows), uninstallPortable, refusal: nil) }
    if shown == 0, !uninstallSearch.trimmingCharacters(in: .whitespaces).isEmpty, uninstallPrograms != nil {
        let none = t(.bgNothingMatches), h = p.state(none, x: pad, y: y, w: inner)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { none })
        y += h + 14
    }
    drawnPrograms = drawn
    return (y + pad, parts)
}

func drawChosenProgram(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    guard let entry = uninstallChosen else { return (0, []) }
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    let busy = uninstallStage == .running || uninstallStage == .moving
    let backTitle = "\u{2039} " + t(.unBackWindows)  // not words: an arrow before the catalog's words
    let back = p.pill(backTitle, x: pad, y: y, kind: .plain)
    parts.append(Drawn(box: back, target: .unBack) { t(.unBackWindows) })
    y += 28 + 16
    let headTop = y
    p.text(entry.name, p.box(pad, y, inner, 30), 22, FW_BOLD, Ink.white, mayCut: true)
    y += 32
    let detail = factLine([entry.publisher, entry.version])
    if !detail.isEmpty { p.text(detail, p.box(pad, y, inner, 16), 11, FW_NORMAL, Graphite.dim, mayCut: true); y += 20 }
    let head = detail.isEmpty ? entry.name : entry.name + ", " + detail
    parts.append(Drawn(box: p.box(pad, headTop, inner, y - headTop), target: .message) { head })
    y += 10

    let pieces = uninstallPieces ?? []
    let ticked = pieces.filter { uninstallTicked.contains($0.id) }
    let after = uninstallStage == .after || uninstallStage == .moving

    // What the page says and the one action it offers now.
    switch uninstallStage {
    case .before:
        let found = entry.isPortable ? tf(.unPortableBodyWindows, ["app": ThisApp.name]) : tf(.unFoundBodyWindows, ["app": ThisApp.name])
        y += p.wrapped(found, x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 14
        if WinUninstallRules.canUninstall(entry) {
            let b = p.pill(t(.unUninstall), x: pad, y: y, kind: .filledDestructive, height: 36)
            parts.append(Drawn(box: b, target: .unUninstall) { t(.unUninstall) + ", " + entry.name })
        } else {
            _ = chip(p, t(.unLockedWindows), right: pad + p.width(t(.unLockedWindows), 11, FW_SEMIBOLD) + 18, y: y + 3, Graphite.dim, draw: true)
            parts.append(Drawn(box: p.box(pad, y, inner, 28), target: .message) { t(.unLockedWindows) })
        }
        y += 36 + 18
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
        // Nothing left: the line under the list says so; no count and no button for nothing. Nor while it is still being looked for, when
        // "0 of 0" stood over "Reading" (T215, the Mac's 8ff13ba8).
        if uninstallPieces?.isEmpty != false { break }
        y += p.wrapped(t(.unLeftoversBodyWindows), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 10
        let size = DiskWords.total(ticked.filter(\.piece.isOnDisk).map(\.bytes))
        let line = tf(.unParts, ["chosen": numberText(ticked.count), "all": numberText(pieces.count), "size": size])
        p.text(line, p.box(pad, y, inner, 18), 12, FW_SEMIBOLD, Graphite.accent)
        parts.append(Drawn(box: p.box(pad, y, inner, 18), target: .message) { line })
        y += 26
        let move = p.pill(t(.unMoveButtonWindows), x: pad, y: y, kind: busy || ticked.isEmpty ? .plain : .destructive)
        parts.append(Drawn(box: move, target: .unMove) { t(.unMoveButtonWindows) })
        y += 28 + 18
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
        return (y + said + pad, parts)
    }
    if found.isEmpty {
        let text = after ? tf(.unNothingLeftWindows, ["program": entry.name]) : tf(.unNothingFoundWindows, ["app": ThisApp.name])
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
                p.card(b)
                if after {
                    let tick = p.box(pad + 14, y + (h - 18) / 2, 18, 18)
                    if on {
                        p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
                        drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
                    } else {
                        p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                    }
                }
                if let size { p.text(size, p.box(pad + inner - 14 - 110, y, 110, 44), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER) }
                p.pathText(WinUninstallWords.label(f.piece), p.box(textX, y, pad + inner - 14 - 118 - textX, 44), 12, FW_SEMIBOLD,
                           Ink.white)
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
    return (y + pad, parts)
}
