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
    goneOpen = true
    goneMessage = nil
    scrollY = 0
    startGoneScan()
}

func closeGone() {
    guard !goneMoving else { return }
    goneOpen = false
    goneMessage = nil
    scrollY = 0
    startUninstallRead()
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

/// The card above the program list that opens the leftovers; returns its height.
func drawGoneCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let title = t(.lfRowTitle), body = t(.lfCardBodyWindows), button = t(.lfShowWindows)
    let buttonW = p.width(button, 12, FW_SEMIBOLD) + 28
    let textW = w - 28 - buttonW - 16
    let h = max(64, wrappedHeight(p.context, body, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 46)
    let b = p.box(x, y, w, h)
    if p.isVisible(b) {
        p.card(b)
        p.text(title, p.box(x + 14, y + 10, textW, 20), 13, FW_SEMIBOLD, Ink.white)
        p.wrapped(body, x: x + 14, y: y + 32, w: textW, 12, FW_NORMAL, Graphite.dim)
    }
    parts.append(Drawn(box: b, target: .message) { title + ", " + body })
    let show = p.pill(button, x: x + w - 14, y: y + (h - 28) / 2, fromRight: true, kind: .prominent)
    parts.append(Drawn(box: show, target: .goneOpen) { button })
    return h
}

func drawGone(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    let busy = goneScanning || goneMoving
    let back = p.pill("\u{2039} " + t(.unBackWindows), x: pad, y: y, kind: .plain)  // not words: an arrow before the catalog's words
    parts.append(Drawn(box: back, target: .goneBack) { t(.unBackWindows) })
    y += 28 + 16
    p.pageTitle(t(.lfRowTitle), p.box(pad, y, inner, 34))
    y += 38
    let intro = t(.lfIntroWindows)
    let introTop = y
    y += p.wrapped(intro, x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 14
    parts.append(Drawn(box: p.box(pad, introTop, inner, y - introTop), target: .message) { intro })

    let groups = goneGroups ?? []
    let ticked = groups.filter { $0.canTick && goneTicked.contains($0.id) }
    let size = DiskWords.total(ticked.flatMap(\.pieces).filter { $0.piece.kind == .folder }.map(\.bytes))
    if goneGroups != nil {
        let line = tf(.lfCount, ["chosen": numberText(ticked.count), "all": numberText(groups.count), "size": size])
        p.text(line, p.box(pad, y, inner, 18), 12, FW_SEMIBOLD, Graphite.accent)
        parts.append(Drawn(box: p.box(pad, y, inner, 18), target: .message) { line })
        y += 26
    }
    let again = p.pill(t(.diskScanAgain), x: pad, y: y, kind: .plain, draw: !busy)
    if !busy { parts.append(Drawn(box: again, target: .goneScan) { t(.diskScanAgain) }) }
    let moveX = busy ? pad : again.right / p.k - p.originX + 10
    let move = p.pill(t(.unMoveButtonWindows), x: moveX, y: y, kind: busy || ticked.isEmpty ? .plain : .destructive)
    parts.append(Drawn(box: move, target: .goneMove) { t(.unMoveButtonWindows) })
    y += 28 + 18

    if busy {
        let text = goneMoving ? t(.unMoveButtonWindows) : t(.lfScanningWindows)
        let h = statusCard(p, text, x: pad, y: y, w: inner, busy: true)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { text })
        y += h + 18
    }
    if let message = goneMessage {
        let h = statusCard(p, message, x: pad, y: y, w: inner, busy: false)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { message })
        y += h + 18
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
        // Each section has its heading and its words, never colour alone (DECISIONS 2026-11-20, T49).
        y += p.eyebrow(WinGoneWords.sectionTitle(section), x: pad, y: y, room: inner) + 6
        let body = WinGoneWords.sectionBody(section)
        let bodyTop = y
        y += p.wrapped(body, x: pad, y: y, w: inner, 11, FW_NORMAL, Graphite.dim) + 10
        parts.append(Drawn(box: p.box(pad, bodyTop, inner, y - bodyTop), target: .message) {
            WinGoneWords.sectionTitle(section) + ", " + body
        })
        for g in rows {
            let row = drawn.count
            drawn.append(g)
            let lines = g.pieces.prefix(5).map { WinGoneWords.label($0.piece) } + (g.pieces.count > 5 ? ["\u{2026}"] : [])
            let on = goneTicked.contains(g.id)
            let hasFolder = g.pieces.contains { $0.piece.kind == .folder }
            let reason = WinGoneWords.reason(g)
            let sizeText = g.bytes > 0 ? Format.diskBytes(g.bytes) : nil
            let showW = hasFolder ? p.width(showTitle, 12, FW_SEMIBOLD) + 28 + 10 : 0
            let textX = pad + 44, right = pad + inner - 14 - showW
            // Why it is listed wraps beside the button, and what it holds stands under it (T261).
            let reasonH = max(16, wrappedHeight(p.context, reason, p.f(11, FW_SEMIBOLD), width: (right - textX) * p.k) / p.k), under = 32 + reasonH
            let h = under + 15 * Double(lines.count) + 8
            let b = p.box(pad, y, inner, h)
            if p.isVisible(b) {
                p.card(b)
                let tick = p.box(pad + 14, y + 14, 18, 18)
                if !g.canTick {
                    drawText(p.context, "\u{E72E}", p.f(13, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, Graphite.dim)  // not words: Segoe Fluent's lock
                } else if on {
                    p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
                    drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)  // not words: Segoe Fluent's check mark
                } else {
                    p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                }
                var nameRight = right
                if let sizeText {
                    p.text(sizeText, p.box(right - 110, y + 10, 110, 22), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER)
                    nameRight -= 118
                }
                p.text(g.name, p.box(textX, y + 10, nameRight - textX, 22), 13, FW_SEMIBOLD, g.canTick ? Ink.white : Graphite.dim, mayCut: true)
                p.wrapped(reason, x: textX, y: y + 30, w: right - textX, 11, FW_SEMIBOLD, section == .unused ? Graphite.dim : Ink.amber)
                for (index, line) in lines.enumerated() {
                    p.pathText(line, p.box(textX, y + under + 15 * Double(index), pad + inner - 14 - textX, 15), 11, FW_NORMAL, Graphite.dim)
                }
            }
            let spoken = ([g.name, sizeText, reason].compactMap { $0 } + lines).joined(separator: ", ")
            parts.append(Drawn(box: b, target: .goneRow(row)) {
                g.canTick ? tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": spoken]) : spoken
            })
            if hasFolder {
                let show = p.pill(showTitle, x: pad + inner - 14, y: y + 10, fromRight: true, kind: .plain, draw: p.isVisible(b))
                parts.append(Drawn(box: show, target: .goneShow(row)) { showTitle + ", " + g.name })
            }
            y += h + 8
        }
        y += 14
    }
    drawnGone = drawn
    return (y + pad, parts)
}
