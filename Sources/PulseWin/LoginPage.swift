// Open at login, the Mac's login page on Windows (T51), drawn in the Mac's look: what starts by itself at sign-in,
// what starts first, then what is kept off. The user's own entries get Don't open at login, behind a confirmation;
// it writes the switch Settings and Task Manager write, so either turns the entry back on. Steinra's own row is its
// Task Scheduler task (T98), which Settings does not list, so the row itself offers Open at login while it is off. Every-user entries and
// Store apps say "only in Settings" and the card under the list opens Settings there (no admin prompt, owner
// 2026-11-12). A row whose program is open gets Quit now, the Free up memory page's quit with its two confirmations.
// The list is read on a worker thread (351 ms cold, 45 ms warm on the laptop, 2026-11-27) when the page opens, on
// Refresh and after a switch; the page then repaints only with the 5 s program walk, which keeps "running" true.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The page's state; touched only on the window's thread. nil until the first read lands: unknown, never "nothing".
nonisolated(unsafe) var loginItems: [WinStartupItem]?
nonisolated(unsafe) var loginUnread: [(source: WinStartupSource, why: Refusal)] = []
nonisolated(unsafe) var loginReading = false
/// Refresh pressed, or a switch made, while a read was out: one more read follows it, so the list shows the newest.
nonisolated(unsafe) var loginReadAgain = false
/// The answer to the last Don't open at login.
nonisolated(unsafe) var loginNews: String?
/// The rows as last drawn: a button pressed on the screen acts on the row it was drawn on.
nonisolated(unsafe) var drawnLoginItems: [WinStartupItem] = []

let loginWorkMessage = UINT(WM_APP) + 11

final class LoginInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: (items: [WinStartupItem], unread: [(source: WinStartupSource, why: Refusal)])?
    func put(_ r: (items: [WinStartupItem], unread: [(source: WinStartupSource, why: Refusal)])) { lock.lock(); result = r; lock.unlock() }
    func take() -> (items: [WinStartupItem], unread: [(source: WinStartupSource, why: Refusal)])? {
        lock.lock(); defer { lock.unlock() }
        let out = result
        result = nil
        return out
    }
}
let loginInbox = LoginInbox()

func startLoginRead() {
    guard let mainWindow else { return }
    if loginReading { loginReadAgain = true; return }
    loginReading = true
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        loginInbox.put(StartupItems.read())
        PostMessageW(HWND(bitPattern: window), loginWorkMessage, 0, 0)
    }.start()
}

func takeLoginNews() {
    guard let read = loginInbox.take() else { return }
    loginItems = read.items
    loginUnread = read.unread
    loginReading = false
    if loginReadAgain { loginReadAgain = false; startLoginRead() }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The open program a row's Quit now acts on, as Free up memory's rows know it (only programs a normal quit reaches).
func loginRunning(_ item: WinStartupItem) -> WinFreeUp.Row? {
    guard let program = WinStartup.running(item, among: rows.map(\.program), windowsFolder: windowsFolder) else { return nil }
    return rows.first { $0.program == program }
}

/// What the 5 s program walk can change on this page: which rows are open and can be quit, and the quit's message.
func loginShownByWalk() -> [String] {
    (loginItems ?? []).compactMap { item in loginRunning(item).map { item.id + ($0.canQuit ? "+" : "") } }
        + [pageMessage ?? "", forceOffer == nil ? "" : "force"]
}
nonisolated(unsafe) var lastLoginShownByWalk: [String] = []

/// Don't open at login, after the confirmation. One registry value is written and read back (under a millisecond),
/// so it runs here rather than on a worker; the list is then read again.
func turnOffDrawnLogin(_ index: Int) {
    guard index < drawnLoginItems.count else { return }
    let item = drawnLoginItems[index]
    guard item.source.canSwitch, item.state == .on else { return }
    // Steinra's own task is not in Windows Settings: this page is where it comes back on.
    let body = item.source == .steinraTask ? t(.loginRemoveBodySteinraWindows) : t(.loginRemoveBodyWindows)
    guard confirm(title: tf(.loginRemoveTitle, ["app": item.name]), body: body, action: t(.loginDontOpen)) else { return }
    if let refusal = StartupItems.turnOff(item) {
        loginNews = labelledText(item.name, refusal.text)
    } else {
        loginNews = loginRunning(item) == nil ? tf(.loginRemoved, ["app": item.name]) : tf(.loginStillOpen, ["app": item.name])
    }
    startLoginRead()
}

/// Open at login on Steinra's own row while it is off: starting at sign-in again needs no confirmation, as Settings'
/// switch asks none to turn an entry on.
func turnOnDrawnLogin(_ index: Int) {
    guard index < drawnLoginItems.count else { return }
    let item = drawnLoginItems[index]
    guard item.source == .steinraTask, item.state == .off else { return }
    loginNews = StartupItems.turnOn(item).map { labelledText(item.name, $0.text) }
    startLoginRead()
}

func quitDrawnLogin(_ index: Int) {
    guard index < drawnLoginItems.count, let row = loginRunning(drawnLoginItems[index]) else { return }
    loginNews = nil
    quit(row)
}

// MARK: - The page

func drawLogin(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad, dash = "\u{2014}"
    var y = pad
    let refreshTitle = t(.commonRefresh)
    let refresh = p.pill(refreshTitle, x: pad + inner, y: y + 3, fromRight: true, kind: .plain)
    parts.append(Drawn(box: refresh, target: .loginRefresh) { refreshTitle })
    p.pageTitle(RailPage.login.title, p.box(pad, y, refresh.x / p.k - p.originX - pad - 12, 34))
    y += 38 + Painter.titleSlash
    y += p.wrapped(t(.loginSubtitleWindows), x: pad, y: y, w: inner, 12, FW_NORMAL, Ink.dim) + 18

    // The Mac's tiles: what starts, and what is kept off ("—" until the whole list is read).
    let counts = loginItems.flatMap { WinStartup.counts($0, unreadPlaces: loginUnread.count) }
    let starting = counts?.on, keptOff = counts?.off
    let tiles: [(String, String, UInt32)] = [
        (starting.map { numberText($0) } ?? dash, t(.loginTileApps), Rog.warm),
        (keptOff.map { numberText($0) } ?? dash, t(.loginTileKeptOff), Ink.dim),
    ]
    let tileGap = 12.0, tileWidth = (inner - tileGap) / 2, tileHeight = 74.0
    for (index, tile) in tiles.enumerated() {
        let x = pad + Double(index) * (tileWidth + tileGap)
        let b = p.box(x, y, tileWidth, tileHeight)
        p.card(b)
        p.text(tile.0, p.box(x + 14, y + 12, tileWidth - 28, 28), 22, FW_BOLD, tile.2)
        p.eyebrow(tile.1, x: x + 14, y: y + 46)
        parts.append(Drawn(box: b, target: .card(index)) { labelledText(tile.1, tile.0) })
    }
    y += tileHeight + 18

    // What the last Quit asked from here came to, with Force Quit… while the program stays open; then the last switch.
    // A Quit's answer sits beside the row of the program it was asked of while that row shows it running; at the top
    // only when none does (it ended).
    let items = loginItems ?? []
    let answer = pageMessagePage == .login ? pageMessage : nil
    let carriers = answer == nil ? [] : WinFreeUp.answerRows(quitName: quitName, shown: items.map { loginRunning($0)?.program.name ?? "" })
    var forceAt = forceOffer == nil ? nil : carriers.first
    let quitNews = carriers.isEmpty ? answer : nil
    // Reachable ids: group(0) is the unread line below, `.message` the note under the list.
    for (index, (message, offerForce)) in [(quitNews, forceOffer != nil), (loginNews, false)].enumerated() {
        guard let message else { continue }
        let forceTitle = t(.forceQuitEllipsis)
        let reserve = offerForce ? p.width(forceTitle, 12, FW_SEMIBOLD) + 28 + 16 : 0
        let textW = inner - 28 - reserve
        let h = max(48, wrappedHeight(p.context, message, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 24)
        p.card(p.box(pad, y, inner, h))
        drawWrapped(p.context, message, p.f(12, FW_NORMAL), p.box(pad + 14, y, textW, h), Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner - reserve, h), target: .group(1 + index)) { message })
        if offerForce {
            let force = p.pill(forceTitle, x: pad + inner - 14, y: y + (h - 28) / 2, fromRight: true, kind: .destructive)
            parts.append(Drawn(box: force, target: .force) { forceTitle })
        }
        y += h + 18
    }

    if let first = loginUnread.first {
        let text = tf(.loginReadFailedWindows, ["app": ThisApp.name, "reason": first.why.text])
        let top = y
        y += p.wrapped(text, x: pad, y: y, w: inner, 12, FW_SEMIBOLD, Ink.amber) + 14
        parts.append(Drawn(box: p.box(pad, top, inner, y - top), target: .group(0)) { text })
    }

    p.eyebrow(t(.loginAppsHeading), x: pad, y: y)
    y += 14 + 10
    drawnLoginItems = items
    if let loginItems, loginItems.isEmpty, loginUnread.isEmpty {
        p.text(t(.loginNoAppsWindows), p.box(pad, y, inner, 20), 12, FW_NORMAL, Ink.dim)
        y += 20 + 10
    } else if loginItems == nil {
        p.text(t(.runningReading), p.box(pad, y, inner, 20), 12, FW_NORMAL, Ink.dim)
        y += 20 + 10
    }
    for (index, item) in items.enumerated() {
        let missing = item.fileFound == false ? t(.loginMissingWindows) : nil
        let carries = carriers.contains(index)
        let answerH = carries ? answer.map { wrappedHeight(p.context, $0, p.f(11, FW_SEMIBOLD), width: (inner - 28) * p.k) / p.k } ?? 0 : 0
        let h = (missing == nil ? 54.0 : 72.0) + (carries ? answerH + 6 : 0)
        let shows = p.isVisible(p.box(pad, y, inner, h))
        if shows { p.card(p.box(pad, y, inner, h)) }
        var right = pad + inner - 12
        let buttonY = y + 13
        var spoken = [item.name]

        // The right end: the switch or why there is none, then Quit now while the program is open.
        var offBox: Box?, onBox: Box?
        if item.state == .off, item.source == .steinraTask {
            let b = p.pill(t(.sectionLogin), x: right, y: buttonY, fromRight: true, kind: .plain, draw: shows)
            onBox = b
            right = b.x / p.k - p.originX - 8
            spoken.append(t(.loginWontStart))
        } else if item.state == .off {
            right = chip(p, t(.loginWontStart), right: right, y: buttonY + 3, Ink.dim, draw: shows) - 8
            spoken.append(t(.loginWontStart))
        } else if item.source.canSwitch {
            let b = p.pill(t(.loginDontOpen), x: right, y: buttonY, fromRight: true, kind: .destructive, draw: shows)
            offBox = b
            right = b.x / p.k - p.originX - 8
        } else {
            right = chip(p, t(.loginSettingsOnlyWindows), right: right, y: buttonY + 3, Ink.dim, draw: shows) - 8
            spoken.append(t(.loginSettingsOnlyWindows))
        }
        var quitBox: Box?, forceBox: Box?
        if let open = loginRunning(item) {
            if forceAt == index {
                // Still open after its Quit: Force Quit… where Quit now was, one button for the page.
                let b = p.pill(t(.forceQuitEllipsis), x: right, y: buttonY, fromRight: true, kind: .destructive, draw: shows)
                forceBox = b
                forceAt = nil
                right = b.x / p.k - p.originX - 8
            } else if open.canQuit {
                let b = p.pill(t(.loginQuitNow), x: right, y: buttonY, fromRight: true, kind: .plain, draw: shows)
                quitBox = b
                right = b.x / p.k - p.originX - 8
            }
            right = chip(p, t(.commonRunning), right: right, y: buttonY + 3, Rog.charge, draw: shows) - 8
            spoken.append(t(.commonRunning))
        }
        let textW = right - pad - 14
        if shows {
            p.text(item.name, p.box(pad + 14, y + 8, textW, 20), 13, FW_SEMIBOLD, item.state == .on ? Ink.white : Ink.dim)
            p.text(item.command, p.box(pad + 14, y + 28, textW, 16), 11, FW_NORMAL, Ink.dim)
            if let missing { p.text(missing, p.box(pad + 14, y + 46, inner - 28, 16), 11, FW_SEMIBOLD, Ink.amber) }
            if carries, let answer {
                let top = y + (missing == nil ? 48 : 66)
                drawWrapped(p.context, answer, p.f(11, FW_SEMIBOLD), p.box(pad + 14, top, inner - 28, answerH + 2), quitAnswerInk(), centred: false)
            }
        }
        if let missing { spoken.append(missing) }
        if carries, let answer { spoken.append(answer) }
        let said = spoken.joined(separator: ", ")
        parts.append(Drawn(box: p.box(pad, y, right - pad, h), target: .loginRow(index)) { said })
        if let quitBox { parts.append(Drawn(box: quitBox, target: .loginQuit(index)) { tf(.commonQuitApp, ["app": item.name]) }) }
        if let forceBox { parts.append(Drawn(box: forceBox, target: .force) { t(.forceQuitEllipsis) + ", " + item.name }) }
        if let offBox { parts.append(Drawn(box: offBox, target: .loginOff(index)) { t(.loginDontOpen) + ", " + item.name }) }
        if let onBox { parts.append(Drawn(box: onBox, target: .loginOn(index)) { t(.sectionLogin) + ", " + item.name }) }
        y += h + 8
    }

    // The Mac's note under its list (the newer login list it cannot switch), here for every-user and Store entries.
    y += 10
    let note = tf(.loginSettingsOnlyCardWindows, ["app": ThisApp.name])
    let settings = t(.commonOpenSettings)
    let buttonW = p.width(settings, 12, FW_SEMIBOLD) + 28
    let noteW = inner - 28 - buttonW - 16
    let noteH = wrappedHeight(p.context, note, p.f(12, FW_NORMAL), width: noteW * p.k) / p.k
    let h = max(52, noteH + 24)
    p.card(p.box(pad, y, inner, h))
    drawWrapped(p.context, note, p.f(12, FW_NORMAL), p.box(pad + 14, y + (h - noteH) / 2, noteW, noteH + 2), Ink.dim, centred: false)
    parts.append(Drawn(box: p.box(pad, y, noteW + 14, h), target: .message) { note })
    let open = p.pill(settings, x: pad + inner - 14, y: y + (h - 28) / 2, fromRight: true, kind: .prominent)
    parts.append(Drawn(box: open, target: .windowsSettings) { settings })
    y += h
    return (y + pad, parts)
}

/// The Mac's `StateChip`: a small tinted capsule with its word; returns its left edge in points.
func chip(_ p: Painter, _ text: String, right: Double, y: Double, _ colour: UInt32, draw: Bool) -> Double {
    let w = p.width(text, 11, FW_SEMIBOLD) + 18
    let b = p.box(right - w, y, w, 22)
    if draw {
        p.canvas.fillCut(b, cut: Rog.smallCut * p.k, colour) { _ in 0.14 }
        drawText(p.context, text, p.f(11, FW_SEMIBOLD), b, DT_CENTER | DT_VCENTER, colour)
    }
    return right - w
}
