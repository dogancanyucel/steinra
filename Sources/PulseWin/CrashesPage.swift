// Crashes (T86, the Mac's T81 twin; owner 2026-11-29): each time Steinra or its `steinra` command quit unexpectedly,
// read from Windows' Application event log (CrashEvents) and kept in Steinra's own list, `crashes.json`, with the Mac's
// rules (`Crashes`): one row per incident, newest first, at most 200, a red dot on the rail until the page is opened.
// Read at start and on each visit, never on a timer.
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// Touched only on the window's thread.
nonisolated(unsafe) var crashLog: Crashes.Log?
/// false when the event log could not be queried: the list is then only what Steinra saw before.
nonisolated(unsafe) var crashReadable = true
nonisolated(unsafe) var crashReading = false
/// Each read's number: the start's read and the page's may finish in either order; only the newest lands, so an older
/// read never brings back a dot the opened page has cleared (the Mac's `CrashWatch.generation`).
nonisolated(unsafe) var crashGeneration = 0
/// The rows as drawn, so a row's buttons act on the crash they were drawn for.
nonisolated(unsafe) var drawnCrashes: [Crashes.Record] = []
/// The crashes whose Windows report is still on the disk, looked up once a read: each paint asked the disk up to four
/// times a row, 800 times for a full list (T202, G5-14). The button looks again when pressed.
nonisolated(unsafe) var crashesWithReport: Set<String> = []

let crashWorkMessage = UINT(WM_APP) + 20

/// Steinra's own list beside its other files; nil when Windows gives no `%LOCALAPPDATA%`.
let crashFile: CrashFile? = Settings.folder.map {
    CrashFile(store: StoredJSON(url: URL(fileURLWithPath: $0 + "\\crashes.json"), fresh: Crashes.Log.empty))  // not words: a file name
}

struct CrashNews: Sendable { var log: Crashes.Log, readable: Bool, reports: Set<String> }
let crashInbox = NewestInbox<CrashNews>()

/// The rail's dot: crashes listed that the owner has not seen on the page.
var unseenCrashes: Int { crashLog.map(Crashes.unseen) ?? 0 }

/// At start (thenSeen false) and when the page opens or Refresh is pressed (thenSeen true: what it lists is seen).
func startCrashRead(thenSeen: Bool) {
    guard let mainWindow, let file = crashFile else { return }
    crashGeneration += 1
    crashReading = true
    let generation = crashGeneration, window = UInt(bitPattern: mainWindow), version = installedVersion?.full
    Thread {
        let build = CrashEvents.ownStamp().map { WinCrashes.OwnBuild(stamp: $0, version: version) }
        let read = file.update(found: CrashEvents.found(build: build), thenSeen: thenSeen)
        let reports = Set(read.log.records.filter { CrashEvents.reportPath($0) != nil }.map(\.id))
        crashInbox.put(generation, CrashNews(log: read.log, readable: read.readable, reports: reports))
        PostMessageW(HWND(bitPattern: window), crashWorkMessage, 0, 0)
    }.start()
}

func takeCrashNews() {
    guard let (generation, news) = crashInbox.take(), generation == crashGeneration else { return }
    crashLog = news.log
    crashReadable = news.readable
    crashesWithReport = news.reports
    crashReading = false
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func showCrashReport(_ index: Int) {
    guard index < drawnCrashes.count, let path = CrashEvents.reportPath(drawnCrashes[index]) else { return }
    selectInExplorer(path)
}

func reportCrash(_ index: Int) {
    guard index < drawnCrashes.count, let address = bugReportAddress(crash: Crashes.reportLine(drawnCrashes[index])) else { return }
    openAddress(address)
}

func drawCrashes(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    let refreshTitle = t(.commonRefresh)
    let refresh = p.pill(refreshTitle, x: pad + inner, y: y + 3, fromRight: true, kind: .plain)
    parts.append(Drawn(box: refresh, target: .crashesRefresh) { refreshTitle })
    p.pageTitle(RailPage.crashes.title, p.box(pad, y, refresh.x / p.k - p.originX - pad - 12, 34))
    y += 38
    y += p.wrapped(tf(.crashesSubtitleWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18

    func note(_ glyph: String, _ colour: UInt32, _ text: String) {
        drawText(p.context, glyph, p.f(14, FW_NORMAL, Face.icons), p.box(pad, y, 20, 22), DT_CENTER | DT_VCENTER, colour)
        let h = max(22, p.wrapped(text, x: pad + 28, y: y + 2, w: inner - 28, 13, FW_SEMIBOLD, Ink.white))
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { text })
        y += h + 14
    }
    // The Mac's small progress mark beside Refresh, as a still line (no animation, owner 2026-11-29): a Refresh, or the
    // start's read before its list lands, is not an empty page.
    if crashReading {
        y += p.state(t(.runningReading), x: pad, y: y, w: inner) + 10
    }
    if !crashReadable { note("\u{E9CE}", Graphite.dim, tf(.crashesUnreadableWindows, ["app": ThisApp.name])) }
    drawnCrashes = crashLog?.records ?? []
    if let log = crashLog, log.records.isEmpty, crashReadable, let since = log.watchingSince {
        note("\u{EC61}", Ink.green, CrashWords.none(since: since))
    }
    let now = Date()
    let showTitle = t(.commonShowInExplorerWindows), bugTitle = t(.sidebarReportBug)
    for (index, r) in drawnCrashes.enumerated() {
        let hasReport = crashesWithReport.contains(r.id)
        let title = factLine([Format.moment(r.date, from: now), CrashWords.part(r.part)])
        let facts = CrashWords.facts(r)
        let gone = hasReport ? nil : t(.crashesReportGoneWindows)
        let bugW = p.width(bugTitle, 12, FW_SEMIBOLD) + 28
        let showW = !hasReport ? 0 : p.width(showTitle, 12, FW_SEMIBOLD) + 28 + 8
        let textX = pad + 14 + 22 + 12, textW = inner - (textX - pad) - 14 - bugW - showW - 16
        let lines = [facts, gone].compactMap { $0 }.filter { !$0.isEmpty }
        let detailH = lines.reduce(0.0) { $0 + wrappedHeight(p.context, $1, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 3 }
        // The time and part wrap beside the two buttons, which leave Malayalam 130 pt at 820 (T185).
        let titleH = max(20, wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: textW * p.k) / p.k)
        let h = max(60, 12 + titleH + 3 + detailH + 11)
        let shows = p.isVisible(p.box(pad, y, inner, h))
        // The card first: it is opaque, and the buttons sit on it.
        if shows { p.card(p.box(pad, y, inner, h), corner: Graphite.row) }
        let bug = p.pill(bugTitle, x: pad + inner - 14, y: y + 12, fromRight: true, kind: .plain, draw: shows)
        let show = hasReport ? p.pill(showTitle, x: bug.x / p.k - p.originX - 8, y: y + 12, fromRight: true, kind: .plain, draw: shows) : nil
        if shows {
            let icon = p.box(pad + 14, y + 13, 20, 20)
            p.canvas.icon(.exclamationOctagon, x: icon.x, y: icon.y, size: icon.w, Ink.red)
            drawWrapped(p.context, title, p.f(13, FW_SEMIBOLD), p.box(textX, y + 12, textW, titleH), Ink.white, centred: true)
            var lineY = y + 12 + titleH + 3
            for line in lines {
                let lh = wrappedHeight(p.context, line, p.f(12, FW_NORMAL), width: textW * p.k) / p.k
                drawWrapped(p.context, line, p.f(12, FW_NORMAL), p.box(textX, lineY, textW, lh + 2), Graphite.dim, centred: false)
                lineY += lh + 3
            }
        }
        let said = ([title] + lines).joined(separator: ", ")
        parts.append(Drawn(box: p.box(pad, y, textX + textW - pad, h), target: .crashRow(index)) { said })
        if let show { parts.append(Drawn(box: show, target: .crashShow(index)) { showTitle + ", " + title }) }
        parts.append(Drawn(box: bug, target: .crashReport(index)) { bugTitle + ", " + title })
        y += h + 8
    }
    return (y - 8 + pad, parts)
}

/// `--crash-scan-log <file>`: what the read finds, one line per crash and the time it took, for a check without the
/// window (nothing is stored).
func crashScanLog(_ file: String) {
    let started = Date()
    let build = CrashEvents.ownStamp().map { WinCrashes.OwnBuild(stamp: $0, version: installedVersion?.full) }
    let found = CrashEvents.found(build: build)
    var lines = ["readable=\(found != nil) found=\(found?.count ?? 0) ms=\(Int(Date().timeIntervalSince(started) * 1000))"]  // not words: a check's line
    for r in found ?? [] {
        lines.append(Crashes.reportLine(r) + " · report=" + (CrashEvents.reportPath(r) == nil ? "gone" : "kept"))  // not words: a check's line
    }
    try? lines.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
}
