// Weekly report, the Mac's ReportView on Windows (T51), drawn in the Mac's look: the alerts of the last 7 days, the
// week's memory, disk and battery, and the numbered ideas the owner ticks - built by the Mac's own WeeklyReportBuilder
// from the minute log, alert log and scan log both systems keep (`PulseStore`). A tick changes nothing by itself; Save
// as file writes the week's Markdown under %LOCALAPPDATA%\Steinra\reports, and Sunday from 18:00 the week saves itself
// and says so in a toast, as on the Mac. Windows records no swap and has no
// yellow pressure: the Swap tile is left out and the words are Windows' (`HostSystem`).
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// The page's state; touched only on the window's thread. Workers hand results over through `reportInbox`.
nonisolated(unsafe) var weeklyReport: WeeklyReport?
nonisolated(unsafe) var reportAlerts: [Alert] = []
nonisolated(unsafe) var reportTicked: Set<String> = []
nonisolated(unsafe) var reportSavedPath: String?
/// The last week with a saved report, while this one has none: Sunday's, told of by a toast that opens this page, could be reached from
/// no page from Monday on (T213, the Mac's T206).
nonisolated(unsafe) var reportEarlier: ReportEarlier?
struct ReportEarlier: Sendable { var week: String; var path: String }
/// How many alerts the card shows until his press on the rest.
let reportAlertsShown = 20
nonisolated(unsafe) var reportShowsAllAlerts = false
nonisolated(unsafe) var reportSaveError: String?
nonisolated(unsafe) var reportLoading = false
/// A read asked for while one runs (an alert just logged, Sunday's file, Refresh): run once more when it lands, as the
/// Login and Background pages do - dropped, an alert logged during a read stayed off the page until the next visit.
nonisolated(unsafe) var reportReadAgain = false
/// How many ticks were pressed: a read begun before the last press does not know it, and its ticks are not taken
/// (T202, G5-2: an alert logged while the owner ticked put the tick back).
nonisolated(unsafe) var reportTickEdits = 0
nonisolated(unsafe) var reportTickSave: Task<Void, Never>?
/// The ideas as last drawn: a tick pressed on the screen acts on the idea it was drawn as.
nonisolated(unsafe) var drawnIdeas: [String] = []
/// The week whose automatic file was made last, so Sunday evening's 2 s ticks stop asking the disk. Kept over a restart: after a flight
/// west Sunday 18:00 comes a second time, and the report was saved and told again (T213, the Mac's T206).
nonisolated(unsafe) var autoSavedWeek: String? = Settings.read(autoSavedKey)
private let autoSavedKey = "automaticReport"  // not words: a setting's name
nonisolated(unsafe) var autoSaving = false
nonisolated(unsafe) var autoSaveFailedAt: Date?
/// Windows' answer on Steinra's toasts as last asked (`notificationSetting`); nil until asked or when it could not be.
nonisolated(unsafe) var reportNotifySetting: Int32?

/// `--force-notify-off` draws the card as if Windows answered "off for Steinra" (a check, never a setting): Windows'
/// own switch is the only real way, and an agent may not have Settings.
let forceNotifyOff = arguments.contains("--force-notify-off")

/// The pages that say so when Windows shows none of Steinra's toasts: Weekly report and, once he wants to hear of a job's end, Settings (T339).
func asksForNotifications(_ page: RailPage) -> Bool { page == .report || page == .settings }

/// Asks Windows again whether Steinra's toasts show, and redraws the page when the answer changed.
func readNotificationSetting() {
    let now = forceNotifyOff ? 1 : notificationSetting()
    guard now != reportNotifySetting else { return }
    reportNotifySetting = now
    if asksForNotifications(currentPage), let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// Windows shows none of Steinra's toasts: that, and its own Settings page for them. Windows asks no permission, so there is no Allow button and no waiting state.
/// - body: what it means on this page. Returns the card's lower edge.
func drawNotificationsOff(_ p: Painter, x: Double, y: Double, w: Double, body: String?, parts: inout [Drawn]) -> Double {
    let title = tf(.notifyOffTitle, ["app": ThisApp.name]), openTitle = t(.commonOpenSettings)
    let textX = x + 16 + 30, pillW = p.width(openTitle, 12, FW_SEMIBOLD) + 28, textW = w - 32 - 30 - pillW - 12
    // The title wraps as the Mac's does: on one line Greek's ran 6 pt past its room (F2's sample report).
    let titleH = max(20, wrappedHeight(p.context, title, p.f(14, FW_SEMIBOLD), width: textW * p.k) / p.k)
    let bodyH = body.map { wrappedHeight(p.context, $0, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 4 } ?? 0
    // Alone, the title stands beside the middle of its button.
    let top = y + 16 + (body == nil ? max(0, (28 - titleH) / 2) : 0), h = 16 + max(28, titleH + bodyH) + 16
    let box = p.box(x, y, w, h), shows = p.isVisible(box)
    // The card first: it is opaque and would hide a button drawn before it.
    if shows { p.card(box) }
    let open = p.pill(openTitle, x: x + w - 16, y: y + 16, fromRight: true, kind: .plain, draw: shows)
    if shows {
        drawText(p.context, "\u{E7ED}", p.f(18, FW_NORMAL, Face.icons), p.box(x + 16, top, 22, 22),
                 DT_CENTER | DT_VCENTER, Ink.amber)  // not words: Segoe Fluent's bell with a slash, the Mac's bell.slash
        p.wrapped(title, x: textX, y: top, w: textW, 14, FW_SEMIBOLD, Ink.white)
        if let body { p.wrapped(body, x: textX, y: top + titleH + 4, w: textW, 12, FW_NORMAL, Graphite.dim) }
    }
    parts.append(Drawn(box: p.box(x, y, w - pillW - 16, h), target: .message) { [title, body].compactMap { $0 }.joined(separator: ". ") })
    parts.append(Drawn(box: open, target: .reportNotifySettings) { openTitle })
    return y + h
}

/// wParam 0: a read or a save landed; 1: an alert was logged or the week saved itself - read again if the page shows.
let reportWorkMessage = UINT(WM_APP) + 16

/// Manual saves that have ended, and when the last one failed while its line is shown.
nonisolated(unsafe) var reportSaves = 0
nonisolated(unsafe) var reportSaveFailedAt: Date?

struct ReportLoaded: Sendable {
    var report: WeeklyReport
    var alerts: [Alert]
    var ticked: Set<String>
    var savedPath: String?
    var earlier: ReportEarlier?
    /// `reportTickEdits` and `reportSaves` when the read began.
    var edits: Int, saves: Int
    /// The week's file was written after the save that failed: its line is over.
    var savedSince: Bool
}

final class ReportInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var loaded: ReportLoaded?
    private var saved: (path: String?, error: String?, week: String)?
    func load(_ l: ReportLoaded) { lock.lock(); loaded = l; lock.unlock() }
    func save(_ path: String?, _ error: String?, week: String) { lock.lock(); saved = (path, error, week); lock.unlock() }
    func take() -> (loaded: ReportLoaded?, saved: (path: String?, error: String?, week: String)?) {
        lock.lock(); defer { lock.unlock() }
        let out = (loaded, saved)
        loaded = nil; saved = nil
        return out
    }
}

let reportInbox = ReportInbox()

/// A file's place as Windows writes it, "C:\Users\...", for the saved line and File Explorer.
func windowsPath(_ url: URL) -> String {
    url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? url.path
}

/// The week ending `now` from the store (the Mac's `Monitor.makeReport`), off the window's thread.
func makeWeeklyReport(_ store: ActivityStore, now: Date) async -> (WeeklyReport, [Alert]) {
    let week = await store.week(ending: now)
    let report = WeeklyReportBuilder.build(now: now, records: week.records, badLines: week.badLines,
                                           scans: week.scans, badScanLines: week.badScanLines, alerts: week.alerts)
    return (report, AlertEngine.lastWeek(week.alerts, now: now))
}

func postReport(_ wParam: WPARAM) {
    guard let mainWindow else { return }
    PostMessageW(mainWindow, reportWorkMessage, wParam, 0)
}

func startReportRead() {
    readNotificationSetting()
    guard let store = activityStore, let mainWindow else { return }
    if reportLoading { reportReadAgain = true; return }
    reportLoading = true
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    let edits = reportTickEdits, saves = reportSaves, failed = reportSaveFailedAt
    Task {
        let (report, alerts) = await makeWeeklyReport(store, now: Date())
        let week = WeeklyReport.weekID(report.to)
        let ticked = await store.ticked(week)
        // The week's file, from disk: a file Sunday saved by itself shows here too (the Mac's T39 section 4).
        let path = await store.hasReport(week) ? windowsPath(await store.reportURL(week)) : nil
        var earlier: ReportEarlier?
        if path == nil, let last = await store.lastReport(before: week) { earlier = ReportEarlier(week: last, path: windowsPath(await store.reportURL(last))) }
        var savedSince = false
        if let failed { savedSince = await store.hasReport(week, savedSince: failed) }
        reportInbox.load(ReportLoaded(report: report, alerts: alerts, ticked: ticked, savedPath: path, earlier: earlier, edits: edits, saves: saves, savedSince: savedSince))
        PostMessageW(HWND(bitPattern: window), reportWorkMessage, 0, 0)
    }
}

func takeReportNews(reread: Bool) {
    if reread {
        if currentPage == .report { startReportRead() }
        return
    }
    let news = reportInbox.take()
    if let l = news.loaded {
        let sameWeek = weeklyReport.map { WeeklyReport.weekID($0.to) == WeeklyReport.weekID(l.report.to) } ?? false
        weeklyReport = l.report
        reportAlerts = l.alerts
        if l.edits == reportTickEdits || !sameWeek { reportTicked = l.ticked }
        // A read begun before a save knows nothing of its file.
        if l.saves == reportSaves || !sameWeek { (reportSavedPath, reportEarlier) = (l.savedPath, l.earlier) }
        // Saved since, by himself or on Sunday, or another week's: "not saved" stood beside "Saved to" for good (T223).
        if l.savedSince && l.saves == reportSaves || !sameWeek { (reportSaveError, reportSaveFailedAt) = (nil, nil) }
        reportLoading = false
        if reportReadAgain { reportReadAgain = false; if currentPage == .report { startReportRead() } }
    }
    // Another week's save says nothing on this week's page.
    if let s = news.saved, s.week == weeklyReport.map({ WeeklyReport.weekID($0.to) }) ?? s.week {
        // A failure leaves the file that is there on the page.
        reportSaves += 1
        (reportSaveError, reportSaveFailedAt) = (s.error, s.error == nil ? nil : Date())
        if let path = s.path { (reportSavedPath, reportEarlier) = (path, nil) }
    }
    if currentPage == .report, let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// Every alert the rule returns (State.swift): kept in alerts.jsonl as on the Mac; the page shows it once it is written.
func logAlert(_ alert: Alert) {
    guard let store = activityStore else { return }
    Task {
        await store.append(alert)
        postReport(1)
    }
}

/// `--alert-selftest`, the Mac's `Monitor.selftest`: the real pressure rule fed 30 s of red, with a made-up biggest group
/// so the whole text shows, logged as a test (listed on the page as one, left out of the report's counts). Memory need
/// not run short to see the alert path work.
func alertSelftest() {
    var engine = AlertEngine()
    let now = Date()
    _ = engine.evaluate(AlertInput(pressure: .critical), now: now.addingTimeInterval(-AlertEngine.redSeconds - 1))
    let test = GroupMemory(group: .browsers, bytes: 6_657_199_309)
    guard var alert = engine.evaluate(AlertInput(pressure: .critical, biggestGroup: test), now: now).first else { return }
    alert.kind = .selftest
    alert.key = "selftest"
    raise(alert)
}

func saveReportFile() {
    guard let r = weeklyReport, let store = activityStore else { return }
    let md = r.markdown(ticked: reportTicked), week = WeeklyReport.weekID(r.to)
    Task {
        do {
            let url = try await store.saveReport(md, week: week)
            reportInbox.save(windowsPath(url), nil, week: week)
        } catch {
            reportInbox.save(nil, PlainError.text(error), week: week)  // a failed save was silent on the Mac once (T39)
        }
        postReport(0)
    }
}

func showReportFile() {
    guard let path = reportSavedPath else { return }
    selectInExplorer(path)
}

func showEarlierReport() {
    guard let earlier = reportEarlier else { return }
    selectInExplorer(earlier.path)
}

func showAllAlerts() {
    reportShowsAllAlerts = true
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func toggleDrawnIdea(_ index: Int) {
    guard index < drawnIdeas.count, let r = weeklyReport, let store = activityStore else { return }
    let id = drawnIdeas[index]
    let on = !reportTicked.contains(id), week = WeeklyReport.weekID(r.to), before = reportTickSave
    if on { reportTicked.insert(id) } else { reportTicked.remove(id) }
    reportTickEdits += 1
    // In the order pressed: a tick and its undo must not land the other way round.
    reportTickSave = Task { await before?.value; await store.setTick(id, on, week: week) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// Sunday from 18:00, once per ISO week (the Mac's `Monitor.saveSundayReportIfDue`); a file saved from the page
/// earlier in the week is replaced by the whole week's, with its ticks. A PC off all Sunday evening gets no automatic
/// file that week - the page makes one any time.
func saveSundayReportIfDue(_ now: Date) {
    let ended = reportAutoInbox.take()
    if ended.done {
        autoSaving = false
        autoSaveFailedAt = ended.week == nil ? now : nil
        if let week = ended.week {
            autoSavedWeek = week
            Settings.write(autoSavedKey, week)
            // The Mac's `deliverReport`: a click opens Weekly report.
            if ended.savedNow {
                showToast(title: tf(.notifyReportTitle, ["week": week]), body: tf(.notifyReportBody, ["app": ThisApp.name]),
                          page: .report, isSilent: true)
            }
        }
    }
    guard !autoSaving, let store = activityStore, let due = WeeklyReport.automaticDue(now, calendar: .current, made: autoSavedWeek) else { return }
    let week = WeeklyReport.weekID(now)
    guard WeeklyReport.mayTryAgain(failedAt: autoSaveFailedAt, now: now) else { return }
    autoSaving = true
    Task {
        var saved = false, savedNow = false
        if await !store.hasReport(week, savedSince: due) {
            let (r, _) = await makeWeeklyReport(store, now: now)
            let ticked = await store.ticked(week)
            do {
                _ = try await store.saveReport(r.markdown(ticked: ticked), week: week)
                saved = true
                savedNow = true
            } catch {
                // Said to the debugger output, as the store's own failures are (StoreLog); tried again five minutes later.
                let line = ThisApp.name + " report: weekly report not saved: " + PlainError.text(error) + "\n"  // not words: a debugger line, as StoreLog's
                line.withCString(encodedAs: UTF16.self) { OutputDebugStringW($0) }
            }
        } else {
            saved = true
        }
        reportAutoInbox.finish(week: saved ? week : nil, savedNow: savedNow)
        postReport(1)
    }
}

/// The automatic save's end, back to the window's thread (taken by the next `saveSundayReportIfDue`, every strip tick).
final class ReportAutoInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: (week: String?, done: Bool, savedNow: Bool) = (nil, false, false)
    /// `savedNow`: this run wrote the file (a toast says so); false when the week's file was already there.
    func finish(week: String?, savedNow: Bool) { lock.lock(); result = (week, true, savedNow); lock.unlock() }
    func take() -> (week: String?, done: Bool, savedNow: Bool) {
        lock.lock(); defer { lock.unlock() }
        let out = result
        result = (nil, false, false)
        return out
    }
}

let reportAutoInbox = ReportAutoInbox()

// MARK: - The page

extension AlertKind {
    /// The Mac's colours: a test cyan, the disk, a leak and a long memory wait amber, the rest red.
    var colour: UInt32 { self == .selftest ? Graphite.accent : (self == .disk || self == .leak || self == .memoryWait ? Ink.amber : Ink.red) }
}

/// A label at the left, a value at the right and a dim note before it: the Mac's report `line`.
/// A card's line: its label wrapped on the left, its value and note on its first line at the right; returns its height
/// (22 pt for one line). Georgian's NVIDIA shader caches label is 189 pt in 121 at 820 (T185).
@discardableResult
private func reportLine(_ p: Painter, _ a: String, _ b: String, _ c: String, x: Double, y: Double, w: Double,
                        draw: Bool = true) -> Double {
    let valueW = p.width(b, 13, FW_SEMIBOLD) + 2
    let noteW = c.isEmpty ? 0 : p.width(c, 11, FW_NORMAL) + 8
    let labelW = w - valueW - noteW - 8
    // A word longer than the label's room (GDI breaks only at spaces) takes the largest size down to 0.7 of 13 at which
    // it fits, as `Painter.wrapped(shrinks:)`: Georgian's "ემულატორების" ran 2 pt past 103 in the disk card's emulator
    // images line (fit-check, 2026-12-21).
    let size = FontFit.size(13, smallest: FontFit.smallest(of: 13)) {
        wrappedSize(p.context, a, p.f($0, FW_NORMAL), width: labelW * p.k).w <= labelW * p.k
    }
    let labelH = max(20, wrappedHeight(p.context, a, p.f(size, FW_NORMAL), width: labelW * p.k) / p.k)
    if draw {
        p.text(b, p.box(x + w - valueW, y, valueW, 20), 13, FW_SEMIBOLD, Ink.white, DT_RIGHT | DT_VCENTER)
        if !c.isEmpty { p.text(c, p.box(x + w - valueW - noteW, y, noteW - 6, 20), 11, FW_NORMAL, Graphite.dim, DT_RIGHT | DT_VCENTER) }
        drawWrapped(p.context, a, p.f(size, FW_NORMAL), p.box(x, y, labelW, labelH), Ink.white)
    }
    return labelH + 2
}

private func gbText(_ v: Double?) -> String { v.map { Format.gigabytes($0) } ?? "\u{2014}" }

/// One card of the grid: its title and lines (label, value, note) or a dim sentence.
private struct ReportCard {
    var title: String
    var lines: [(String, String, String)] = []
    var note: String?
    /// The note is the card's content (the battery's sentence), drawn white and larger, not a dim aside.
    var prose = false
    var spoken: String { ([title, note].compactMap { $0 } + lines.map { labelledText($0.0, $0.1) + ($0.2.isEmpty ? "" : " " + $0.2) }).joined(separator: ", ") }
}

private func groupsCard(_ r: WeeklyReport) -> ReportCard {
    var c = ReportCard(title: t(.reportGroupsCard))
    if r.groups.isEmpty { c.note = tf(.reportGroupsNotYet, ["app": ThisApp.name]) }
    c.lines = r.groups.prefix(6).map { ($0.group.title, Format.gigabytes($0.p95GB), tf(.reportMax, ["size": Format.gigabytes($0.maxGB)])) }
    return c
}

private func diskCard(_ r: WeeklyReport) -> ReportCard {
    var c = ReportCard(title: t(.reportDisk))
    if let gr = r.disk.usedGrowthGB, let period = r.diskGrowthPeriod {
        let label: String = switch period {
        case .thisWeek: t(.reportUsedSpaceWeek)
        case .overTheLast(let s), .recorded(let s): tf(.reportUsedSpaceSpan, ["time": Format.duration(s)])
        }
        c.lines.append((label, (gr >= 0 ? "+" : "\u{2212}") + Format.gigabytes(abs(gr)), ""))
    }
    if let s = r.disk.lastScan {
        c.note = tf(.reportLastScanAt, ["date": Format.moment(Date(timeIntervalSince1970: s.t))])
        for (k, v) in s.bytes.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }).prefix(5) {
            let delta = r.disk.scanGrowth[k].map { $0 == 0 ? "" : ($0 > 0 ? "+" : "\u{2212}") + Format.diskBytes(UInt64(abs($0))) } ?? ""
            c.lines.append((WeeklyReport.categoryTitle(k, .windows), Format.diskBytes(v), delta))
        }
    } else {
        c.note = r.noScanText
    }
    return c
}

func drawReport(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad

    // Header: title, Refresh and Save as file at the right (the Mac's PageHeader).
    let saveTitle = t(.reportSaveAsFile), refreshTitle = t(.commonRefresh)
    let save = p.pill(saveTitle, x: pad + inner, y: y + 3, fromRight: true, kind: weeklyReport == nil ? .plain : .prominent)
    let refresh = p.pill(refreshTitle, x: save.x / p.k - p.originX - 8, y: y + 3, fromRight: true, kind: .plain)
    parts.append(Drawn(box: save, target: .reportSave) { saveTitle })
    parts.append(Drawn(box: refresh, target: .reportRefresh) { refreshTitle })
    p.pageTitle(RailPage.report.title, p.box(pad, y, refresh.x / p.k - p.originX - pad - 12, 34))
    y += 38
    let subtitle = tf(.reportPageSubtitleWindows, ["app": ThisApp.name])
    let subtitleH = p.wrapped(subtitle, x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim)
    parts.append(Drawn(box: p.box(pad, pad, inner, 38 + subtitleH), target: .message) { RailPage.report.title + ", " + subtitle })
    y += subtitleH + 18

    // Notifications are off: the Mac's permission card above the alerts.
    if WinToast.showsOffCard(setting: reportNotifySetting) {
        y = drawNotificationsOff(p, x: pad, y: y, w: inner, body: tf(.notifyOffBodyWindows, ["app": ThisApp.name]), parts: &parts) + 18
    }

    // Alerts of the last 7 days, newest first; past twenty the rest wait for a press (the Mac's card).
    let alerts = reportShowsAllAlerts ? reportAlerts : Array(reportAlerts.prefix(reportAlertsShown))
    let moreAlerts = reportAlerts.count - alerts.count
    let none = tf(.reportNoAlertExplainedWindows, [
        "app": ThisApp.name, "red": Format.duration(AlertEngine.redSeconds),
        "disk": percentText(Int(AlertEngine.diskFreeFraction * 100))])
    let cardInner = inner - 32
    var alertRows: [(title: String, body: String, time: String, colour: UInt32, titleH: Double, h: Double)] = []
    for a in alerts {
        let time = Format.moment(a.time)
        let textW = cardInner - 30 - (p.width(time, 11, FW_NORMAL) + 2) - 12  // as the row is drawn
        let title = a.titleText(.windows), body = a.bodyText(.windows)
        // The title names the job or app, whose name can be any length, so it wraps as the Mac's does: on one line it
        // ran past its room in 9 languages with a 23-letter name (F2's sample report).
        let titleH = max(18, wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: textW * p.k) / p.k)
        let h = titleH + wrappedHeight(p.context, body, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 10
        alertRows.append((title, body, time, a.kind.colour, titleH, h))
    }
    let noneH = alerts.isEmpty ? wrappedHeight(p.context, none, p.f(12, FW_NORMAL), width: cardInner * p.k) / p.k + 4 : 0
    let alertsTitleH = p.eyebrowHeight(t(.reportAlertsWeek), room: inner - 32)
    let alertsH = 16 + alertsTitleH + 10 + noneH + alertRows.reduce(0) { $0 + $1.h } + (moreAlerts > 0 ? 34 : 0) + 16
    let alertsBox = p.box(pad, y, inner, alertsH)
    if p.isVisible(alertsBox) {
        p.card(alertsBox)
        p.eyebrow(t(.reportAlertsWeek), x: pad + 16, y: y + 16, room: inner - 32)
        var ay = y + 16 + alertsTitleH + 10
        if alerts.isEmpty { p.wrapped(none, x: pad + 16, y: ay, w: cardInner, 12, FW_NORMAL, Graphite.dim) }
        for row in alertRows {
            p.canvas.fillRounded(p.box(pad + 16 + 6, ay + 5, 8, 8), radius: 4 * p.k, row.colour, alpha: 1)
            let timeW = p.width(row.time, 11, FW_NORMAL) + 2
            p.text(row.time, p.box(pad + inner - 16 - timeW, ay, timeW, 18), 11, FW_NORMAL, Graphite.dim, DT_RIGHT | DT_VCENTER)
            let textX = pad + 16 + 30, textW = cardInner - 30 - timeW - 12
            p.wrapped(row.title, x: textX, y: ay, w: textW, 13, FW_SEMIBOLD, Ink.white)
            p.wrapped(row.body, x: textX, y: ay + row.titleH, w: textW, 12, FW_NORMAL, Graphite.dim)
            ay += row.h
        }
    }
    parts.append(Drawn(box: alertsBox, target: .message) {
        ([t(.reportAlertsWeek)] + (alerts.isEmpty ? [none] : alertRows.map { $0.title + ". " + $0.body + " " + $0.time }))
            .joined(separator: ", ")
    })
    if moreAlerts > 0 {
        let title = "+" + numberText(moreAlerts)
        let more = p.pill(title, x: pad + 16 + 30, y: y + alertsH - 16 - 28, kind: .plain, draw: p.isVisible(alertsBox))
        parts.append(Drawn(box: more, target: .reportAllAlerts) { title + ", " + t(.reportAlertsWeek) })
    }
    y += alertsH + 18

    // The first read takes a fraction of a second (7-8 day files); until it lands only the alerts card shows.
    guard let r = weeklyReport else { return (y + pad, parts) }

    let weekLine = tf(.reportWeekLine, ["week": WeeklyReport.weekID(r.to), "recorded": Format.minutes(r.minutes),
                                        "total": Format.duration(Double(WeeklyReport.windowDays) * 86_400)])
    p.text(weekLine, p.box(pad, y, inner, 18), 12, FW_NORMAL, Graphite.dim)
    parts.append(Drawn(box: p.box(pad, y, inner, 18), target: .message) { weekLine })
    y += 18 + 12
    if let earlier = reportEarlier {
        let line = tf(.notifyReportTitle, ["week": earlier.week]), showTitle = t(.commonShowInExplorerWindows)
        let show = p.pill(showTitle, x: pad + inner, y: y, fromRight: true, kind: .plain)
        let textW = show.x / p.k - p.originX - pad - 12
        let h = max(28, p.wrapped(line, x: pad, y: y + 6, w: textW, 12, FW_NORMAL, Ink.white) + 12)
        parts.append(Drawn(box: p.box(pad, y, textW, h), target: .message) { line })
        parts.append(Drawn(box: show, target: .reportShowEarlier) { showTitle + ", " + line })
        y += h + 12
    }

    // Three tiles: the Mac's four less Swap, which Windows does not record. No minute read yet is "-", never
    // "0 min": nothing recorded is not a calm week.
    let tiles: [(String, String, UInt32)] = [
        (gbText(r.memory.p95UsedGB), t(.reportTileMemory), Graphite.accent),
        (r.memory.pressureMinutes == 0 ? "\u{2014}" : Format.minutes(r.memory.redMinutes), t(.reportTilePressure), Ink.red),
        (r.disk.freeGB.map { Format.gigabytes($0, digits: 0) } ?? "\u{2014}", t(.reportTileDiskFree), Ink.green),
    ]
    let gap = TileRow.gap
    y += p.tiles(tiles, x: pad, y: y, w: inner, parts: &parts) + gap

    // Groups, disk, battery and heat in 320-point columns (the Mac's adaptive grid), each row as tall as its tallest card.
    var cards = [groupsCard(r), diskCard(r)]
    if let line = r.batteryText { cards.append(ReportCard(title: t(.cardBattery), note: line, prose: true)) }
    // T116: the week's hottest reading and its minutes at `Heat.hotAt`, from the minute log's tMax.
    if let line = r.heatText { cards.append(ReportCard(title: WeeklyReport.heatTitle(), note: line, prose: true)) }
    let columns = max(1, min(cards.count, Int((inner + gap) / (320 + gap))))
    let cardW = (inner - gap * Double(columns - 1)) / Double(columns)
    func cardHeight(_ c: ReportCard) -> Double {
        let size: Int32 = c.prose ? 13 : 12
        let note: Double = c.note.map { wrappedHeight(p.context, $0, p.f(size, FW_NORMAL), width: (cardW - 32) * p.k) / p.k + 6 } ?? 0
        let lines = c.lines.reduce(0) { $0 + reportLine(p, $1.0, $1.1, $1.2, x: 0, y: 0, w: cardW - 32, draw: false) }
        return 16 + p.eyebrowHeight(c.title, room: cardW - 32) + 8 + note + lines + 12
    }
    var rowTop = y
    for start in stride(from: 0, to: cards.count, by: columns) {
        let row = Array(cards[start..<min(start + columns, cards.count)])
        let h: Double = row.map(cardHeight).max() ?? 0
        for (offset, c) in row.enumerated() {
            let x = pad + Double(offset) * (cardW + gap)
            let b = p.box(x, rowTop, cardW, h)
            if p.isVisible(b) {
                p.card(b)
                var ly = rowTop + 16 + p.eyebrow(c.title, x: x + 16, y: rowTop + 16, room: cardW - 32) + 8
                if let note = c.note {
                    ly += p.wrapped(note, x: x + 16, y: ly, w: cardW - 32, c.prose ? 13 : 12, FW_NORMAL,
                                    c.prose ? Ink.white : Graphite.dim) + 6
                }
                for line in c.lines {
                    ly += reportLine(p, line.0, line.1, line.2, x: x + 16, y: ly, w: cardW - 32)
                }
            }
            parts.append(Drawn(box: b, target: .card(tiles.count + start + offset)) { c.spoken })
        }
        rowTop += h + gap
    }
    y = rowTop

    // Ideas, numbered, each with its tick (the Mac's checkbox), gain, cost and effort, and the argument against it.
    var drawn: [String] = []
    let ideaTextX = pad + 16 + 30, ideaTextW = inner - 32 - 30
    var ideaRows: [(idea: WeeklyReport.Idea, lines: [(String, Int32, Int32, UInt32)], h: Double)] = []
    for (n, i) in r.ideas.enumerated() {
        let lines: [(String, Int32, Int32, UInt32)] = [
            (numberText(n + 1) + ". " + i.what(.windows), 13, FW_SEMIBOLD, Ink.white),
            (labelledText(firstCapital(t(.ideaGain)), i.gain), 12, FW_NORMAL, Ink.white),
            (labelledText(firstCapital(t(.ideaCost)), i.cost) + " \u{00B7} " + labelledText(firstCapital(t(.ideaEffort)), i.effort),
             12, FW_NORMAL, Graphite.dim),
            (labelledText(t(.reportAgainstIt), i.counter(.windows)), 12, FW_NORMAL, Graphite.dim),
        ]
        let chipW = i.recommend ? p.width(t(.reportRecommended), 11, FW_SEMIBOLD) + 20 : 0
        let h = lines.enumerated().reduce(0.0) { sum, e in
            let w = e.offset == 0 ? ideaTextW - chipW : ideaTextW
            return sum + wrappedHeight(p.context, e.element.0, p.f(e.element.1, e.element.2), width: w * p.k) / p.k + 3
        } + 12
        ideaRows.append((i, lines, h))
    }
    let empty = r.ideas.isEmpty ? r.noIdeaText : nil
    let emptyH = empty.map { wrappedHeight(p.context, $0, p.f(12, FW_NORMAL), width: (inner - 32) * p.k) / p.k + 4 } ?? 0
    let ideasTitleH = p.eyebrowHeight(t(.reportIdeasCard), room: inner - 32)
    let ideasH = 16 + ideasTitleH + 10 + emptyH + ideaRows.reduce(0) { $0 + $1.h } + 12
    let ideasBox = p.box(pad, y, inner, ideasH)
    let ideasShow = p.isVisible(ideasBox)
    if ideasShow {
        p.card(ideasBox)
        p.eyebrow(t(.reportIdeasCard), x: pad + 16, y: y + 16, room: inner - 32)
        if let empty { p.wrapped(empty, x: pad + 16, y: y + 16 + ideasTitleH + 10, w: inner - 32, 12, FW_NORMAL, Graphite.dim) }
    }
    parts.append(Drawn(box: p.box(pad, y, inner, 16 + ideasTitleH + 10), target: .message) { t(.reportIdeasCard) + (empty.map { ", " + $0 } ?? "") })
    var iy = y + 16 + ideasTitleH + 10
    for (index, row) in ideaRows.enumerated() {
        drawn.append(row.idea.id)
        let on = reportTicked.contains(row.idea.id)
        let b = p.box(pad + 8, iy - 4, inner - 16, row.h)
        if ideasShow && p.isVisible(b) {
            let tick = p.box(pad + 16, iy, 18, 18)
            if on {
                p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
                drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
            } else {
                p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
            }
            var ly = iy
            for (n, line) in row.lines.enumerated() {
                var w = ideaTextW
                if n == 0 && row.idea.recommend {
                    // The Mac's StateChip after the idea's title.
                    let chip = t(.reportRecommended), chipW = p.width(chip, 11, FW_SEMIBOLD) + 16
                    let chipBox = p.box(ideaTextX + ideaTextW - chipW, ly, chipW, 18)
                    p.canvas.fillRounded(chipBox, radius: chipBox.h / 2, Ink.green, alpha: 0.16)
                    drawText(p.context, chip, p.f(11, FW_SEMIBOLD), chipBox, DT_CENTER | DT_VCENTER, Ink.green)
                    w -= chipW + 4
                }
                ly += p.wrapped(line.0, x: ideaTextX, y: ly, w: w, line.1, line.2, line.3) + 3
            }
        }
        let said = row.lines.map(\.0).joined(separator: ". ") + (row.idea.recommend ? ". " + t(.reportRecommended) : "")
        parts.append(Drawn(box: b, target: .reportIdea(index)) {
            tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": said])
        })
        iy += row.h
    }
    drawnIdeas = drawn
    y += ideasH + 14

    // Why some ideas could not be judged, then the save's line.
    for note in r.notes.map(\.text) {
        y += p.wrapped(note, x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 8
    }
    if let e = reportSaveError {
        let line = tf(.reportNotSaved, ["reason": e])
        y += p.wrapped(line, x: pad, y: y, w: inner, 11, FW_NORMAL, Ink.amber) + 8
        parts.append(Drawn(box: p.box(pad, y - 20, inner, 18), target: .message) { line })
    }
    if let path = reportSavedPath {
        let showTitle = t(.commonShowInExplorerWindows)
        let show = p.pill(showTitle, x: pad + inner, y: y, fromRight: true, kind: .plain)
        // The folder as Windows' own dialogs name it (%LOCALAPPDATA%\…), and wrapped: on one line the whole path cut
        // Malayalam's sentence by 51 pt (fit-check after T178).
        let shown = DiskFolders.Places.current().map { DiskFolders.shown(path, $0) } ?? path
        let line = tf(.reportSavedTo, ["path": shown])
        let textW = show.x / p.k - p.originX - pad - 12
        let h = max(28, p.wrapped(line, x: pad, y: y + 6, w: textW, 11, FW_NORMAL, Graphite.dim) + 12)
        parts.append(Drawn(box: p.box(pad, y, textW, h), target: .message) { line })
        parts.append(Drawn(box: show, target: .reportShowFile) { showTitle })
        y += h + 8
    }
    return (y + pad, parts)
}

/// "gain" as a line's first word, "Gain": the Markdown writes the label mid-line, the page starts a line with it.
private func firstCapital(_ s: String) -> String { s.prefix(1).uppercased(with: Language.current.locale) + s.dropFirst() }
