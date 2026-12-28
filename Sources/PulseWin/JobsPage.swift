// My jobs, the Mac's JobsView on Windows (T51; owner 2026-11-28: all four parts in order - this page shows all four). One card for each chat (T229, owner
// 2026-12-23; ChatCards.swift): the renders and commands it runs and its jobs that wait at the gate (`steinra run`, MCP's run_job; GateKeeper.swift), each with
// its buttons; then what no chat started, the Claude app among it. A render, a command and a waiting job have an Order button (T299) that gives it a place in his run
// order, which has a card (the Mac's `OrderCard`): one behind another stands still until that one has ended, ↑ ↓ change places, ✕ takes a job out. A job with a
// window is asked to close first and offered Force Quit… after 10 s, as the Mac's Stop is; a job without one cannot be asked (measured: Ctrl+C does not reach a
// Git Bash background job), so its Stop… says so and ends it after a second confirmation - the owner's rule that forcing takes two (2026-11-12). What the
// buttons do lives in JobsControl.swift; read on the window's 5 s walk while the page shows, and on the strip's 2 s timer while the order or the conductor works.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The order card's entries as last drawn, each with a place of its own as every row with buttons (`RowSlots`): the gate's look and a process read change the
/// list between a paint and a click, and an index read against the new list moved the next one (T166).
nonisolated(unsafe) var drawnOrderKeys: [Int: JobKey] = [:]
nonisolated(unsafe) private var orderSlots = RowSlots<JobKey>(capacity: Int(MainIDBand.orderEntry.layout.capacity))

/// T102, the Mac's 62b8eae: this launch draws My jobs from `DemoJobs`' made-up rows (`--demo-jobs`, for the launch
/// pictures); the gate, the order and the conductor keep working on the real PC, and their messages are not drawn.
let demoJobsShown = DemoJobs.isOn(CommandLine.arguments)

/// The Mac's `SymbolButton` (the order's ↑ ↓ ✕): a 26 pt square with a Segoe Fluent Icons glyph; returns its box.
/// A disabled one (↑ on the first entry, ↓ on the last) is drawn faint and keeps its place, so the columns line up as
/// the Mac's do; it is not reachable.
func symbolButton(_ p: Painter, _ glyph: String, right: Double, y: Double, enabled: Bool = true, draw: Bool) -> Box {
    let b = p.box(right - 26, y, 26, 26)
    if draw {
        p.canvas.fillRounded(b, radius: min(b.w, b.h) / 2, Ink.white, alpha: enabled ? 0.08 : 0.03)
        drawText(p.context, glyph, p.f(10, FW_NORMAL, Face.icons), b, DT_CENTER | DT_VCENTER, enabled ? Ink.white : 0x5A_5A5A)
    }
    return b
}

// MARK: - The page

func drawJobs(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    p.pageTitle(RailPage.jobs.title, p.box(pad, y, inner, 34))
    y += 38
    y += p.wrapped(t(.jobsSubtitleWindows), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 18

    let demo = demoJobsShown, sample = jobsSample, now = Date()
    let (cards, times) = demo ? DemoJobs.page(now: now) : sample.map { ($0.cards, $0.times) } ?? readCards(now: now)
    let made = demo || sample != nil, isRead = made || jobItems != nil
    let numbers = JobTileWords(cards, times: times, jobsRead: isRead, gateRead: made || gateState != nil)
    func tile(_ value: String?, _ label: StringKey, _ colour: UInt32, isNone: Bool) -> (String, String, UInt32) {
        (value ?? "\u{2014}", t(label), value == nil || isNone ? Graphite.dim : colour)
    }
    y += p.tiles([tile(numbers.running, .jobsTileRunning, Graphite.accent, isNone: cards.running == 0), tile(numbers.waiting, .orderWaiting, Ink.amber, isNone: cards.waiting == 0),
                  tile(numbers.paused, .workPaused, Ink.red, isNone: cards.paused == 0), tile(numbers.free, .jobsPCFreeInWindows, Graphite.accent, isNone: false)],
                 x: pad, y: y, w: inner, parts: &parts) + 18

    if !demo, let fillingWords { y = drawFillingBand(p, fillingWords, x: pad, y: y, w: inner, parts: &parts) }
    let first = demo ? nil : sample.map(\.first) ?? shownFirst
    if let first { y = drawFirstBand(p, first, x: pad, y: y, w: inner, parts: &parts) }
    if !demo, let news = shownJobNews {
        let h = max(48, wrappedHeight(p.context, news, p.f(12, FW_NORMAL), width: (inner - 28) * p.k) / p.k + 24)
        p.card(p.box(pad, y, inner, h), corner: Graphite.note)
        drawWrapped(p.context, news, p.f(12, FW_NORMAL), p.box(pad + 14, y, inner - 28, h), Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { news })
        y += h + 18
    }
    if !demo, jobControl.order.isOn { y = drawOrderCard(p, x: pad, y: y, w: inner, parts: &parts) + 18 }

    let orders = RowOrders(cards), places = placeRows(cards, orders: orders, now: now)
    y = drawChatCards(p, cards, times: times, places: places, orders: orders, x: pad, y: y, w: inner, now: now, parts: &parts)
    // Nothing is known before the first read: never "Nothing is running".
    if !isRead {
        y += p.state(t(.runningReading), x: pad, y: y, w: inner) + 18
    } else if !cards.hasWork {
        y += p.state(t(.jobsNothingRunning), x: pad, y: y, w: inner) + 18
    }
    y = drawIdleChats(p, cards, isFirst: first != nil, places: places, x: pad, y: y, w: inner, parts: &parts)
    y = drawConductorSwitch(p, x: pad, y: y, w: inner, parts: &parts)
    return (y + pad, parts)
}

/// The page's cards from what was last read, all of it on this thread. heavy-run is the Mac's.
private func readCards(now: Date) -> (JobCards, JobTimes) {
    let granted = gateState?.running ?? []
    let cards = JobCards(work: jobItems ?? [], states: jobStates, waiting: shownGateWaiting, granted: granted, renders: jobRenders, runs: jobRenderRuns, owners: jobOwners, agents: jobAgents, projects: jobProjects,
                         first: shownFirst, now: now, isPaused: { jobControl.isPaused($0) }, isQueued: { jobControl.isQueued($0) }, isStopping: { jobsAsked[$0] != nil },
                         waitsFor: { jobControl.waitsFor($0) }, stoodLong: { jobControl.hasStoodLong($0, now: now) }, places: jobControl.linePlaces, inOrder: jobControl.order.entries.count)
    // An unread ledger knows no earlier runs, so no job has an end yet: "not known", never a guess.
    let times = JobTimes(past: gateBook.past ?? PastRuns(), granted: granted, gateWorked: { gateBook.worked($0) }, pausedFor: { jobControl.pausedSeconds($0) }, now: now)
    return (cards, times)
}

/// `text`, or as much of its start as fits before an ellipsis.
func shortened(_ text: String, fits: (String) -> Bool) -> String {
    guard !fits(text) else { return text }
    var low = 1, high = max(1, text.count - 1)
    while low < high {
        let mid = (low + high + 1) / 2
        if fits(text.prefix(mid) + "\u{2026}") { low = mid } else { high = mid - 1 }
    }
    return text.prefix(low) + "\u{2026}"
}

/// Whom an entry of the order waits for (T299); at the gate, what its row says; else why the first waiting one has no room.
private func orderReason(_ e: RunOrder.Entry, _ order: RunOrder) -> String? {
    if let job = order.waitsFor[e.key] { return tf(.orderAfter, ["job": job]) }
    if let request = e.request { return shownGateWaiting.first { $0.id == request }.flatMap { GateWords.reason($0.wait) } }
    return e.key == order.entries.first { $0.request == nil && !order.isRunning($0.key) }?.key ? GateWords.reason(order.waitReason) : nil
}

/// The Mac's `OrderCard`: the order's title and Resume all and clear, each entry with its place, running or waiting and
/// why, ↑ ↓ ✕, what a place means and the join note.
func drawOrderCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let order = jobControl.order, entries = order.entries, rowH = 34.0
    let places = orderSlots.take(entries.map(\.key), now: Date())
    drawnOrderKeys = Dictionary(places.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    let note = sentencesText([t(.orderHelp), tf(.orderJoinNote, ["time": Format.duration(RunOrder.joinDelay), "app": ThisApp.name])])
    let noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: (w - 28) * p.k) / p.k
    // The title beside Resume all, 17 pt from the top and 13 above the first entry; wrapped, it pushes them down.
    let titleRoom = w - 28 - (p.width(t(.orderResumeAll), 12, FW_SEMIBOLD) + 28) - 12
    let head = 17 + p.eyebrowHeight(t(.orderTitleShort), room: titleRoom) + 13
    // Why one waits: beside its name in a third of the row, else under it (T218, as on the gate's rows).
    let besideRoom = (w - 14 - 3 * 32 - p.width(t(.orderWaiting), 11, FW_SEMIBOLD) - 26) / 3
    let reasons = entries.map { e in order.isRunning(e.key) ? nil : orderReason(e, order) }
    let underH = reasons.map { why in
        why.map { p.width($0, 12, FW_NORMAL) + 4 <= besideRoom ? 0 : wrappedHeight(p.context, $0, p.f(12, FW_NORMAL), width: (w - 54) * p.k) / p.k + 4 } ?? 0
    }
    let h = head + Double(entries.count) * rowH + underH.reduce(0, +) + 6 + noteH + 14
    let shows = p.isVisible(p.box(x, y, w, h))
    if shows { p.card(p.box(x, y, w, h)) }
    let resume = p.pill(t(.orderResumeAll), x: x + w - 14, y: y + 10, fromRight: true, kind: .plain, draw: shows)
    parts.append(Drawn(box: resume, target: .orderResumeAll) { t(.orderResumeAll) + ". " + tf(.orderResumeAllHelp, ["app": ThisApp.name]) })
    if shows { p.eyebrow(t(.orderTitleShort), x: x + 14, y: y + 17, room: titleRoom) }
    var rowY = y + head
    for (i, e) in entries.enumerated() {
        // As its row says it now: the entry keeps the words it joined with, and a chat may have a new name since.
        let shown = jobItems?.first { $0.key == e.key }.map { factLine([$0.name, $0.tag.isEmpty ? nil : $0.tag]) } ?? e.name
        let runs = order.isRunning(e.key), place = places[e.key] ?? noPlace
        let visible = p.isVisible(p.box(x, rowY, w, rowH))
        var right = x + w - 14
        let buttonY = rowY + (rowH - 26) / 2
        // ↑ is reachable on all but the first and ↓ on all but the last: a part that would do nothing is not offered.
        let out = symbolButton(p, "\u{E711}", right: right, y: buttonY, draw: visible)
        parts.append(Drawn(box: out, target: .orderOut(place)) { tf(.orderTakeOut, ["job": shown]) })
        right = out.x / p.k - p.originX - 6
        let canDown = i < entries.count - 1, canUp = i > 0
        let down = symbolButton(p, "\u{E70D}", right: right, y: buttonY, enabled: canDown, draw: visible)
        if canDown { parts.append(Drawn(box: down, target: .orderDown(place)) { tf(.orderMoveDown, ["job": shown]) }) }
        right = down.x / p.k - p.originX - 6
        let up = symbolButton(p, "\u{E70E}", right: right, y: buttonY, enabled: canUp, draw: visible)
        if canUp { parts.append(Drawn(box: up, target: .orderUp(place)) { tf(.orderMoveUp, ["job": shown]) }) }
        right = up.x / p.k - p.originX - 6
        let state = t(runs ? .orderRunning : .orderWaiting), why = reasons[i], beside = underH[i] == 0
        if let why, beside {
            let whyW = p.width(why, 12, FW_NORMAL) + 4
            if visible { p.text(why, p.box(right - whyW, rowY, whyW, rowH), 12, FW_NORMAL, Graphite.dim) }
            right -= whyW + 8
        }
        right = chip(p, state, right: right, y: rowY + (rowH - 22) / 2, runs ? Graphite.accent : Ink.amber, draw: visible) - 8
        if visible {
            p.text(numberText(i + 1), p.box(x + 14, rowY, 20, rowH), 13, FW_BOLD, i == 0 ? Graphite.accent : Graphite.dim)
            p.text(shown, p.box(x + 40, rowY, right - x - 40, rowH), 13, i == 0 ? FW_SEMIBOLD : FW_NORMAL, Ink.white)
        }
        let said = [numberText(i + 1), shown, state, why].compactMap { $0 }.joined(separator: ", ")
        parts.append(Drawn(box: p.box(x, rowY, right - x, rowH), target: .orderEntry(place)) { said })
        rowY += rowH
        if let why, !beside {
            if shows { p.wrapped(why, x: x + 40, y: rowY - 4, w: w - 54, 12, FW_NORMAL, Graphite.dim) }
            rowY += underH[i]
        }
    }
    if shows { p.wrapped(note, x: x + 14, y: rowY + 6, w: w - 28, 11, FW_NORMAL, Graphite.dim) }
    return y + h
}

/// The Mac's Settings switch "Ease off jobs when memory is red or the SoC is hot" with its note: a tick the whole card
/// presses. Windows' sentences name this PC, whose hottest sensor `Heat`'s lines read (T116).
func drawConductorSwitch(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let note = sentencesText([tf(.settingsConductorNoteWindows, ["app": ThisApp.name]),
                              tf(.settingsConductorHeatNoteWindows, ["hot": Format.celsius(Heat.hotAt),
                                                                     "cool": Format.celsius(Heat.coolBelow)])])
    return drawSwitchCard(p, x: x, y: y, w: w, on: conductorOn, title: t(.settingsConductorHeatWindows), note: note,
                          target: .conductorSwitch, parts: &parts)
}

/// A card with a tick, a sentence and what it means under it; the whole card is the button.
func drawSwitchCard(_ p: Painter, x: Double, y: Double, w: Double, on: Bool, title: String, note: String, target: MainTarget,
                    parts: inout [Drawn]) -> Double {
    let noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: (w - 60) * p.k) / p.k
    // The sentence wraps too: Tamil's is 759 pt in 580 at 820 (T185).
    let titleH = max(20, wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: (w - 60) * p.k) / p.k)
    let h = 14 + titleH + 4 + noteH + 14
    let b = p.box(x, y, w, h)
    if p.isVisible(b) {
        p.card(b, corner: Graphite.row)
        let tick = p.box(x + 14, y + 15, 18, 18)
        if on {
            p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
            drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
        } else {
            p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
        }
        drawWrapped(p.context, title, p.f(13, FW_SEMIBOLD), p.box(x + 46, y + 14, w - 60, titleH), Ink.white)
        p.wrapped(note, x: x + 46, y: y + 14 + titleH + 4, w: w - 60, 11, FW_NORMAL, Graphite.dim)
    }
    parts.append(Drawn(box: b, target: target) {
        [title, t(on ? .commonSelected : .commonNotSelected), note].joined(separator: ", ")
    })
    return y + h
}
