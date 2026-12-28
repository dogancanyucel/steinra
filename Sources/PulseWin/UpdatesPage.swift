// Update drivers & apps, Windows' own page (T94 part 1, owner 2026-11-29; DECISIONS "T94"): the drivers and firmware
// Windows Update offers this PC, asked only on Check for updates (online, ~8 s), each installed on its own Install
// after a confirmation - firmware after two, only on mains power with the battery at least 30 % - by a copy of
// Steinra that Windows' permission prompt starts (`--install-updates`, main.swift). Steinra opens no connection: the
// search and the download are Windows Update's. The makers' own updaters follow (UpdatesMakers.swift, T94 part 3), then
// apps through winget (UpdatesApps.swift, T94 part 2). The page repaints only on its own news, as Background items does.
import Foundation
import PulseCore
import PulseGateKit
import PulseText
import PulseWinProbes
import WinSDK

/// The page's state; touched only on the window's thread. nil until the first search lands: not asked, never "none".
nonisolated(unsafe) var updSearch: DriverUpdates.Search?
nonisolated(unsafe) var updSearching = false
/// The update the elevated copy is installing now; one at a time.
nonisolated(unsafe) var updInstalling: WinDriverUpdate?
/// The last install's answer, and whether it sends the person to Windows Update (terms only Windows accepts). Its card
/// is drawn at the page's top, so news scrolls the page there: an Install pressed far down the app list would
/// otherwise answer out of sight (seen 2026-11-29 with Git's "is open").
nonisolated(unsafe) var updNews: (text: String, toWindowsUpdate: Bool)? {
    didSet { if updNews != nil && currentPage == .updates { scrollY = 0 } }
}
/// The rows as last drawn: an Install pressed on the screen acts on the row it was drawn on.
nonisolated(unsafe) var drawnUpdates: [WinDriverUpdate] = []

let updatesWorkMessage = UINT(WM_APP) + 18

enum UpdatesNews: @unchecked Sendable {
    case searched(DriverUpdates.Search)
    case installed(WinDriverUpdate, Elevated.Run, WinUpdates.Report?)
    case appsListed(WingetApps.List)
    case appInstalled(WinAppUpdate, WingetApps.Install)
    case makerInstalled(WinMakerUpdater, WingetApps.Install)
    case makersFound([MakerUpdaters.Found])
}

final class UpdatesInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var news: [UpdatesNews] = []
    func put(_ n: UpdatesNews) { lock.lock(); news.append(n); lock.unlock() }
    func take() -> [UpdatesNews] {
        lock.lock(); defer { lock.unlock() }
        let out = news
        news = []
        return out
    }
}
let updatesInbox = UpdatesInbox()

/// What is out on the page now; each button waits only for what it acts on (`WinUpdates.Activity`).
var updatesActivity: WinUpdates.Activity {
    WinUpdates.Activity(searchingDrivers: updSearching, searchingApps: appsSearching,
                        installing: updInstalling != nil || appInstalling != nil || makerInstalling != nil)
}
/// Something on the page is out (a search or an install): Check waits.
var updatesBusy: Bool { updatesActivity.checkWaits }

/// Check for updates: Windows Update and winget asked side by side, each on its own worker thread.
func startUpdateSearch() {
    guard !updatesBusy, let mainWindow else { return }
    updSearching = true
    appsSearching = true
    updNews = nil
    appStillOpen = nil
    readMakerUpdaters()  // an updater installed or removed meanwhile shows
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        updatesInbox.put(.searched(DriverUpdates.search()))
        PostMessageW(HWND(bitPattern: window), updatesWorkMessage, 0, 0)
    }.start()
    Thread {
        updatesInbox.put(.appsListed(WingetApps.list()))
        PostMessageW(HWND(bitPattern: window), updatesWorkMessage, 0, 0)
    }.start()
}

func takeUpdatesNews() {
    for news in updatesInbox.take() {
        switch news {
        case .searched(let search):
            updSearch = search
            updSearching = false
        case .installed(let update, let run, let report):
            updInstalling = nil
            let outcome = installOutcome(update, run, report)
            updNews = (outcome.text, outcome.toWindowsUpdate)
            // Installed: Windows Update no longer offers it, so the row goes without a new 8 s search.
            if outcome.done, case .found(let rows, let partly)? = updSearch { updSearch = .found(rows.filter { $0.id != update.id }, partly: partly) }
        case .appsListed(let list):
            appsList = list
            appsSearching = false
        case .appInstalled(let app, let install):
            takeAppInstall(app, install)
        case .makerInstalled(let updater, let install):
            takeMakerInstall(updater, install)
        case .makersFound(let found):
            makerUpdaters = found
            makersReading = false
        }
    }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// WUA's error as Windows Update's own pages show it: "0x8024402C".
func updateErrorText(_ code: Int32) -> String {
    let hex = String(UInt32(bitPattern: code), radix: 16, uppercase: true)
    return "0x" + String(repeating: "0", count: max(0, 8 - hex.count)) + hex  // not words: a number's form
}

func firmwareBlockText(_ block: WinUpdates.FirmwareBlock) -> String {
    switch block {
    case .onBattery: t(.updFirmwareBlockedBatteryWindows)
    case .lowBattery(let level):
        tf(.updFirmwareBlockedLowWindows, ["limit": percentText(WinUpdates.firmwareBatteryFloor), "level": percentText(level)])
    case .powerUnknown: t(.updFirmwareBlockedUnknownWindows)
    }
}

/// What one install came to, in the page's words; `done` when the update is in (the row then goes).
func installOutcome(_ update: WinDriverUpdate, _ run: Elevated.Run, _ report: WinUpdates.Report?)
    -> (text: String, toWindowsUpdate: Bool, done: Bool) {
    let name = ["update": update.title]  // not words: an argument's name
    // No install began: "ended without an answer" would send him to look for half of one, firmware's too (T223).
    if run == .couldNotStart { return (Refusal.couldNotStart(tool: ThisApp.name).text, false, false) }
    switch WinUpdates.verdict(for: update.id, cancelled: run == .cancelled, report: report) {
    case .cancelled: return (t(.updCancelledWindows), false, false)
    case .outcome(.installed): return (tf(.updInstalledWindows, name), false, true)
    case .outcome(.needsRestart): return (tf(.updRestartWindows, name), false, true)
    case .outcome(.needsTerms): return (tf(.updTermsWindows, name), true, false)
    case .outcome(.notOffered): return (tf(.updNotOfferedWindows, name), false, false)
    case .outcome(.powerBlocked): return (tf(.updPowerBlockedWindows, name), false, false)
    case .outcome(.failed(let code)): return (tf(.updFailedWindows, ["update": update.title, "code": updateErrorText(code)]), false, false)
    case .searchFailed(let code):
        return (code.map { tf(.updSearchFailedWindows, ["code": updateErrorText($0)]) } ?? t(.updSearchFailedUnknownWindows), false, false)
    // The copy did not start, ran past the hour, or wrote nothing readable for this update.
    case .unknown: return (t(.updNoAnswerWindows), false, false)
    }
}

/// Install on a drawn row: firmware first checks the power, then one confirmation (two for firmware), then the
/// elevated copy on a worker thread, where Windows' permission prompt holds it until answered.
func installDrawnUpdate(_ index: Int) {
    guard !updatesActivity.driverInstallWaits, index < drawnUpdates.count, let mainWindow else { return }
    let update = drawnUpdates[index]
    let name = ["update": update.title]  // not words: an argument's name
    if update.isFirmware, let block = DriverUpdates.firmwareBlockNow() {
        updNews = (firmwareBlockText(block), false)
        InvalidateRect(mainWindow, nil, false)
        return
    }
    let body = (update.isFirmware ? t(.updFirmwareConfirmBodyWindows) : t(.updConfirmBodyWindows)) + "\n" + t(.commonWindowsMayAsk)
    guard confirm(title: tf(.updConfirmTitleWindows, name), body: body, action: t(.updInstallWindows)) else { return }
    if update.isFirmware {
        guard confirm(title: t(.commonAreYouSure), body: tf(.updFirmwareSecondWindows, name), action: t(.updInstallWindows)) else { return }
    }
    guard let program = Elevated.ownExecutable(), let folder = Settings.folder else {
        updNews = (Refusal.couldNotStart(tool: ThisApp.name).text, false)
        InvalidateRect(mainWindow, nil, false)
        return
    }
    _ = withWide(folder) { CreateDirectoryW($0, nil) }  // fails harmlessly when the folder is already there
    let report = folder + "\\" + WinUpdates.reportName
    // A fresh empty report, so an earlier install's answer is never read as this one's; the copy writes only into it.
    guard let reportID = ElevatedHandoff.newReport(report) else {
        updNews = (Refusal.couldNotStart(tool: ThisApp.name).text, false)
        InvalidateRect(mainWindow, nil, false)
        return
    }
    let parameters = WindowsCommandLine.join(WinUpdates.installArguments(ids: [update.id], report: report, reportID: reportID))
    updInstalling = update
    updNews = (tf(.updInstallingWindows, name), false)
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        let run = Elevated.run(program, parameters, owner: window, seconds: 3600)
        let answer = ElevatedHandoff.readReport(report, id: reportID).flatMap(WinUpdates.decode)
        updatesInbox.put(.installed(update, run, answer))
        PostMessageW(HWND(bitPattern: window), updatesWorkMessage, 0, 0)
    }.start()
}

// MARK: - The elevated copy and the check

/// `--install-updates <ids> --install-report <file>`, run elevated: installs, writes the report, exits 0; 2 for a
/// request it refuses (nothing installed), 1 when the report could not be written.
func runUpdateInstall() -> Int32 {
    guard let request = WinUpdates.installRequest(arguments) else { return 2 }
    let report = DriverUpdates.install(ids: request.ids, firmwareBlock: DriverUpdates.firmwareBlockNow)
    return ElevatedHandoff.writeReport(WinUpdates.encode(report), to: request.report, id: request.reportID) ? 0 : 1
}

/// `--update-search-log <file>`: the page's search, one line per offered update and its time, for a check.
func updateSearchLog(_ file: String) -> Int32 {
    let makersStarted = Date()
    let makers = MakerUpdaters.find()
    var lines = ["makers \(makers.count)"] + makers.map { [$0.updater.name, $0.updater.packageID, $0.target ?? "missing"].joined(separator: " | ") }  // not words: a check's line
    lines.append(String(format: "makers ms %.1f", Date().timeIntervalSince(makersStarted) * 1000))  // not words: a check's line
    let started = Date()
    switch DriverUpdates.search() {
    case .failed(let code): lines.append("failed " + (code.map(updateErrorText) ?? "-"))  // not words: a check's line
    case .found(let rows, _):
        lines += ["found \(rows.count)"] + rows.map { row in  // not words: a check's line
            [row.id, row.title, row.driverClass ?? "-", row.device ?? "-", row.date.map { "\($0)" } ?? "-",
             row.bytes.map(String.init) ?? "-", row.isFirmware ? "firmware" : "driver"].joined(separator: " | ")  // not words: a check's line
        }
    }
    lines.append(String(format: "seconds %.1f", Date().timeIntervalSince(started)))  // not words: a check's line
    let appsStarted = Date()
    switch WingetApps.list() {
    case .missing: lines.append("apps missing")  // not words: a check's line
    case .unread(let code): lines.append("apps unread " + (code.map(updateErrorText) ?? "-"))  // not words: a check's line
    case .apps(let apps):
        lines.append("apps \(apps.count)")  // not words: a check's line
        lines += apps.map { [$0.id, $0.name, $0.version, $0.available, $0.source ?? "-", $0.folder ?? "-",
                             "inside \($0.othersInside.count)"].joined(separator: " | ") }  // not words: a check's line
    }
    lines.append(String(format: "apps seconds %.1f", Date().timeIntervalSince(appsStarted)))  // not words: a check's line
    let installed = WingetApps.installedFolders()
    lines.append("installed \(installed.count) with folder \(installed.filter { $0.folder != nil }.count)")  // not words: a check's line
    lines += installed.map { [$0.entry.source.rawValue, $0.entry.key, $0.entry.name, $0.folder ?? "-"].joined(separator: " | ") }  // not words: a check's line
    do { try (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8) } catch { return 1 }
    return 0
}

// MARK: - The page

func drawUpdates(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    let checkTitle = t(.updCheckWindows)
    let activity = updatesActivity, busy = activity.checkWaits
    let check = p.pill(checkTitle, x: pad + inner, y: y + 3, fromRight: true, kind: .prominent, draw: !busy)
    if !busy { parts.append(Drawn(box: check, target: .updCheck) { checkTitle }) }
    p.pageTitle(RailPage.updates.title, p.box(pad, y, check.x / p.k - p.originX - pad - 12, 34))
    y += 38
    y += p.wrapped(tf(.updSubtitleWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18

    // The last install's answer (or the firmware guard's), with Windows Update's own page when only it can go on.
    if let news = updNews {
        let openTitle = t(.commonOpenSettings)
        let reserve = news.toWindowsUpdate ? p.width(openTitle, 12, FW_SEMIBOLD) + 28 + 16 : 0
        let textW = inner - 28 - reserve
        let h = max(48, wrappedHeight(p.context, news.text, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 24)
        p.card(p.box(pad, y, inner, h), corner: Graphite.row)
        drawWrapped(p.context, news.text, p.f(12, FW_NORMAL), p.box(pad + 14, y, textW, h), Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner - reserve, h), target: .group(1)) { news.text })
        if news.toWindowsUpdate {
            let open = p.pill(openTitle, x: pad + inner - 14, y: y + (h - 28) / 2, fromRight: true, kind: .plain)
            parts.append(Drawn(box: open, target: .windowsSettings) { openTitle })
        }
        y += h + 18
    }

    // A Quit's answer for an app that was open, and the open app's own card with its Quit.
    y = drawAppQuitCards(p, y: y, pad: pad, inner: inner, parts: &parts)

    let driversHeading = t(.updDriversHeadingWindows)
    let headingHeight = p.eyebrow(driversHeading, x: pad, y: y, room: inner)
    parts.append(Drawn(box: p.box(pad, y, inner, headingHeight), target: .message) { driversHeading })
    y += headingHeight + 10

    var rows: [WinDriverUpdate] = []
    let state: (String, UInt32)? = switch updSearch {
    case _ where updSearching: (t(.updCheckingWindows), Graphite.dim)
    case nil: (t(.updNotCheckedWindows), Graphite.dim)
    case .failed(let code)?: (code.map { tf(.updSearchFailedWindows, ["code": updateErrorText($0)]) } ?? t(.updSearchFailedUnknownWindows), Ink.amber)
    // "None" only over a whole answer, as the Health check's row (T223).
    case .found(let found, let partly)?: found.isEmpty ? (partly ? (t(.healthNotRead), Ink.amber) : (t(.updNoneWindows), Graphite.dim)) : nil
    }
    if !updSearching, case .found(let found, _)? = updSearch { rows = found }
    if let (words, ink) = state {
        let top = y
        y += p.wrapped(words, x: pad, y: y, w: inner, 12, ink == Ink.amber ? FW_SEMIBOLD : FW_NORMAL, ink) + 14
        parts.append(Drawn(box: p.box(pad, top, inner, y - top), target: .group(2)) { words })
    }

    drawnUpdates = rows
    let rowHeight = 54.0, installTitle = t(.updInstallWindows), dot = " \u{00B7} "
    for (index, update) in rows.enumerated() {
        let shows = p.isVisible(p.box(pad, y, inner, rowHeight))
        if shows { p.card(p.box(pad, y, inner, rowHeight), corner: Graphite.row) }
        var right = pad + inner - 12
        var install: Box?
        if !activity.driverInstallWaits {
            let b = p.pill(installTitle, x: right, y: y + 13, fromRight: true, kind: .plain, draw: shows)
            install = b
            right = b.x / p.k - p.originX - 8
        }
        var spoken = [update.title]
        if update.isFirmware {
            right = chip(p, t(.updFirmwareTagWindows), right: right, y: y + 16, Ink.amber, draw: shows) - 8
            spoken.append(t(.updFirmwareTagWindows))
        }
        let detail = [update.device, update.date.map { Format.day($0) }, update.bytes.map { Format.diskBytes(UInt64($0)) }]
            .compactMap { $0 }.joined(separator: dot)
        if !detail.isEmpty { spoken.append(detail) }
        if shows {
            let textW = right - pad - 14
            p.text(update.title, p.box(pad + 14, y + 8, textW, 20), 13, FW_SEMIBOLD, Ink.white)
            p.text(detail, p.box(pad + 14, y + 28, textW, 16), 11, FW_NORMAL, Graphite.dim)
        }
        let said = spoken.joined(separator: ", ")
        parts.append(Drawn(box: p.box(pad, y, right - pad, rowHeight), target: .updRow(index)) { said })
        if let install { parts.append(Drawn(box: install, target: .updInstall(index)) { installTitle + ", " + update.title }) }
        y += rowHeight + 8
    }
    y = drawMakersSection(p, y: y + 10, pad: pad, inner: inner, busy: activity.appInstallWaits, parts: &parts)
    y = drawAppsSection(p, y: y, pad: pad, inner: inner, busy: activity.appInstallWaits, parts: &parts)
    return (y + pad, parts)
}
