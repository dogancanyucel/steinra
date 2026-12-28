// Uninstall apps' Leftovers of removed programs on Windows (T96, DECISIONS "T96"): the Mac's T49 view.
// A card above the program list opens it; it scans on a worker thread, shows the groups in the Mac's three
// sections (Not used ticked, Check first unticked, In use locked), and Move to Recycle Bin… asks once, removes what
// needs no administrator itself, then hands the rest to one elevated copy of Steinra (`--remove-leftovers`), which
// scans again and removes only what its own scan offers. Rules: `WinGoneRules`; reads and removals: `GoneLeftovers`.
import Foundation
import PulseCore
import PulseGateKit
import PulseText
import PulseWinProbes
import WinSDK

nonisolated(unsafe) var goneOpen = false
nonisolated(unsafe) var goneGroups: [WinGoneGroup]?
/// The last scan could not read what is installed: no folder is shown, and that is not "there are none" (T223).
nonisolated(unsafe) var goneUnread = false
nonisolated(unsafe) var goneScanning = false
nonisolated(unsafe) var goneMoving = false
/// Ticked groups by id; a group seen before keeps the owner's tick when the page looks again (the Mac's rule).
nonisolated(unsafe) var goneTicked: Set<String> = []
nonisolated(unsafe) var goneSeen: Set<String> = []
nonisolated(unsafe) var goneMessage: String?
nonisolated(unsafe) var drawnGone: [WinGoneGroup] = []

let goneWorkMessage = UINT(WM_APP) + 19

enum GoneNews: @unchecked Sendable {
    case scanned([WinGoneGroup], isWhole: Bool)
    case moved(Int, [(WinGonePiece, Refusal)])
}

final class GoneInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var news: [GoneNews] = []
    func post(_ n: GoneNews, to window: UInt) {
        lock.lock(); news.append(n); lock.unlock()
        PostMessageW(HWND(bitPattern: window), goneWorkMessage, 0, 0)
    }
    func take() -> [GoneNews] { lock.lock(); defer { lock.unlock() }; let out = news; news = []; return out }
}
let goneInbox = GoneInbox()

func openGone() {
    guard !goneOpen, !uninstallHolds else { return }
    goneOpen = true
    goneMessage = nil
    uninstallChosen = nil
    uninstallPieces = nil
    uninstallMessage = nil
    regionScroll[uninstallDetailRegion] = 0
    startGoneScan()
}

/// Scans on every visit and after every move: what was removed elsewhere meanwhile no longer shows.
func startGoneScan() {
    guard !goneScanning, let mainWindow, let places = uninstallPlaces else { return }
    goneScanning = true
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        let found = GoneLeftovers.scan(places: places)
        goneInbox.post(.scanned(found.groups, isWhole: found.isWhole), to: window)
    }.start()
}

func takeGoneNews() {
    for news in goneInbox.take() {
        switch news {
        case .scanned(let groups, let isWhole):
            goneScanning = false
            goneUnread = !isWhole
            goneTicked = WinGoneGroup.ticks(goneTicked, seen: goneSeen, before: goneGroups ?? [], now: groups)
            goneSeen.formUnion(groups.map(\.id))
            goneGroups = groups
        case .moved(let moved, let failures):
            goneMoving = false
            goneMessage = WinGoneWords.result(moved: moved, failures: failures)
            startGoneScan()
        }
    }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func toggleGone(_ index: Int) {
    guard index < drawnGone.count, drawnGone[index].canTick, !goneMoving else { return }
    let id = drawnGone[index].id
    if goneTicked.contains(id) { goneTicked.remove(id) } else { goneTicked.insert(id) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The group's first folder in File Explorer, so the owner can look before ticking (the Mac's Show in Finder).
func showGoneFolder(_ index: Int) {
    guard index < drawnGone.count, let folder = drawnGone[index].pieces.first(where: { $0.piece.kind == .folder })?.piece.path else { return }
    openExplorer("\"" + folder + "\"")
}

func moveTickedGone() {
    guard !goneMoving, !goneScanning, let groups = goneGroups, let mainWindow, let places = uninstallPlaces else { return }
    let picked = groups.filter { $0.canTick && goneTicked.contains($0.id) }, chosen = picked.flatMap(\.pieces)
    guard !chosen.isEmpty else { return }
    let pieces = picked.flatMap { g in g.pieces.map { f -> WinGonePiece in var p = f.piece; p.byHand = !g.tickedByDefault; return p } }
    let size = DiskWords.total(chosen.filter { $0.piece.kind == .folder }.map(\.bytes))
    var body = tf(.diskConfirmToRecycleBinWindows, ["size": size])
    if let room = BinRoom.short(chosen.filter { $0.piece.kind == .folder }.map { ($0.piece.path, $0.bytes ?? 0) }, emptied: false) { body += "\n\n" + Refusal.recycleBinFull(room: room).text }
    let keyed: Set<WinGonePiece.Kind> = [.userKey, .machineKey, .runValue, .service]
    if chosen.contains(where: { keyed.contains($0.piece.kind) }) { body += "\n\n" + t(.unRegistryNoteWindows) }
    if chosen.contains(where: { $0.piece.kind == .task }) { body += "\n\n" + t(.lfTaskNoteWindows) }
    let admin = chosen.filter { WinGoneRules.needsAdmin($0.piece, places: places) }.count
    if admin > 0 { body += "\n\n" + tf(.lfAdminOnceWindows, ["count": numberText(admin)]) }
    body += "\n\n" + DiskWords.permanentList(chosen.map { WinGoneWords.label($0.piece) })
    guard confirm(title: tf(.unMoveTitleWindows, ["count": numberText(chosen.count), "size": size]), body: body,
                  action: t(.diskMoveToRecycleBinWindows)) else { return }
    goneMoving = true
    goneMessage = nil
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        // The shell's file operations and the Task Scheduler use COM, which wants its own apartment on this thread.
        CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { CoUninitialize() }
        let own = GoneLeftovers.removeOwn(pieces, places: places, asScanned: true)
        var failures = own.failures.map { ($0.piece, $0.why) }
        if !own.elevate.isEmpty { failures += removeElevated(own.elevate, owner: window) }
        goneInbox.post(.moved(pieces.count - failures.count, failures), to: window)
    }.start()
}

/// Hands `pieces` to one elevated copy of Steinra through Windows' permission prompt and reads its answer; every
/// piece it did not answer for fails with why the copy gave no answer.
func removeElevated(_ pieces: [WinGonePiece], owner: UInt) -> [(WinGonePiece, Refusal)] {
    guard let program = Elevated.ownExecutable(), let folder = Settings.folder else {
        return pieces.map { ($0, .couldNotStart(tool: ThisApp.name)) }
    }
    _ = withWide(folder) { CreateDirectoryW($0, nil) }  // fails harmlessly when the folder is already there
    let request = folder + "\\" + WinGoneRules.requestName, report = folder + "\\" + WinGoneRules.reportName
    // A fresh empty report, so an earlier run's answer is never read as this one's; the copy writes only into it.
    guard let reportID = ElevatedHandoff.newReport(report) else { return pieces.map { ($0, .couldNotStart(tool: ThisApp.name)) } }
    let sha: String
    do { sha = try ElevatedHandoff.writeRequest(pieces.map(\.requestLine).joined(separator: "\n") + "\n", to: request) } catch {
        return pieces.map { ($0, Refusal(error)) }
    }
    let arguments = WinGoneRules.elevatedArguments(request: request, report: report, sha: sha, reportID: reportID)
    let run = Elevated.run(program, WindowsCommandLine.join(arguments), owner: owner, seconds: 600)
    let answers = ElevatedHandoff.readReport(report, id: reportID).map(WinGoneRules.decode) ?? [:]
    let silent: Refusal = switch run {
    case .cancelled: .cancelled
    case .timedOut: .timedOut(tool: ThisApp.name, seconds: 600)
    case .couldNotStart: .couldNotStart(tool: ThisApp.name)
    case .unwatched: .outputUnread(tool: ThisApp.name)
    case .exited(let code): .exitedSilently(tool: ThisApp.name, code: Int32(bitPattern: code))
    }
    return pieces.compactMap { piece in
        guard let answer = answers[piece.id] else { return (piece, silent) }
        guard let why = answer else { return nil }
        if case .fileStillInPlace = why { return (piece, .fileStillInPlace(WinGoneWords.label(piece))) }
        return (piece, why)
    }
}

/// `--remove-leftovers <request> --leftovers-report <report> --request-sha256 <hex> --report-id <id>`, run elevated:
/// removes, writes the report, exits 0; 2 for a request it refuses (nothing removed) - one rewritten since the page wrote
/// it included (T202) - 1 when the report could not be written.
func runLeftoversRemoval() -> Int32 {
    guard let files = WinGoneRules.elevatedFiles(arguments), let places = InstalledApps.places(),
          let text = ElevatedHandoff.readRequest(files.request, sha: files.sha) else { return 2 }
    var seen = Set<String>()
    let asked = text.split(whereSeparator: \.isNewline).compactMap { WinGonePiece.parse(String($0)) }.filter { seen.insert($0.id).inserted }
    guard !asked.isEmpty else { return 2 }
    let outcomes = withCOMApartment { GoneLeftovers.removeElevated(asked: asked, places: places) }
    return ElevatedHandoff.writeReport(WinGoneRules.encode(outcomes), to: files.report, id: files.reportID) ? 0 : 1
}

/// `--gone-scan-log <file>`: the scan as lines (section, reason, size, pieces) and its time, for a check, then exit.
func goneScanLog(_ file: String) -> Int32 {
    guard let places = InstalledApps.places() else { return 2 }
    let started = Date()
    let groups = withCOMApartment { GoneLeftovers.scan(places: places).groups }
    var lines: [String] = []
    for g in groups {
        lines.append("\(g.section) | \(g.name) | \(g.reason) | \(g.bytes)")  // not words: a check's line
        for f in g.pieces {
            let value: String = f.piece.value.map { " | " + $0 } ?? ""
            lines.append("    " + f.piece.kind.rawValue + " | " + f.piece.path + value)
        }
    }
    lines.append(String(format: "groups %d seconds %.2f", groups.count, Date().timeIntervalSince(started)))  // not words: a check's line
    do { try (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8) } catch { return 1 }
    return 0
}

func withCOMApartment<T>(_ body: () -> T) -> T {
    let started = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
    defer { if started >= 0 { CoUninitialize() } }
    return body()
}

// MARK: - Drawing

/// The row above the programs, the Mac's: what removed apps left behind, not a program to pick, so it stands outside the searched list. Returns its height.
func drawGoneRow(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let title = t(.lfRowTitle), weight = goneOpen ? FW_SEMIBOLD : FW_NORMAL
    // As tall as its bold words, picked or not: in a narrow window they take a second line, and all that stands under it moved as it was pressed.
    let textH = wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: (w - 50) * p.k) / p.k, h = max(34, textH + 12), b = p.box(x, y, w, h)
    drawSideRow(p, b, isPicked: goneOpen)
    drawText(p.context, "\u{E7B8}", p.f(16, FW_NORMAL, Face.icons), p.box(x + 8, y, 24, h), DT_CENTER | DT_VCENTER, uninstallHolds ? Graphite.dim : Graphite.accent)  // not words: Segoe Fluent's box
    drawWrapped(p.context, title, p.f(13, weight), p.box(x + 42, y, w - 50, h), uninstallHolds ? Graphite.dim : Ink.white)
    parts.append(Drawn(box: b, target: .goneOpen) { goneOpen ? tf(.diskRowSelected, ["item": title]) : title })
    return h
}

/// A section's colour and sign, the Mac's. Green: nothing uses it. Amber: to look at first. Red: in use, locked.
private func goneLook(_ section: Orphan.Section) -> (ink: UInt32, sign: String) {
    switch section {
    case .unused: (Ink.green, "\u{EC61}")  // not words: Segoe Fluent's ticked disc
    case .check: (Ink.amber, "\u{E7BA}")  // not words: its warning
    case .inUse: (Graphite.dangerWords, "\u{E72E}")  // not words: its lock
    }
}

/// A section's heading, the Mac's: its sign, its title, and how many are in it and how large they are, under the title where they do not stand beside it. Returns its height.
private func drawGoneHeading(_ p: Painter, _ section: Orphan.Section, facts: String, x: Double, y: Double, w: Double) -> Double {
    let look = goneLook(section), title = WinGoneWords.sectionTitle(section), left = x + 28, room = w - 28
    let titleW = p.width(title, 15, FW_SEMIBOLD) + 4
    drawText(p.context, look.sign, p.f(15, FW_NORMAL, Face.icons), p.box(x, y, 20, 22), DT_CENTER | DT_VCENTER, look.ink)
    if titleW + 6 + p.width(facts, 12, FW_NORMAL) + 4 <= room {
        p.text(title, p.box(left, y, titleW, 22), 15, FW_SEMIBOLD, look.ink)
        p.text(facts, p.box(left + titleW + 6, y, room - titleW - 6, 22), 12, FW_NORMAL, Graphite.dim)
        return 22
    }
    let titleH = p.wrapped(title, x: left, y: y, w: room, 15, FW_SEMIBOLD, look.ink)
    return titleH + p.wrapped(facts, x: left, y: y + titleH, w: room, 12, FW_NORMAL, Graphite.dim)
}

/// The right column while the leftovers' row is picked, the Mac's `LeftoversView`: the card, what it is about, the answer, and the three sections.
func drawGone(_ p: Painter, x pad: Double, y top: Double, w inner: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = [], y = top
    let busy = goneScanning || goneMoving, groups = goneGroups ?? []
    let ticked = groups.filter { $0.canTick && goneTicked.contains($0.id) }
    let size = DiskWords.total(ticked.flatMap(\.pieces).filter { $0.piece.kind == .folder }.map(\.bytes))
    let counts = goneGroups == nil ? nil : tf(.lfCount, ["chosen": numberText(ticked.count), "all": numberText(groups.count), "size": size])
    let again = t(.diskScanAgain), move = t(.unMoveButtonWindows)
    y += drawHeadCard(p, x: pad, y: y, w: inner, name: t(.lfRowTitle), counts: counts,
                      buttons: [HeadButton(words: move, spoken: move, kind: busy || ticked.isEmpty ? .plain : .destructive, target: .goneMove),
                                HeadButton(words: again, spoken: again, kind: .plain, target: .goneScan, isDrawn: !busy)], parts: &parts) { x, y in
        drawText(p.context, "\u{E7B8}", p.f(30, FW_NORMAL, Face.icons), p.box(x, y, headPicture, headPicture), DT_CENTER | DT_VCENTER, Graphite.accent)  // not words: Segoe Fluent's box
    } + 14
    let intro = t(.lfIntroWindows)
    let introTop = y
    y += p.wrapped(intro, x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 14
    parts.append(Drawn(box: p.box(pad, introTop, inner, y - introTop), target: .message) { intro })

    if busy {
        let text = goneMoving ? t(.unMoveButtonWindows) : t(.lfScanningWindows)
        let h = statusCard(p, text, x: pad, y: y, w: inner, busy: true)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { text })
        y += h + 14
    }
    if let message = goneMessage {
        let h = statusCard(p, message, x: pad, y: y, w: inner, busy: false)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { message })
        y += h + 14
    }
    if goneGroups != nil, groups.isEmpty || goneUnread, !goneScanning {
        let none = t(goneUnread ? .healthNotRead : .lfNone)
        let h = p.state(none, x: pad, y: y, w: inner)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { none })
        y += h + 10
    }

    var drawn: [WinGoneGroup] = []
    let showTitle = t(.commonShowInExplorerWindows)
    for section in Orphan.Section.allCases {
        let rows = groups.filter { $0.section == section }
        guard !rows.isEmpty else { continue }
        // Its colour, its sign and its words say one thing, never the colour alone (DECISIONS 2026-11-20, T49).
        let bytes = rows.reduce(0) { $0 + $1.bytes }, facts = factLine([numberText(rows.count), bytes > 0 ? Format.diskBytes(bytes) : nil])
        let body = WinGoneWords.sectionBody(section), ink = goneLook(section).ink, head = y + 6
        y = head + drawGoneHeading(p, section, facts: facts, x: pad, y: head, w: inner) + 8
        y += p.wrapped(body, x: pad, y: y, w: inner, 11, FW_NORMAL, Graphite.dim) + 8
        parts.append(Drawn(box: p.box(pad, head, inner, y - head), target: .message) { [WinGoneWords.sectionTitle(section), facts, body].joined(separator: ", ") })
        for g in rows {
            let row = drawn.count
            drawn.append(g)
            let lines = g.pieces.prefix(5).map { WinGoneWords.label($0.piece) } + (g.pieces.count > 5 ? ["\u{2026}"] : [])
            let on = goneTicked.contains(g.id)
            let hasFolder = g.pieces.contains { $0.piece.kind == .folder }
            let reason = WinGoneWords.reason(g)
            let sizeText = g.bytes > 0 ? Format.diskBytes(g.bytes) : nil
            let showW = hasFolder ? 32.0 : 0
            let textX = pad + 44, right = pad + inner - 14 - showW
            // Why it is listed wraps beside the button, and what it holds stands under it (T261).
            let reasonH = max(16, wrappedHeight(p.context, reason, p.f(11, FW_SEMIBOLD), width: (right - textX) * p.k) / p.k), under = 32 + reasonH
            let h = under + 15 * Double(lines.count) + 8
            let b = p.box(pad, y, inner, h)
            if p.isVisible(b) {
                p.card(b, corner: Graphite.row)
                let tick = p.box(pad + 14, y + 14, 18, 18)
                if !g.canTick {
                    drawText(p.context, "\u{E72E}", p.f(13, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, ink)  // not words: Segoe Fluent's lock
                } else if on {
                    p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, ink, alpha: 0.9)
                    drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)  // not words: Segoe Fluent's check mark
                } else {
                    p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                }
                var nameRight = right
                if let sizeText {
                    p.text(sizeText, p.box(right - 110, y + 10, 110, 22), 11, FW_SEMIBOLD, Graphite.dim, DT_RIGHT | DT_VCENTER)
                    nameRight -= 118
                }
                p.text(g.name, p.box(textX, y + 10, nameRight - textX, 22), 13, FW_SEMIBOLD, g.canTick ? Ink.white : Graphite.dim, mayCut: true)
                p.wrapped(reason, x: textX, y: y + 30, w: right - textX, 11, FW_SEMIBOLD, section == .unused ? Graphite.dim : ink)
                for (index, line) in lines.enumerated() {
                    p.pathText(line, p.box(textX, y + under + 15 * Double(index), pad + inner - 14 - textX, 15), 11, FW_NORMAL, Graphite.dim)
                }
            }
            let spoken = ([g.name, sizeText, reason].compactMap { $0 } + lines).joined(separator: ", ")
            parts.append(Drawn(box: b, target: .goneRow(row)) {
                g.canTick ? tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": spoken]) : spoken
            })
            if hasFolder {
                let show = p.box(pad + inner - 14 - 26, y + 8, 26, 26)
                if p.isVisible(b) { drawText(p.context, "\u{E838}", p.f(12, FW_NORMAL, Face.icons), show, DT_CENTER | DT_VCENTER, Graphite.dim) }  // not words: an open folder
                parts.append(Drawn(box: show, target: .goneShow(row)) { showTitle + ", " + g.name })
            }
            y += h + 8
        }
        y += 6
    }
    drawnGone = drawn
    return (y, parts)
}
