// Update drivers & apps' second half (T94 part 2, DECISIONS "T94"): the programs winget can update, listed on Check for
// updates beside Windows Update's drivers, each updated on its own Install after a confirmation. A program that is
// running is asked about first: the page says so and offers Free up memory's Quit, and the update waits for the next
// Install. winget runs as the owner; an installer that needs administrator rights raises Windows' own prompt.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// nil until winget's first answer lands: not asked, never "nothing to update".
nonisolated(unsafe) var appsList: WingetApps.List?
nonisolated(unsafe) var appsSearching = false
/// The app winget is updating now; one install at a time on the whole page.
nonisolated(unsafe) var appInstalling: WinAppUpdate?
/// The open program of an app the owner pressed Install on, offered a Quit.
nonisolated(unsafe) var appStillOpen: WinFreeUp.Row?
/// The rows as last drawn: an Install pressed on the screen acts on the row it was drawn on.
nonisolated(unsafe) var drawnApps: [WinAppUpdate] = []

/// Install on a drawn app row: a running program first (its Quit offered), then the confirmation, then winget on a
/// worker thread for up to an hour.
func installDrawnApp(_ index: Int) {
    guard !updatesActivity.appInstallWaits, index < drawnApps.count, let mainWindow else { return }
    let app = drawnApps[index]
    var unseen: [String] = []
    if let folder = app.folder {
        // No process list from Windows (T108): the confirmation still comes, and an installer that finds its program
        // open asks to close it or fails with its own message, which the result line shows.
        let programs = RunningPrograms.read() ?? []
        let open = WinApps.running(in: folder, programs, othersInside: app.othersInside)
        // The last read may be hours old, and an agent have begun since.
        readJobs()
        let running = WinFreeUp.rows(open, windowsFolder: windowsFolder, ownName: ownName), sessions = sessionHostPIDs()
        let found = WinApps.open(running, sessions: sessions, jobs: jobHostPIDs())
        if case .inBackground(let rows) = found {
            unseen = rows.map { labelledText($0.program.name, ($0.note ?? .noWindow).text) }
        } else {
            appStillOpen = if case .quitHere(let row) = found { row } else { nil }
            updNews = (tf(.updAppOpenWindows, ["program": app.name]) + (WinApps.holdsSession(running, sessions) ? " " + t(.updAppHasSessionWindows) : ""), false)
            InvalidateRect(mainWindow, nil, false)
            return
        }
    }
    guard confirm(title: tf(.updAppConfirmTitleWindows, ["program": app.name, "version": app.available]),
                  body: (unseen + [t(.updAppConfirmBodyWindows), t(.commonWindowsMayAsk)]).joined(separator: "\n"), action: t(.updInstallWindows)) else { return }
    appInstalling = app
    appStillOpen = nil
    updNews = (tf(.updAppInstallingWindows, ["program": app.name]), false)
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        updatesInbox.put(.appInstalled(app, WingetApps.install(app)))
        PostMessageW(HWND(bitPattern: window), updatesWorkMessage, 0, 0)
    }.start()
}

/// One app's answer on the page; an updated app's row goes without a new list.
func takeAppInstall(_ app: WinAppUpdate, _ install: WingetApps.Install) {
    appInstalling = nil
    let name = ["program": app.name]  // not words: an argument's name
    let text: String
    var done = false
    switch install {
    case .finished(.installed):
        text = tf(.updAppInstalledWindows, ["program": app.name, "version": app.available])
        done = true
    case .finished(.needsRestart):
        text = tf(.updAppRestartWindows, name)
        done = true
    case .finished(.cancelled): text = tf(.updAppCancelledWindows, name)
    case .finished(.inUse): text = tf(.updAppInUseWindows, name)
    case .finished(.notOffered): text = tf(.updAppNotOfferedWindows, name)
    case .finished(.failed(let code)): text = tf(.updAppFailedWindows, ["program": app.name, "code": updateErrorText(code)])
    // Nothing was begun: "did not finish updating" would send him to look for half an update.
    case .couldNotStart where WingetApps.exe() == nil: text = t(.updWingetMissingWindows)
    case .couldNotStart: text = Refusal.couldNotStart(tool: "winget").text  // not words: a tool's name
    case .timedOut: text = tf(.updAppNoAnswerWindows, name)
    }
    updNews = (text, false)
    if done, case .apps(let rows)? = appsList { appsList = .apps(rows.filter { $0.id != app.id }) }
}

func quitAppStillOpen() {
    guard let row = appStillOpen, quit(row) else { return }
    appStillOpen = nil
    updNews = nil
}

// MARK: - Drawing

/// A Quit's answer (with Force Quit… while the program stays open), then the still-open program's card with its Quit.
func drawAppQuitCards(_ p: Painter, y top: Double, pad: Double, inner: Double, parts: inout [Drawn]) -> Double {
    var y = top
    if pageMessagePage == .updates, let message = pageMessage {
        let forceTitle = t(.forceQuitEllipsis)
        let offerForce = forceOffer != nil
        let reserve = offerForce ? p.width(forceTitle, 12, FW_SEMIBOLD) + 28 + 16 : 0
        let textW = inner - 28 - reserve
        let h = max(48, wrappedHeight(p.context, message, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 24)
        p.card(p.box(pad, y, inner, h), corner: Graphite.row)
        drawWrapped(p.context, message, p.f(12, FW_NORMAL), p.box(pad + 14, y, textW, h), Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner - reserve, h), target: .group(3)) { message })
        if offerForce {
            let force = p.pill(forceTitle, x: pad + inner - 14, y: y + (h - 28) / 2, fromRight: true, kind: .destructive)
            parts.append(Drawn(box: force, target: .force) { forceTitle })
        }
        y += h + 18
    }
    if let open = appStillOpen {
        let quitTitle = tf(.commonQuitApp, ["app": open.program.name])
        let b = p.pill(quitTitle, x: pad, y: y, kind: .prominent)
        parts.append(Drawn(box: b, target: .updAppQuit) { quitTitle })
        y += 28 + 18
    }
    return y
}

/// The Apps heading, winget's note, its state line and one row per app with its Install.
func drawAppsSection(_ p: Painter, y top: Double, pad: Double, inner: Double, busy: Bool, parts: inout [Drawn]) -> Double {
    var y = top
    let heading = t(.updAppsHeadingWindows)
    let headingHeight = p.eyebrow(heading, x: pad, y: y, room: inner)
    parts.append(Drawn(box: p.box(pad, y, inner, headingHeight), target: .message) { heading })
    y += headingHeight + 8
    let note = t(.updAppsNoteWindows)
    let noteTop = y
    y += p.wrapped(note, x: pad, y: y, w: inner, 11, FW_NORMAL, Graphite.dim) + 12
    parts.append(Drawn(box: p.box(pad, noteTop, inner, y - noteTop), target: .message) { note })

    var rows: [WinAppUpdate] = []
    let state: (String, UInt32)? = switch appsList {
    case _ where appsSearching: (t(.updAppsCheckingWindows), Graphite.dim)
    case nil: (t(.updNotCheckedWindows), Graphite.dim)
    case .missing?: (t(.updWingetMissingWindows), Ink.amber)
    case .unread(let code)?: (code.map { tf(.updAppsUnreadWindows, ["code": updateErrorText($0)]) } ?? t(.updAppsUnreadUnknownWindows), Ink.amber)
    case .apps(let found)?: found.isEmpty ? (t(.updAppsNoneWindows), Graphite.dim) : nil
    }
    if !appsSearching, case .apps(let found)? = appsList { rows = found }
    if let (words, ink) = state {
        let stateTop = y
        y += p.wrapped(words, x: pad, y: y, w: inner, 12, ink == Ink.amber ? FW_SEMIBOLD : FW_NORMAL, ink) + 14
        parts.append(Drawn(box: p.box(pad, stateTop, inner, y - stateTop), target: .group(4)) { words })
    }

    drawnApps = rows
    let rowHeight = 54.0, installTitle = t(.updInstallWindows)
    for (index, app) in rows.enumerated() {
        let shows = p.isVisible(p.box(pad, y, inner, rowHeight))
        if shows { p.card(p.box(pad, y, inner, rowHeight), corner: Graphite.row) }
        var right = pad + inner - 12
        var install: Box?
        if !busy {
            let b = p.pill(installTitle, x: right, y: y + 13, fromRight: true, kind: .plain, draw: shows)
            install = b
            right = b.x / p.k - p.originX - 8
        }
        let detail = app.id + " \u{00B7} " + app.version + " \u{2192} " + app.available  // not words: id and versions
        if shows {
            let textW = right - pad - 14
            p.text(app.name, p.box(pad + 14, y + 8, textW, 20), 13, FW_SEMIBOLD, Ink.white)
            p.text(detail, p.box(pad + 14, y + 28, textW, 16), 11, FW_NORMAL, Graphite.dim)
        }
        let said = app.name + ", " + detail
        parts.append(Drawn(box: p.box(pad, y, right - pad, rowHeight), target: .updAppRow(index)) { said })
        if let install { parts.append(Drawn(box: install, target: .updAppInstall(index)) { installTitle + ", " + app.name }) }
        y += rowHeight + 8
    }
    return y
}
