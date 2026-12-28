// Update drivers & apps' makers' updaters (T94 part 3, DECISIONS "T94"): for each maker whose parts this PC has
// (Intel, NVIDIA, ASUS) its own updater, which reaches the newest drivers and BIOS before Windows Update does - Open
// when it is installed, Install through winget when it is not, after a confirmation that says installing accepts its
// license terms. Finding it reads only this PC, so the rows show before any Check for updates; it reads files (190 ms
// cold on the laptop, PLAN.md "T94 part 3"), so it runs on a worker thread, never the window's.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// nil until the first read lands; read again on Check for updates and after an install (the old rows stay meanwhile).
nonisolated(unsafe) var makerUpdaters: [MakerUpdaters.Found]?
nonisolated(unsafe) var makersReading = false
/// The updater winget is installing now; one install at a time on the whole page.
nonisolated(unsafe) var makerInstalling: WinMakerUpdater?
/// The rows as last drawn: a button pressed on the screen acts on the row it was drawn on.
nonisolated(unsafe) var drawnMakers: [MakerUpdaters.Found] = []

/// Open on an installed updater; Install (confirmation, then winget on a worker thread) on a missing one.
func actOnDrawnMaker(_ index: Int) {
    guard index < drawnMakers.count, let mainWindow else { return }
    let found = drawnMakers[index]
    let name = ["program": found.updater.name]  // not words: an argument's name
    if let target = found.target {
        if !MakerUpdaters.open(target) {
            updNews = (tf(.updMakerOpenFailedWindows, name), false)
            InvalidateRect(mainWindow, nil, false)
        }
        return
    }
    guard !updatesActivity.appInstallWaits else { return }
    guard confirm(title: tf(.updConfirmTitleWindows, ["update": found.updater.name]),  // not words: an argument's name
                  body: t(.updMakerConfirmBodyWindows) + "\n" + t(.commonWindowsMayAsk), action: t(.updInstallWindows)) else { return }
    makerInstalling = found.updater
    appStillOpen = nil
    updNews = (tf(.updMakerInstallingWindows, name), false)
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    let updater = found.updater
    Thread {
        updatesInbox.put(.makerInstalled(updater, MakerUpdaters.install(updater)))
        PostMessageW(HWND(bitPattern: window), updatesWorkMessage, 0, 0)
    }.start()
}

/// One install's answer on the page; the rows are read again, so an installed updater turns to Open.
func takeMakerInstall(_ updater: WinMakerUpdater, _ install: WingetApps.Install) {
    makerInstalling = nil
    let name = ["program": updater.name]  // not words: an argument's name
    let news: (String, Bool) = switch install {
    case .finished(.installed): (tf(.updMakerInstalledWindows, name), false)
    case .finished(.needsRestart): (tf(.updMakerRestartWindows, name), false)
    case .finished(.cancelled): (tf(.updMakerCancelledWindows, name), false)
    case .finished(.failed(let code)): (tf(.updMakerFailedWindows, ["program": updater.name, "code": updateErrorText(code)]), false)
    // WinMakers.outcome turns every other answer into failed(code); kept apart so a new case is not read as success.
    case .finished(.inUse), .finished(.notOffered): (tf(.updMakerNoAnswerWindows, name), false)
    case .couldNotStart where WingetApps.exe() == nil: (t(.updWingetMissingWindows), false)
    case .couldNotStart: (Refusal.couldNotStart(tool: "winget").text, false)  // not words: a tool's name
    case .timedOut: (tf(.updMakerNoAnswerWindows, name), false)
    }
    updNews = (news.0, news.1)
    readMakerUpdaters()
}

/// Finds the updaters on a worker thread; the page draws them when the answer lands.
func readMakerUpdaters() {
    guard !makersReading, let mainWindow else { return }
    makersReading = true
    let window = UInt(bitPattern: mainWindow)
    Thread {
        updatesInbox.put(.makersFound(MakerUpdaters.find()))
        PostMessageW(HWND(bitPattern: window), updatesWorkMessage, 0, 0)
    }.start()
}

/// The makers' heading, the note that their updaters come before Windows Update, and one row per updater.
func drawMakersSection(_ p: Painter, y top: Double, pad: Double, inner: Double, busy: Bool, parts: inout [Drawn]) -> Double {
    if makerUpdaters == nil { readMakerUpdaters() }
    let found = makerUpdaters ?? []
    drawnMakers = found
    guard !found.isEmpty else { return top }  // no Intel, NVIDIA or ASUS part: nothing to offer
    var y = top
    let heading = t(.updMakersHeadingWindows)
    let headingHeight = p.eyebrow(heading, x: pad, y: y, room: inner)
    parts.append(Drawn(box: p.box(pad, y, inner, headingHeight), target: .message) { heading })
    y += headingHeight + 8
    let note = t(.updVendorNoteWindows)
    let noteTop = y
    y += p.wrapped(note, x: pad, y: y, w: inner, 11, FW_NORMAL, Graphite.dim) + 12
    parts.append(Drawn(box: p.box(pad, noteTop, inner, y - noteTop), target: .message) { note })

    for (index, row) in found.enumerated() {
        let actionTitle = row.target == nil ? t(.updInstallWindows) : t(.updMakerOpenWindows)
        // Open needs nothing of the page, so it stays while a search or another install runs.
        let acts = row.target != nil || !busy
        let detail = makerLine(row.updater.maker)
        // The line under the name wraps and the row grows: Greek's Intel line is 687 pt in 563 at 820 (T185).
        let textW = pad + inner - 12 - (acts ? p.width(actionTitle, 12, FW_SEMIBOLD) + 28 + 8 : 0) - pad - 14
        let detailH = wrappedHeight(p.context, detail, p.f(11, FW_NORMAL), width: textW * p.k) / p.k
        let rowHeight = max(54, 28 + detailH + 10)
        let shows = p.isVisible(p.box(pad, y, inner, rowHeight))
        if shows { p.card(p.box(pad, y, inner, rowHeight), corner: Graphite.row) }
        var right = pad + inner - 12
        var action: Box?
        if acts {
            let b = p.pill(actionTitle, x: right, y: y + 13, fromRight: true, kind: .plain, draw: shows)
            action = b
            right = b.x / p.k - p.originX - 8
        }
        if shows {
            p.text(row.updater.name, p.box(pad + 14, y + 8, right - pad - 14, 20), 13, FW_SEMIBOLD, Ink.white, mayCut: true)
            p.wrapped(detail, x: pad + 14, y: y + 28, w: textW, 11, FW_NORMAL, Graphite.dim)
        }
        let said = row.updater.name + ", " + detail
        parts.append(Drawn(box: p.box(pad, y, right - pad, rowHeight), target: .updMakerRow(index)) { said })
        if let action { parts.append(Drawn(box: action, target: .updMakerAct(index)) { actionTitle + ", " + row.updater.name }) }
        y += rowHeight + 8
    }
    return y + 10
}

func makerLine(_ maker: WinMaker) -> String {
    switch maker {
    case .intel: t(.updMakerIntelWindows)
    case .nvidia: t(.updMakerNvidiaWindows)
    case .asus: t(.updMakerAsusWindows)
    }
}
