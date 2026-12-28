// Background items, the Mac's launchd page on Windows (T51), drawn in the Mac's look: the services and scheduled tasks
// Windows runs without a window, third-party first, with the Mac's filter (Third-party / Microsoft / All) and tiles.
// Stop, Disable and Enable each ask first, Stop and Disable of Microsoft's items twice; the untouchable services, per-user service copies
// and boot/system services show "Protected" (DECISIONS "T51 Background items"). An action runs on a worker thread:
// Windows' permission prompt may hold it. After a stop or disable, a program of the same vendor still open gets the
// Mac's "still running" card with its Quit (the Docker lesson, 2026-11-12). The list is read when the page opens, on
// Refresh and after an action; the page then repaints only on its own news (no 5 s walk), as Health check does.
import Foundation
import PulseCore
import PulseGateKit
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// The page's state; touched only on the window's thread. nil until the first read lands: unknown, never "nothing".
nonisolated(unsafe) var bgRead: BackgroundItems.Read?
/// The start types of the services Steinra disabled, as they were at that read (`startsBefore`).
nonisolated(unsafe) var bgBefore: [String: WinServiceStart] = [:]
nonisolated(unsafe) var bgReading = false
/// Refresh pressed, or an action ended, while a read was out: one more read follows it.
nonisolated(unsafe) var bgReadAgain = false
/// An action is out (its confirmation answered, Windows' prompt perhaps up): the buttons wait.
nonisolated(unsafe) var bgActing = false
/// The answer to the last action.
nonisolated(unsafe) var bgNews: String?
/// The open program of a stopped item's vendor, offered a Quit until it is quit or the page reads it gone.
nonisolated(unsafe) var bgStillOpen: WinFreeUp.Row?
/// 0 third-party (the Mac's default), 1 Microsoft, 2 all.
nonisolated(unsafe) var bgFilter = 0
/// The rows as last drawn: a button pressed on the screen acts on the row it was drawn on.
nonisolated(unsafe) var drawnBgItems: [WinBackgroundItem] = []
/// The ticked rows by `WinBackgroundBulk.id` (T103): disabled together with one confirmation and one permission prompt.
nonisolated(unsafe) var bgTicked: Set<String> = []

let backgroundWorkMessage = UINT(WM_APP) + 14

enum BackgroundNews: @unchecked Sendable {
    case read(BackgroundItems.Read, before: [String: WinServiceStart], running: Set<UInt32>?)
    case acted(WinBackgroundItem, WinBackgroundAction, Refusal?)
    /// The ticked rows disabled together, and those that were not, with why.
    case disabledMany([WinBackgroundItem], [(WinBackgroundItem, Refusal)])
}

final class BackgroundInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var news: [BackgroundNews] = []
    func put(_ n: BackgroundNews) { lock.lock(); news.append(n); lock.unlock() }
    func take() -> [BackgroundNews] {
        lock.lock(); defer { lock.unlock() }
        let out = news
        news = []
        return out
    }
}
let backgroundInbox = BackgroundInbox()

func startBackgroundRead() {
    guard let mainWindow else { return }
    if bgReading { bgReadAgain = true; return }
    bgReading = true
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow), folder = windowsFolder
    Thread {
        backgroundInbox.put(.read(BackgroundItems.read(windowsFolder: folder), before: startsBefore(), running: RunningPrograms.read().map { Set($0.flatMap(\.pids)) }))
        PostMessageW(HWND(bitPattern: window), backgroundWorkMessage, 0, 0)
    }.start()
}

/// Services whose Disable gave no answer in time, until a read shows them disabled: it may still be done, so what they started as stays written down (T223).
nonisolated(unsafe) var bgUnsure: Set<String> = []

func takeBackgroundNews() {
    for news in backgroundInbox.take() {
        switch news {
        case .read(let read, let before, let running):
            (bgRead, bgBefore) = (read, before)
            // Disabled by now, it is no longer in doubt.
            bgUnsure.subtract(read.items.filter { $0.kind == .service && $0.start == .disabled }.map(\.key))
            if read.servicesUnread == nil { forgetStarts(after: read.items) }
            // He closed it himself: Refresh still said it was running (T223).
            if let open = bgStillOpen, let running, running.isDisjoint(with: open.program.pids) { bgStillOpen = nil }
            bgTicked = WinBackgroundBulk.ticks(bgTicked, after: read.items)
            bgReading = false
            if bgReadAgain { bgReadAgain = false; startBackgroundRead() }
        case .acted(let item, let action, let refusal):
            bgActing = false
            if let refusal, action != .enable, item.kind == .service, !WinBackground.isSurelyRefused(refusal) { bgUnsure.insert(item.key) }
            if let refusal {
                bgNews = tf(.bgNotDone, ["label": item.name, "reason": refusal.text])
            } else {
                bgNews = action.done(item.name)
                if action == .enable { _ = rememberStarts(after: .enable, on: [item]) }  // kept, the next Disable writes over it
                if action != .enable && !item.isMicrosoft { bgStillOpen = stillOpenProgram(of: item) }
            }
            startBackgroundRead()
        case .disabledMany(let items, let failures):
            bgActing = false
            bgUnsure.formUnion(failures.filter { $0.0.kind == .service && !WinBackground.isSurelyRefused($0.1) }.map(\.0.key))
            let failed = Set(failures.map { WinBackgroundBulk.id($0.0) })
            let done = items.filter { !failed.contains(WinBackgroundBulk.id($0)) }
            bgTicked.subtract(done.map(WinBackgroundBulk.id))
            let lines = [WinBackgroundWords.disabledLine(done.map(\.name))].compactMap { $0 }
                + failures.map { tf(.bgNotDone, ["label": $0.0.name, "reason": $0.1.text]) }
            bgNews = lines.joined(separator: "\n")
            startBackgroundRead()
        }
    }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The start types services had before Steinra disabled them (`%LOCALAPPDATA%\Steinra\services-disabled.json`), so
/// Enable puts each back; Windows forgets it once a service is Disabled.
/// Missing, held or broken, the file reads as empty: Enable then sets Manual. A held one is asked again for up to 1 s
/// and is never written over (W9's twin, 2026-12-20): it may name every service disabled before.
/// Written before the act: for the ones Enable is offered for only when Steinra disabled them (T213) it is the only way back, and written after
/// it a held file, or a Steinra that ended meanwhile, lost it for good (T223).
var servicesBefore: StoredJSON<[String: WinServiceStart]>? {
    Settings.folder.map { StoredJSON(url: URL(fileURLWithPath: $0).appendingPathComponent("services-disabled.json"), fresh: [:]) }
}

func startsBefore() -> [String: WinServiceStart] { servicesBefore?.current(tries: 10, wait: 0.1) ?? [:] }

/// The file after an action (`WinBackground.remembered`): written only when it changes. Why it could not be; nil when it stands.
func rememberStarts(after action: WinBackgroundAction, on items: [WinBackgroundItem]) -> Refusal? {
    guard items.contains(where: { $0.kind == .service }) else { return nil }
    guard let file = servicesBefore, let old = file.forUpdate(tries: 10, wait: 0.1) else { return .systemCode(Int(ERROR_SHARING_VIOLATION)) }
    let map = WinBackground.remembered(old, after: action, on: items)
    guard map != old else { return nil }
    do { try file.save(map) } catch { return Refusal(error) }
    return nil
}

/// What was written down for a service that is not disabled now goes (`WinBackground.kept`). Not while an action is out or a newer read waits: this read may be
/// from before it. A copy that only measures writes nothing.
func forgetStarts(after items: [WinBackgroundItem]) {
    guard !measuringCopy, !bgActing, !bgReadAgain, WinBackground.kept(bgBefore, after: items, unsure: bgUnsure) != bgBefore,
          let file = servicesBefore, let old = file.forUpdate(tries: 1, wait: 0) else { return }
    let map = WinBackground.kept(old, after: items, unsure: bgUnsure)
    if map != old, (try? file.save(map)) != nil { bgBefore = map }
}

/// What was written down for a Disable that Windows refused goes again.
func takeBackStarts(_ items: [WinBackgroundItem], before: [String: WinServiceStart]) {
    guard !items.isEmpty, let file = servicesBefore, let old = file.forUpdate(tries: 10, wait: 0.1) else { return }
    let map = WinBackground.takenBack(old, items, before: before)
    if map != old { try? file.save(map) }  // kept, it only names a start type the service has
}

/// A vendor program still open after its service or task stopped (`WinBackground.stillOpen`).
func stillOpenProgram(of item: WinBackgroundItem) -> WinFreeUp.Row? {
    RunningPrograms.read().flatMap { WinBackground.stillOpen(item, among: $0, windowsFolder: windowsFolder, ownName: ownName) }
}

extension WinBackgroundAction {
    var title: String {
        switch self {
        case .stop: t(.bgActionStop)
        case .disable: t(.bgActionDisable)
        case .enable: t(.bgActionEnable)
        }
    }

    func confirmTitle(_ label: String) -> String {
        switch self {
        case .stop: tf(.bgConfirmStop, ["label": label])
        case .disable: tf(.bgConfirmDisable, ["label": label])
        case .enable: tf(.bgConfirmEnable, ["label": label])
        }
    }

    func explanation(_ item: WinBackgroundItem) -> String {
        switch self {
        case .stop: t(.bgExplainStopWindows)
        case .disable: t(.bgExplainDisable)
        case .enable: item.kind == .service ? tf(.bgExplainEnableServiceWindows, ["app": ThisApp.name]) : t(.bgExplainEnable)
        }
    }

    /// What the page says once it is done, with how to undo it (the Mac's sentences).
    func done(_ label: String) -> String {
        switch self {
        case .stop: tf(.bgDoneStop, ["label": label])
        case .disable: tf(.bgDoneDisable, ["label": label])
        case .enable: tf(.bgDoneEnable, ["label": label])
        }
    }
}

/// The rows the filter shows.
func shownBackground() -> [WinBackgroundItem] {
    (bgRead?.items ?? []).filter { bgFilter == 2 || $0.isMicrosoft == (bgFilter == 1) }
}

func chooseBackgroundFilter(_ index: Int) {
    bgFilter = index
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// Stop, Disable or Enable on a drawn row, after its confirmations (`needsSecondConfirmation`), on a worker thread.
func actOnDrawnBackground(_ index: Int, _ action: WinBackgroundAction) {
    guard !bgActing, index < drawnBgItems.count, let mainWindow else { return }
    // Held at this moment, the file reads as empty: the buttons were drawn by the last read.
    let item = drawnBgItems[index], before = startsBefore()[item.key] ?? bgBefore[item.key]
    guard WinBackground.actions(for: item, before: before).contains(action) else { return }
    guard confirm(title: action.confirmTitle(item.name), body: action.explanation(item) + "\n" + t(.commonWindowsMayAsk),
                  action: action.title) else { return }
    if WinBackground.needsSecondConfirmation(item, action) {
        guard confirm(title: t(.commonAreYouSure), body: tf(.bgMicrosoftWarningWindows, ["label": item.name]),
                      action: action.title) else { return }
    }
    let elevated = WinBackground.elevated(action, item, before: before).map { ($0.tool, WindowsCommandLine.join($0.arguments)) }
    bgActing = true
    bgNews = nil
    bgStillOpen = nil
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        let kept = startsBefore()
        let refusal = action == .disable
            ? WinBackground.disabled(write: { rememberStarts(after: .disable, on: [item]) },
                                     act: { BackgroundItems.perform(action, on: item, before: before, elevated: elevated, owner: window) },
                                     takeBack: { takeBackStarts([item], before: kept) })
            : BackgroundItems.perform(action, on: item, before: before, elevated: elevated, owner: window)
        backgroundInbox.put(.acted(item, action, refusal))
        PostMessageW(HWND(bitPattern: window), backgroundWorkMessage, 0, 0)
    }.start()
}

/// A click on a tickable drawn row ticks or unticks it.
func toggleBackgroundTick(_ index: Int) {
    guard !bgActing, index < drawnBgItems.count, WinBackgroundBulk.isTickable(drawnBgItems[index]) else { return }
    let id = WinBackgroundBulk.id(drawnBgItems[index])
    if bgTicked.contains(id) { bgTicked.remove(id) } else { bgTicked.insert(id) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// Tick all ticks the tickable rows shown; once all of them are ticked the same pill unticks them.
func tickAllBackground() {
    guard !bgActing else { return }
    let all = WinBackgroundBulk.tickAll(shown: shownBackground())
    if all.isSubset(of: bgTicked) { bgTicked.subtract(all) } else { bgTicked.formUnion(all) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The ticked rows the filter shows: only what the owner can see is acted on.
func tickedBackground() -> [WinBackgroundItem] {
    shownBackground().filter { WinBackgroundBulk.isTickable($0) && bgTicked.contains(WinBackgroundBulk.id($0)) }
}

/// Disable selected: one confirmation naming every row, then each with the owner's rights; those only an administrator
/// may change go to one elevated copy of Steinra, so Windows asks once (the Mac's one password prompt).
func disableTickedBackground() {
    let items = tickedBackground()
    guard !bgActing, !items.isEmpty, let mainWindow else { return }
    let names = items.map(\.name).joined(separator: "\n")
    guard confirm(title: WinBackgroundWords.disableTitle(items.map(\.name)),
                  body: names + "\n\n" + t(.bgExplainDisable) + "\n" + t(.commonWindowsMayAsk),
                  action: t(.bgActionDisable)) else { return }
    bgActing = true
    bgNews = nil
    bgStillOpen = nil
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        var failures: [(WinBackgroundItem, Refusal)] = [], denied: [WinBackgroundItem] = []
        let kept = startsBefore(), unwritten = rememberStarts(after: .disable, on: items)
        for item in items {
            if item.kind == .service, let unwritten { failures.append((item, unwritten)); continue }
            guard let refusal = BackgroundItems.perform(.disable, on: item, before: nil, elevated: nil, owner: window) else { continue }
            if refusal == .notPermitted { denied.append(item) } else { failures.append((item, refusal)) }
        }
        if !denied.isEmpty { failures += disableElevated(denied, owner: window) }
        if unwritten == nil { takeBackStarts(failures.filter { WinBackground.isSurelyRefused($0.1) }.map(\.0), before: kept) }
        backgroundInbox.put(.disabledMany(items, failures))
        PostMessageW(HWND(bitPattern: window), backgroundWorkMessage, 0, 0)
    }.start()
}

/// Hands `items` to one elevated copy of Steinra through Windows' permission prompt and reads its answer; every item
/// it did not answer for fails with why the copy gave no answer (the leftovers' hand-off, T96).
func disableElevated(_ items: [WinBackgroundItem], owner: UInt) -> [(WinBackgroundItem, Refusal)] {
    guard let program = Elevated.ownExecutable(), let folder = Settings.folder else {
        return items.map { ($0, .couldNotStart(tool: ThisApp.name)) }
    }
    _ = withWide(folder) { CreateDirectoryW($0, nil) }  // fails harmlessly when the folder is already there
    let request = folder + "\\" + WinBackgroundBulk.requestName, report = folder + "\\" + WinBackgroundBulk.reportName
    // A fresh empty report, so an earlier run's answer is never read as this one's; the copy writes only into it.
    guard let reportID = ElevatedHandoff.newReport(report) else { return items.map { ($0, .couldNotStart(tool: ThisApp.name)) } }
    let sha: String
    do { sha = try ElevatedHandoff.writeRequest(WinBackgroundBulk.request(items), to: request) } catch {
        return items.map { ($0, Refusal(error)) }
    }
    let arguments = WinBackgroundBulk.elevatedArguments(request: request, report: report, sha: sha, reportID: reportID)
    let run = Elevated.run(program, WindowsCommandLine.join(arguments), owner: owner, seconds: 120)
    let answers = ElevatedHandoff.readReport(report, id: reportID).map(WinGoneRules.decode) ?? [:]
    let silent: Refusal = switch run {
    case .cancelled: .cancelled
    case .timedOut: .timedOut(tool: ThisApp.name, seconds: 120)
    case .couldNotStart: .couldNotStart(tool: ThisApp.name)
    case .unwatched: .outputUnread(tool: ThisApp.name)
    case .exited(let code): .exitedSilently(tool: ThisApp.name, code: Int32(bitPattern: code))
    }
    return items.compactMap { item in
        guard let answer = answers[WinBackgroundBulk.id(item)] else { return (item, silent) }
        return answer.map { (item, $0) }
    }
}

/// `--disable-background <request> --background-report <report> --request-sha256 <hex> --report-id <id>`, run elevated:
/// reads the list itself, disables each asked row it still finds tickable, writes the report (the leftovers' line
/// format), exits 0; 2 for a request it will not read - one rewritten since the page wrote it included (T202).
func runBackgroundDisable() -> Int32 {
    guard let files = WinBackgroundBulk.elevatedFiles(arguments),
          let text = ElevatedHandoff.readRequest(files.request, sha: files.sha) else { return 2 }
    let asked = WinBackgroundBulk.asked(text)
    guard !asked.isEmpty else { return 2 }
    let items = BackgroundItems.read(windowsFolder: windowsFolder).items
    let outcomes: [(id: String, why: Refusal?)] = asked.map { id in
        switch WinBackgroundBulk.resolve(id, in: items) {
        case .failure(let why): (id, why)
        case .success(let item): (id, BackgroundItems.perform(.disable, on: item, before: nil, elevated: nil, owner: 0))
        }
    }
    return ElevatedHandoff.writeReport(WinGoneRules.encode(outcomes), to: files.report, id: files.reportID) ? 0 : 1
}

func quitStillOpen() {
    // Cancel, or another Quit still out, leaves the card with its button (T223).
    guard let row = bgStillOpen, quit(row) else { return }
    bgStillOpen = nil
    bgNews = nil
}

// MARK: - The page

func drawBackground(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad, dash = "\u{2014}"
    var y = pad
    let refreshTitle = t(.commonRefresh)
    let refresh = p.pill(refreshTitle, x: pad + inner, y: y + 3, fromRight: true, kind: .plain)
    parts.append(Drawn(box: refresh, target: .bgRefresh) { refreshTitle })
    p.pageTitle(RailPage.background.title, p.box(pad, y, refresh.x / p.k - p.originX - pad - 12, 34))
    y += 38
    y += p.wrapped(t(.bgSubtitleWindows), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18

    // The Mac's four tiles ("—" until the list is read, or while one of the two lists could not be read).
    let all = bgRead?.items
    let whole = bgRead.map { $0.servicesUnread == nil && $0.tasksUnread == nil } ?? false
    func count(_ keep: (WinBackgroundItem) -> Bool) -> String { whole ? numberText(all!.filter(keep).count) : dash }
    let tiles: [(String, String, UInt32)] = [
        (count { $0.running }, t(.bgTileRunning), Graphite.accent),
        (count { !$0.enabled }, t(.bgTileDisabled), Graphite.dim),
        (count { !$0.isMicrosoft }, t(.bgFilterThirdParty), Ink.amber),
        (count { $0.isMicrosoft }, t(.bgFilterMicrosoftWindows), Ink.violet),
    ]
    y += p.tiles(tiles, x: pad, y: y, w: inner, parts: &parts) + 18

    // The Mac's segmented Show picker, as three pills: the chosen one lit.
    let filters = [t(.bgFilterThirdParty), t(.bgFilterMicrosoftWindows), t(.bgFilterAll)]
    var x = pad
    for (index, title) in filters.enumerated() {
        let b = p.pill(title, x: x, y: y, kind: index == bgFilter ? .prominent : .plain)
        parts.append(Drawn(box: b, target: .bgFilter(index)) { title + (index == bgFilter ? ", " + t(.commonSelected) : "") })
        x = b.right / p.k - p.originX + 8
    }
    y += 28 + 18

    // T103: Tick all (Untick all once every tickable row shown is ticked) and Disable selected, while a row can be ticked.
    let tickable = shownBackground().filter(WinBackgroundBulk.isTickable)
    if !tickable.isEmpty {
        let allOn = WinBackgroundBulk.tickAll(shown: tickable).isSubset(of: bgTicked)
        let tickTitle = allOn ? t(.diskUntickAll) : t(.diskTickAll)
        let tickBox = p.pill(tickTitle, x: pad, y: y, kind: .plain)
        parts.append(Drawn(box: tickBox, target: .bgTickAll) { tickTitle })
        let count = tickedBackground().count
        if count > 0 {
            let title = tf(.bgDisableSelected, ["count": numberText(count)])
            let disable = p.pill(title, x: tickBox.right / p.k - p.originX + 8, y: y, kind: .destructive)
            parts.append(Drawn(box: disable, target: .bgDisableTicked) { title })
        }
        y += 28 + 18
    }

    // A Quit's answer from the still-running card (Force Quit… while the program stays open), the last action's
    // answer, then the still-running card itself.
    let quitNews = pageMessagePage == .background ? pageMessage : nil
    for (index, (message, offerForce)) in [(quitNews, forceOffer != nil), (bgNews, false)].enumerated() {
        guard let message else { continue }
        let forceTitle = t(.forceQuitEllipsis)
        let reserve = offerForce ? p.width(forceTitle, 12, FW_SEMIBOLD) + 28 + 16 : 0
        let textW = inner - 28 - reserve
        let h = max(48, wrappedHeight(p.context, message, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 24)
        p.card(p.box(pad, y, inner, h), corner: Graphite.note)
        drawWrapped(p.context, message, p.f(12, FW_NORMAL), p.box(pad + 14, y, textW, h), Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner - reserve, h), target: .group(1 + index)) { message })
        if offerForce {
            let force = p.pill(forceTitle, x: pad + inner - 14, y: y + (h - 28) / 2, fromRight: true, kind: .destructive)
            parts.append(Drawn(box: force, target: .force) { forceTitle })
        }
        y += h + 18
    }
    if let open = bgStillOpen {
        let text = tf(.bgStillRunningWindows, ["app": open.program.name])
        let quitTitle = tf(.commonQuitApp, ["app": open.program.name])
        let buttonW = p.width(quitTitle, 12, FW_SEMIBOLD) + 28
        let textW = inner - 28 - buttonW - 16
        let textH = wrappedHeight(p.context, text, p.f(12, FW_NORMAL), width: textW * p.k) / p.k
        let h = max(52, textH + 24)
        p.card(p.box(pad, y, inner, h), corner: Graphite.row)
        drawWrapped(p.context, text, p.f(12, FW_NORMAL), p.box(pad + 14, y + (h - textH) / 2, textW, textH + 2), Ink.white, centred: false)
        parts.append(Drawn(box: p.box(pad, y, textW + 14, h), target: .group(3)) { text })
        let b = p.pill(quitTitle, x: pad + inner - 14, y: y + (h - 28) / 2, fromRight: true, kind: .prominent)
        parts.append(Drawn(box: b, target: .bgQuit) { quitTitle })
        y += h + 18
    }

    // What could not be read, each in the Mac's amber.
    for (index, (why, key)) in [(bgRead?.servicesUnread, StringKey.bgServicesUnreadWindows), (bgRead?.tasksUnread, .bgTasksUnreadWindows)].enumerated() {
        guard let why else { continue }
        let text = tf(key, ["app": ThisApp.name, "reason": why.text])
        let top = y
        y += p.wrapped(text, x: pad, y: y, w: inner, 12, FW_SEMIBOLD, Ink.amber) + 14
        parts.append(Drawn(box: p.box(pad, top, inner, y - top), target: .group(4 + index)) { text })
    }
    if bgFilter != 0 {
        let note = t(.bgMicrosoftNoteWindows)
        let top = y
        y += p.wrapped(note, x: pad, y: y, w: inner, 11, FW_NORMAL, Graphite.dim) + 14
        parts.append(Drawn(box: p.box(pad, top, inner, y - top), target: .message) { note })
    }

    let items = shownBackground()
    drawnBgItems = items
    if bgRead == nil {
        y += p.state(t(.runningReading), x: pad, y: y, w: inner) + 10
    } else if items.isEmpty {
        y += p.state(t(.bgNothingMatches), x: pad, y: y, w: inner) + 10
    }
    let rowHeight = 54.0
    for (index, item) in items.enumerated() {
        let shows = p.isVisible(p.box(pad, y, inner, rowHeight))
        if shows { p.card(p.box(pad, y, inner, rowHeight), corner: Graphite.row) }
        var right = pad + inner - 12
        let buttonY = y + 13
        var spoken = [item.name]
        let actions = WinBackground.actions(for: item, before: bgBefore[item.key])
        var boxes: [(Box, WinBackgroundAction)] = []
        for action in actions.reversed() {
            let b = p.pill(action.title, x: right, y: buttonY, fromRight: true, kind: .plain, draw: shows)
            boxes.append((b, action))
            right = b.x / p.k - p.originX - 8
        }
        if actions.isEmpty, WinBackground.isProtected(item) {
            right = chip(p, t(.bgProtected), right: right, y: buttonY + 3, Graphite.dim, draw: shows) - 8
            spoken.append(t(.bgProtected))
        }
        let (stateWord, stateInk) = backgroundState(item)
        right = chip(p, stateWord, right: right, y: buttonY + 3, stateInk, draw: shows) - 8
        spoken.append(stateWord)
        let kind = item.kind == .service ? t(.bgKindServiceWindows) : t(.bgKindTaskWindows)
        let detail = [kind, item.kind == .task ? WinBackground.taskFolder(path: item.key) : nil, item.program]
            .compactMap { $0 }.joined(separator: " \u{00B7} ")
        spoken.append(detail)
        let canTick = WinBackgroundBulk.isTickable(item), on = canTick && bgTicked.contains(WinBackgroundBulk.id(item))
        let textX = pad + 14 + (canTick ? 30 : 0)
        if shows {
            if canTick {
                // The disk page's tick box (T103).
                let tick = p.box(pad + 14, y + (rowHeight - 18) / 2, 18, 18)
                if on {
                    p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
                    drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
                } else {
                    p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                }
            }
            let textW = right - textX
            p.text(item.name, p.box(textX, y + 8, textW, 20), 13, FW_SEMIBOLD, item.enabled ? Ink.white : Graphite.dim, mayCut: true)
            p.text(detail, p.box(textX, y + 28, textW, 16), 11, FW_NORMAL, Graphite.dim, mayCut: true)
        }
        let joined = spoken.joined(separator: ", ")
        let said = canTick ? tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": joined]) : joined
        parts.append(Drawn(box: p.box(pad, y, right - pad, rowHeight), target: .bgRow(index)) { said })
        for (b, action) in boxes.reversed() {
            parts.append(Drawn(box: b, target: .bgAction(index, action)) { action.title + ", " + item.name })
        }
        y += rowHeight + 8
    }
    return (y + pad, parts)
}

/// The Mac's state chip: disabled first (it decides what happens next), then running / stopping / stopped. Disabled is for the next
/// start: Windows does not stop what runs, so one that still does says both (T212).
func backgroundState(_ item: WinBackgroundItem) -> (String, UInt32) {
    // Windows counts one it is stopping as running: "Disabled, Running" stood over it in the colour of a running one (T223).
    if item.stopping, !item.enabled { return (factLine([t(.bgStateDisabled), t(.bgStateStoppingWindows)]), Ink.amber) }
    if !item.enabled { return item.running ? (factLine([t(.bgStateDisabled), t(.commonRunning)]), Graphite.accent) : (t(.bgStateDisabled), Graphite.dim) }
    if item.stopping { return (t(.bgStateStoppingWindows), Ink.amber) }
    return item.running ? (t(.commonRunning), Graphite.accent) : (t(.bgStateStoppedWindows), Graphite.dim)
}
