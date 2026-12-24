// T115 (owner, 2026-12-06: Windows' Game mode takes the Mac's gamer mode, DECISIONS "T115"): the preview's frame above
// the Optimize / Game mode row while game mode is on, as the Mac's GamerSection. It lists every heavy job with Pause /
// Resume and Stop..., the apps and the background programs (`WinGamerPick`, biggest 8 each, none ticked), with Tick
// all and Quit ticked behind one confirmation (a background program has no window to close: a second, Force Quit's).
// The lines scroll inside the frame, a whole line per step, so the panel fits the screen; the note and the buttons
// stay. Save choice keeps the ticked lines by path and the Pause all heavy jobs tick in `gamer.json`; the next press
// offers that choice once (`offerGamerChoice`), Cancel leaving everything as it was.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// One line of the frame's scrolling list.
enum GamerLine: Equatable {
    case heading(String)
    case noJobs
    /// Index into `gamerJobs`.
    case job(Int)
    /// Index into `gamerLists.all`.
    case program(Int)
}

/// The jobs and lists as last read; the frame draws these.
nonisolated(unsafe) var gamerJobs: [WorkItem] = []
nonisolated(unsafe) var gamerRows: [WinFreeUp.Row] = []
nonisolated(unsafe) var gamerLists = WinGamerPick.Lists(apps: [], background: [])
/// The jobs and programs as last drawn, each by the place its line keeps for itself (`RowSlots`): a press and a screen
/// reader's name reach the line they were made on. The lists are read every 5 s and move with CPU and memory, and by its
/// number a press reached the neighbour when a repaint came before the release (T115, T229).
nonisolated(unsafe) private var gamerJobSlots = RowSlots<JobKey>(capacity: GamerJobIDs.jobs)
nonisolated(unsafe) private var gamerProgramSlots = RowSlots<String>(capacity: GamerJobIDs.ticks)
nonisolated(unsafe) var gamerShownJobs: [Int: WorkItem] = [:]
nonisolated(unsafe) var gamerShownPrograms: [Int: WinProgram] = [:]
nonisolated(unsafe) var gamerTicked: Set<String> = []
/// What Quit ticked or the saved choice has closed since game mode began: still of his choice (`WinGamerPick.saving`).
nonisolated(unsafe) var gamerClosed: Set<String> = []
nonisolated(unsafe) var gamerPauseTicked = false
/// The answer to the frame's last button.
nonisolated(unsafe) var gamerNews: String?
/// The first list line shown; the wheel and the two arrows move it a line at a time.
nonisolated(unsafe) var gamerScroll = 0
nonisolated(unsafe) var gamerReadAt: Date?
/// Where the frame was last drawn in the panel (points): a scroll press measures the list there.
nonisolated(unsafe) var gamerFrameTopShown = 0.0
/// A wheel's turn not yet a whole notch (a precise touchpad sends parts of one).
nonisolated(unsafe) var gamerWheel = 0
/// A confirmation opened from the preview is up: the preview stays open behind it instead of hiding as it does when
/// anything else takes the focus.
nonisolated(unsafe) var previewAsking = false

/// `--force-gamer-frame` draws the frame without turning game mode on (a check, never a setting), and `--fit-check`
/// sets it while it measures the preview: game mode lowers the owner's programs and switches the laptop's GPU and
/// screen, so the frame's presses and words went unchecked by any copy an agent runs (W4).
nonisolated(unsafe) var forceGamerFrame = arguments.contains("--force-gamer-frame")
/// The preview shows the frame: game mode is on, or a check draws it.
var gamerFrameShown: Bool { gameModeOn || forceGamerFrame }

/// The saved choice (`GamerPick.Saved`), beside Steinra's other files.
let gamerFile = JobsFile.gamer

/// The jobs a press can pause or stop: every heavy job, as the Mac's GamerSection lists them; the lines scroll. Cut at
/// eight before T173, a ninth job was neither shown nor counted.
func gamerJobItems() -> [WorkItem] {
    (jobItems ?? []).filter { $0.kind.joinsOrder }
}

/// Every process of every My jobs row as last read, sessions included, and those above them - the terminal or the editor it
/// runs in (T203): the frame's quit lists leave their programs out, and Free up memory never suggests one.
/// nil while they were never read: nobody's yet, which is not "no job's" (T223).
func jobHostPIDs() -> Set<UInt32>? {
    guard let jobItems else { return nil }
    let members = Set(jobItems.flatMap { jobControl.members(of: $0.key) }.map(\.pid))
    return Set(WinWork.hosts(members, in: jobProcesses).map { UInt32(bitPattern: $0) })
}

/// The Claude Code sessions' own processes and those above them: with one of these its session ends (T223, G3-2). nil as in `jobHostPIDs`.
func sessionHostPIDs() -> Set<UInt32>? {
    guard let jobItems else { return nil }
    let sessions = Set(jobItems.filter { $0.kind == .claudeSession }.map(\.pid))
    return Set(WinWork.hosts(sessions, in: jobProcesses).map { UInt32(bitPattern: $0) })
}

/// Reads the programs and the jobs again; the preview's 2 s refresh calls it at most every 5 s while the frame shows,
/// as the Mac reads only while its section shows.
func readGamer(now: Date = Date(), force: Bool = false) {
    guard force || gamerReadAt.map({ !$0.isWithin(5, of: now) }) ?? true else { return }
    gamerReadAt = now
    readJobs()
    gamerJobs = gamerJobItems()
    // No process list from Windows (T108): the lists stay as last read.
    guard let programs = RunningPrograms.read() else { return }
    gamerRows = WinFreeUp.rows(programs, windowsFolder: windowsFolder, ownName: ownName)
    gamerLists = WinGamerPick.lists(gamerRows, jobPIDs: jobHostPIDs(), ticked: gamerTicked, windowsFolder: windowsFolder, ownName: ownName)
}

/// The frame's list, top to bottom: the jobs (or "no heavy jobs"), then the apps and the background programs under
/// their headings, a heading only over a list that has lines.
func gamerLines() -> [GamerLine] {
    var lines: [GamerLine] = [.heading(t(.sectionJobs))]
    lines += gamerJobs.isEmpty ? [.noJobs] : gamerJobs.indices.map { .job($0) }
    if !gamerLists.apps.isEmpty {
        lines.append(.heading(t(.gamerApps)))
        lines += gamerLists.apps.indices.map { .program($0) }
    }
    if !gamerLists.background.isEmpty {
        lines.append(.heading(t(.gamerBackground)))
        lines += gamerLists.background.indices.map { .program(gamerLists.apps.count + $0) }
    }
    return lines
}

/// Game mode turned on from the preview or Overview: the lists read now, nothing ticked but the saved lines, and the
/// saved choice offered once.
func gamerStarted() {
    let saved = gamerFile.load(fresh: GamerPick.Saved.none)
    gamerTicked = Set(saved.ids)
    gamerClosed = []
    gamerPauseTicked = saved.pauseJobs
    gamerNews = nil
    gamerScroll = 0
    readGamer(force: true)
    offerGamerChoice(saved)
}

/// The owner's saved choice, once per press (owner, 2026-12-06: one confirmation, never acting on the press alone -
/// HARD RULES): the saved lines running now and the pause tick. OK acts; Cancel keeps game mode on, nothing touched.
func offerGamerChoice(_ saved: GamerPick.Saved) {
    guard !saved.isEmpty else { return }
    let offer = WinGamerPick.offer(saved, rows: gamerRows, jobPIDs: jobHostPIDs(), windowsFolder: windowsFolder, ownName: ownName)
    let programs = offer.apps + offer.background
    // Every heavy job (the Mac's `WorkControl.pauseAll`).
    let pauses = saved.pauseJobs && (jobItems ?? []).contains { $0.kind.joinsOrder && !jobControl.isPaused($0.key) }
    guard !programs.isEmpty || pauses else { return }
    var lines: [String] = []
    if !programs.isEmpty {
        lines.append(tf(.gamerQuitTicked, ["count": numberText(programs.count)]) + " — " + programs.map(\.label).joined(separator: ", "))
    }
    if pauses { lines.append(t(.gamerPauseAll)) }
    guard askFromPreview(title: t(.gamerOfferTitle), body: lines.joined(separator: "\n"), action: t(.commonOK)) else { return }
    quitGamerPrograms(apps: offer.apps, background: offer.background)
    if pauses {
        // After the question, which can stay open for minutes: a job or a child started meanwhile is paused too (W5).
        readJobs()
        jobControl.pauseAll(now: Date())
    }
}

/// A Windows task dialog over the preview, which stays open behind it.
func askFromPreview(title: String, body: String, action: String) -> Bool {
    previewAsking = true
    defer {
        previewAsking = false
        if let preview, IsWindowVisible(preview) { SetForegroundWindow(preview) }
    }
    // Turned on from Overview the preview is hidden: the dialog sits on the main window instead.
    let parent = preview.flatMap { IsWindowVisible($0) ? $0 : nil } ?? mainWindow
    return confirm(title: title, body: body, action: action, parent: parent)
}

/// Apps are asked to close as their own close button asks; background programs have no window, so they end only
/// after Force Quit's own confirmation (HARD RULES: force quit only after a second confirmation). The jobs are read again
/// after each question: one that a job has begun in since stays open (`WinGamerPick.isFree`).
func quitGamerPrograms(apps: [WinProgram], background: [WinProgram]) {
    readJobs()
    var hosts = jobHostPIDs()
    var answers = apps.map { one -> (program: WinProgram, answer: WinGamerPick.Answer) in
        guard WinGamerPick.isFree(one, of: hosts) else { return (one, .open) }
        return (one, WinGamerPick.answer(windowsAsked: ProgramControl.askToClose(one), stillRuns: !ProgramControl.running(one).isEmpty))
    }
    if !background.isEmpty {
        let names = background.map(\.label).joined(separator: ", ")
        if askFromPreview(title: tf(.forceQuitTitle, ["job": names]), body: tf(.jobStopNoWindowWindows, ["job": names]),
                          action: t(.forceQuitButton)) {
            readJobs()
            hosts = jobHostPIDs()
            answers += background.map { one -> (program: WinProgram, answer: WinGamerPick.Answer) in
                guard WinGamerPick.isFree(one, of: hosts) else { return (one, .open) }
                let end = ProgramControl.forceEnd(one)
                return (one, WinGamerPick.answer(WinFreeUp.forced(ran: end.ran, ended: end.ended)))
            }
        }
    }
    gamerNews = WinGamerWords.news(answers)
    let went = answers.filter { $0.answer != .open }.map { WinGamerPick.id($0.program) }
    gamerTicked.subtract(went)
    gamerClosed.formUnion(went)
    readGamer(force: true)
}

/// Quit ticked: one confirmation naming them all, then the background programs' second.
func quitTickedGamer() {
    let chosen = WinGamerPick.chosen(gamerLists, ticked: gamerTicked)
    let all = chosen.apps + chosen.background
    guard !all.isEmpty else { return }
    let body = all.map(\.label).joined(separator: ", ") + "\n\n" + t(.jobsQuitBody)
    guard askFromPreview(title: tf(.gamerQuitTicked, ["count": numberText(all.count)]), body: body,
                         action: t(.commonQuit)) else { return }
    quitGamerPrograms(apps: chosen.apps, background: chosen.background)
}

/// How many ticked lines Quit ticked would ask now.
func gamerChosenCount() -> Int {
    let chosen = WinGamerPick.chosen(gamerLists, ticked: gamerTicked)
    return chosen.apps.count + chosen.background.count
}

func toggleGamerTick(_ index: Int) {
    guard let program = gamerShownPrograms[index] else { return }
    WinGamerPick.toggle(WinGamerPick.id(program), ticked: &gamerTicked, closed: &gamerClosed)
}

/// Tick all, or Untick all once every line is ticked (the Mac's, owner 2026-12-06).
func toggleGamerTickAll() {
    gamerTicked = WinGamerPick.tickAll(gamerLists, ticked: gamerTicked)
    if gamerTicked.isEmpty { gamerClosed = [] }
}

func saveGamerChoice() {
    // "Saved" only when it is (T203, the Mac's 7aa0c984): on a full disk the next game offered the old choice.
    let refusal = gamerFile.save(GamerPick.Saved(ids: WinGamerPick.saving(ticked: gamerTicked, closed: gamerClosed), pauseJobs: gamerPauseTicked))
    gamerNews = refusal?.text ?? t(.gamerSaved)
}

func toggleGamerJob(_ index: Int) {
    guard let item = gamerShownJobs[index] else { return }
    if jobControl.isPaused(item.key) {
        jobControl.resume(item.key)
    } else if !pauseJob(item.key) {
        gamerNews = notReached(item.name)  // as My jobs' Pause (T167): a job that runs on never looks paused unsaid
    }
}

/// Stop... as My jobs' row does it, the confirmations over the preview.
func stopGamerJob(_ index: Int) {
    guard let item = gamerShownJobs[index] else { return }
    previewAsking = true
    defer {
        previewAsking = false
        if let preview, IsWindowVisible(preview) { SetForegroundWindow(preview) }
    }
    stopJob(item, parent: preview.flatMap { IsWindowVisible($0) ? $0 : nil } ?? mainWindow)
    readGamer(force: true)
}

func scrollGamer(by lines: Int, shown: Int) {
    let total = gamerLines().count
    gamerScroll = min(max(0, gamerScroll + lines), max(0, total - shown))
}

// MARK: - Layout and drawing

/// A list line's height, in points.
let gamerLineHeight = 26.0

/// The frame's measured parts, in points: placing the panel and painting it both ask here, so they agree.
struct GamerLayout: Equatable {
    var noteHeight: Double
    var newsHeight: Double
    /// The tick, Save choice, Tick all and Quit ticked under the list (W4b).
    var foot: GamerFit.Foot
    /// Lines shown at once, and in all.
    var shown: Int
    var total: Int
    /// The frame from its top edge to its bottom edge.
    var height: Double { 10 + noteHeight + 6 + Double(shown) * gamerLineHeight + 6 + newsHeight + foot.height + 10 }
    var scrolls: Bool { total > shown }
}

/// The usable height of the strip's screen in points, less the gap above the panel.
func gamerScreenPoints() -> Double {
    guard let strip else { return 800 }
    var monitor = MONITORINFO()
    monitor.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
    GetMonitorInfoW(MonitorFromWindow(strip, DWORD(MONITOR_DEFAULTTONEAREST)), &monitor)
    let dpi = Double(GetDpiForWindow(strip)) / 96
    return Double(monitor.rcWork.bottom - monitor.rcWork.top) / max(dpi, 1) - previewGap
}

/// - above: where the frame starts in the panel; under it come 10 points and the Optimize / Game mode row (48 with the
///   panel's padding). The list takes what the screen leaves (`PanelFit.listRoom`, the Mac's rule), never under
///   `PanelFit.listMinimum`, built only from what the list's own height does not move.
/// - scale: the preview's own (`previewScale`): measured in the letters it is drawn in (T264).
func gamerLayout(above: Double, scale k: Double) -> GamerLayout {
    let measure = GetDC(nil)
    defer { ReleaseDC(nil, measure) }
    let text = previewWidth - 2 * 12 - 20
    let note = wrappedHeight(measure, t(.gamerOnNote), font(11, FW_NORMAL, scale: k), width: text * k) / k
    let news = gamerNews.map { wrappedHeight(measure, $0, font(11, FW_SEMIBOLD, scale: k), width: text * k) / k + 6 } ?? 0
    let foot = gamerFoot(measure, width: text, scale: k)
    let total = gamerLines().count
    let below = 6 + news + foot.height + 10 + 10 + 48
    let room = PanelFit.listRoom(screen: gamerScreenPoints(), top: above + 10 + note + 6, below: below)
    let shown = min(total, max(1, Int(room / gamerLineHeight)))
    return GamerLayout(noteHeight: note, newsHeight: news, foot: foot, shown: shown, total: total)
}

/// Every program line ticked: Tick all reads Untick all.
func gamerAllTicked() -> Bool {
    let ids = Set(gamerLists.all.map(WinGamerPick.id))
    return !ids.isEmpty && ids.isSubset(of: gamerTicked)
}

/// Quit ticked's words; `widest`: its count's digits as wide as 8s, so the foot keeps its shape while the count changes.
func gamerQuitWords(widest: Bool = false) -> String {
    let words = tf(.gamerQuitTicked, ["count": numberText(gamerChosenCount())])
    return widest ? FontFit.widestDigits(words) : words
}

/// The foot measured in points (fonts at scale 1): the layout and the paint both take it from here.
func gamerFoot(_ measure: HDC?, width: Double, scale k: Double) -> GamerFit.Foot {
    let pause = t(.gamerPauseAll), quit = gamerQuitWords(widest: true)
    let normal = font(11, FW_NORMAL, scale: k), bold = font(11, FW_SEMIBOLD, scale: k)
    func wide(_ words: String, _ chosen: HFONT?) -> Double { textWidth(measure, words, chosen) / k }
    return GamerFit.foot(width: width, pauseWords: wide(pause, normal),
                         pauseWrapped: wrappedHeight(measure, pause, normal, width: (width - 20) * k) / k,
                         save: wide(t(.gamerSave), bold) + 20,
                         tickAll: wide(t(gamerAllTicked() ? .diskUntickAll : .diskTickAll), bold) + 20,
                         quit: { wide(quit, font($0, FW_SEMIBOLD, scale: k)) },
                         quitWrapped: wrappedHeight(measure, quit, bold, width: (width - 16) * k) / k)
}

/// Draws the frame from `top` (points) and adds its buttons; returns its height.
func paintGamerFrame(_ context: HDC?, _ canvas: GlassPixels, k: Double, top: Double, layout: GamerLayout,
                     targets: inout [(Box, PreviewTarget)]) -> Double {
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Box { Box(x: x * k, y: y * k, w: w * k, h: h * k) }
    func f(_ size: Int32, _ weight: Int32, _ face: String = Face.text) -> HFONT? { font(size, weight, face, scale: k) }
    let pad = 12.0, inner = previewWidth - 2 * pad
    let now = Date(), all = gamerLists.all
    let jobs = gamerJobSlots.take(gamerJobs, by: \.key, now: now), programs = gamerProgramSlots.take(all, by: WinGamerPick.id, now: now)
    (gamerShownJobs, gamerShownPrograms) = (jobs.rows, programs.rows)
    let frame = box(pad, top, inner, layout.height)
    canvas.fillRounded(frame, radius: 10 * k, Ink.amber, alpha: 0.10)
    canvas.strokeRounded(frame, radius: 10 * k, Ink.amber, alpha: 0.30, lineWidth: 1 * k)
    let x = pad + 10, w = inner - 20
    var y = top + 10
    drawWrapped(context, t(.gamerOnNote), f(11, FW_NORMAL), box(x, y, w, layout.noteHeight + 2), Ink.white, centred: false)
    y += layout.noteHeight + 6

    // The list, a whole line per scroll step; a scroll column on the right while it does not fit.
    let lines = gamerLines()
    gamerScroll = min(gamerScroll, max(0, lines.count - layout.shown))
    let rowW = layout.scrolls ? w - 22 : w
    for (n, line) in lines.dropFirst(gamerScroll).prefix(layout.shown).enumerated() {
        let rowY = y + Double(n) * gamerLineHeight
        switch line {
        case .heading(let title):
            drawTracked(context, capitals(title), f(9, FW_SEMIBOLD), x: x * k, y: (rowY + 8) * k, h: 14 * k, tracking: 1.5 * k, room: rowW * k, Ink.dim)
        case .noJobs:
            // Unread is not "no heavy jobs" (T170): a dash until Windows gave a process list.
            drawText(context, jobItems == nil ? "\u{2014}" : t(.gamerNoJobs), f(11, FW_NORMAL), box(x, rowY, rowW, gamerLineHeight), DT_LEFT | DT_VCENTER, Ink.dim)
        case .job(let index):
            let item = gamerJobs[index], place = jobs.places[item.key] ?? noPlace
            let paused = jobControl.isPaused(item.key)
            let stopWords = t(.stopEllipsis), pauseWords = t(paused ? .commonResume : .commonPause)
            func wide(_ words: String) -> Double { textWidth(context, words, f(11, FW_SEMIBOLD)) / k + 16 }
            // Words while they leave the name its room, judged on the wider of Pause and Resume so a press never
            // turns a line's words into icons; else media icons (W4b: Malayalam's words left the name -90 pt).
            let words = GamerFit.jobWords(pause: max(wide(t(.commonPause)), wide(t(.commonResume))), stop: wide(stopWords),
                                          row: rowW)
            let stopW = words ? wide(stopWords) : GamerFit.iconButton
            let pauseW = words ? wide(pauseWords) : GamerFit.iconButton
            let stop = box(x + rowW - stopW, rowY + 3, stopW, 20)
            let pause = box(x + rowW - stopW - 6 - pauseW, rowY + 3, pauseW, 20)
            drawText(context, item.name, f(11, FW_SEMIBOLD), box(x, rowY, rowW - stopW - pauseW - 12, gamerLineHeight),
                     DT_LEFT | DT_VCENTER | DT_END_ELLIPSIS, Ink.white, mayCut: true)
            let icon = f(10, FW_NORMAL, Face.icons)
            canvas.fillRounded(pause, radius: 10 * k, paused ? Ink.cyan : Ink.white, alpha: paused ? 0.20 : 0.08)
            drawText(context, words ? pauseWords : paused ? "\u{E768}" : "\u{E769}", words ? f(11, FW_SEMIBOLD) : icon,
                     pause, DT_CENTER | DT_VCENTER, paused ? Ink.cyan : Ink.white)
            canvas.fillRounded(stop, radius: 10 * k, Ink.red, alpha: 0.22)
            drawText(context, words ? stopWords : "\u{E71A}", words ? f(11, FW_SEMIBOLD) : icon, stop, DT_CENTER | DT_VCENTER,
                     Ink.red)
            targets.append((pause, .gamerJobPause(place)))
            targets.append((stop, .gamerJobStop(place)))
        case .program(let index):
            let program = all[index], place = programs.places[WinGamerPick.id(program)] ?? noPlace
            let on = gamerTicked.contains(WinGamerPick.id(program))
            let size = Format.bytes(program.bytes)
            canvas.dot(cx: (x + 7) * k, cy: (rowY + gamerLineHeight / 2) * k, radius: 6 * k, on ? Ink.cyan : Ink.dim,
                       stroke: on ? nil : 1.2 * k)
            drawText(context, size, f(11, FW_SEMIBOLD, "Consolas"), box(x, rowY, rowW, gamerLineHeight), DT_RIGHT | DT_VCENTER, Ink.white)
            let sizeW = textWidth(context, size, f(11, FW_SEMIBOLD, "Consolas")) / k
            drawText(context, program.label, f(11, FW_NORMAL), box(x + 20, rowY, rowW - 20 - sizeW - 8, gamerLineHeight),
                     DT_LEFT | DT_VCENTER | DT_END_ELLIPSIS, Ink.white, mayCut: true)
            targets.append((box(x, rowY, rowW, gamerLineHeight), .gamerTick(place)))
        }
    }
    if layout.scrolls {
        let column = x + w - 16, listH = Double(layout.shown) * gamerLineHeight
        let up = box(column, y, 16, 18), down = box(column, y + listH - 18, 16, 18)
        drawText(context, "\u{E70E}", f(10, FW_NORMAL, Face.icons), up, DT_CENTER | DT_VCENTER, gamerScroll > 0 ? Ink.white : Ink.dim)
        drawText(context, "\u{E70D}", f(10, FW_NORMAL, Face.icons), down, DT_CENTER | DT_VCENTER,
                 gamerScroll + layout.shown < layout.total ? Ink.white : Ink.dim)
        // The thumb: where the shown lines sit among all of them.
        let track = listH - 40, thumbH = max(12, track * Double(layout.shown) / Double(layout.total))
        let thumbY = y + 20 + (track - thumbH) * Double(gamerScroll) / Double(max(1, layout.total - layout.shown))
        canvas.fillRounded(box(column + 6, thumbY, 4, thumbH), radius: 2 * k, Ink.white, alpha: 0.35)
        targets.append((up, .gamerScrollUp))
        targets.append((down, .gamerScrollDown))
    }
    y += Double(layout.shown) * gamerLineHeight + 6

    // Fixed under the list: the last answer, the pause tick and Save choice, Tick all and Quit ticked.
    if let news = gamerNews {
        drawWrapped(context, news, f(11, FW_SEMIBOLD), box(x, y, w, layout.newsHeight), Ink.dim, centred: false)
        y += layout.newsHeight
    }
    // The foot, as `gamerFoot` measured it (W4b): Save choice under the tick's sentence, and Quit ticked under Tick all,
    // when a language's words do not fit beside each other.
    let foot = layout.foot
    let saveWords = t(.gamerSave)
    let saveW = textWidth(context, saveWords, f(11, FW_SEMIBOLD)) / k + 20
    let save = foot.saveBelow ? box(x + w - saveW, y + foot.tickHeight + 4, saveW, 24) : box(x + w - saveW, y + 1, saveW, 24)
    let tick = box(x, y, foot.saveBelow ? w : w - saveW - 8, foot.tickHeight)
    let tickBox = box(x, y + 6, 14, 14)
    if gamerPauseTicked {
        canvas.fillRounded(tickBox, radius: 3 * k, Ink.cyan, alpha: 0.9)
        drawText(context, "\u{E73E}", f(10, FW_NORMAL, Face.icons), tickBox, DT_CENTER | DT_VCENTER, 0x000000)
    } else {
        canvas.strokeRounded(tickBox, radius: 3 * k, Ink.white, alpha: 0.5, lineWidth: 1.2 * k)
    }
    if foot.saveBelow {
        drawWrapped(context, t(.gamerPauseAll), f(11, FW_NORMAL), box(x + 20, y, w - 20, foot.tickHeight), Ink.white)
    } else {
        drawText(context, t(.gamerPauseAll), f(11, FW_NORMAL), box(x + 20, y, w - saveW - 28, 26),
                 DT_LEFT | DT_VCENTER | DT_END_ELLIPSIS, Ink.white)
    }
    canvas.fillRounded(save, radius: 12 * k, Ink.white, alpha: 0.08)
    drawText(context, saveWords, f(11, FW_SEMIBOLD), save, DT_CENTER | DT_VCENTER, Ink.white)
    targets.append((tick, .gamerPauseAll))
    targets.append((save, .gamerSave))
    y += foot.tickRow + 6

    let ids = Set(all.map(WinGamerPick.id))
    let count = gamerChosenCount()
    let tickAllWords = t(gamerAllTicked() ? .diskUntickAll : .diskTickAll)
    let tickAllW = textWidth(context, tickAllWords, f(11, FW_SEMIBOLD)) / k + 20
    let tickAll = box(x, y, tickAllW, 28)
    canvas.fillRounded(tickAll, radius: 12 * k, Ink.white, alpha: ids.isEmpty ? 0.03 : 0.08)
    drawText(context, tickAllWords, f(11, FW_SEMIBOLD), tickAll, DT_CENTER | DT_VCENTER, ids.isEmpty ? Ink.dim : Ink.white)
    let quit = foot.buttonsStacked ? box(x, y + 28 + 6, w, foot.quitHeight) : box(x + tickAllW + 6, y, w - tickAllW - 6, 28)
    canvas.fillRounded(quit, radius: 12 * k, Ink.red, alpha: count == 0 ? 0.25 : 0.85)
    if let size = foot.quitSize {
        drawText(context, gamerQuitWords(), f(size, FW_SEMIBOLD), quit, DT_CENTER | DT_VCENTER | DT_END_ELLIPSIS, Ink.white)
    } else {
        drawWrapped(context, gamerQuitWords(), f(11, FW_SEMIBOLD), box(quit.x / k + 8, quit.y / k, quit.w / k - 16, quit.h / k),
                    Ink.white, align: DT_CENTER)
    }
    if !ids.isEmpty { targets.append((tickAll, .gamerTickAll)) }
    if count > 0 { targets.append((quit, .gamerQuit)) }
    return layout.height
}
