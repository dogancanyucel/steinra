// My jobs, the Mac's JobsView on Windows (T51; owner 2026-11-28: all four parts in order - this page shows all four):
// the renders, commands, Claude Code sessions and the Claude app running now, by kind, each with Pause / Resume and
// Stop…; renders and commands also with Start an order / Add to order, and the order's card (the Mac's `OrderCard`):
// #1 runs, the others run while the laptop has room and wait paused when it has none, ↑ ↓ change places, ✕ takes a job
// out. A job with a window is asked to close first and offered Force Quit… after 10 s, as the Mac's Stop is; a job
// without one cannot be asked (measured: Ctrl+C does not reach a Git Bash background job), so its Stop… says so and
// ends it after a second confirmation - the owner's rule that forcing takes two (2026-11-12). What the buttons do lives
// in JobsControl.swift; read on the window's 5 s walk while the page shows, and on the strip's 2 s timer while the
// order or the conductor works. Agents' jobs that asked the gate (`steinra run`, MCP's run_job) wait in their own
// section with Cancel until the laptop has room (GateKeeper.swift), then run as rows named as the agent named them.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The rows as last drawn: a button acts on the row it was drawn on.
nonisolated(unsafe) var drawnJobs: [WorkItem] = []

/// T102, the Mac's 62b8eae: this launch draws My jobs from `DemoJobs`' made-up rows (`--demo-jobs`, for the launch
/// pictures); the gate, the order and the conductor keep working on the real PC, and their messages are not drawn.
let demoJobsShown = DemoJobs.isOn(CommandLine.arguments)

/// The Mac's section titles (`WorkSection.title`).
func jobSectionTitle(_ kind: WorkItem.Kind, count: Int) -> String {
    switch kind {
    case .render: t(.workRendering)
    case .command: t(.workCommands)
    case .claudeSession: tf(.workSessions, ["count": numberText(count)])
    case .claudeApp: t(.workClaudeApp)
    }
}

/// The Mac's `SymbolButton` (the order's ↑ ↓ ✕): a 26 pt square with a Segoe Fluent Icons glyph; returns its box.
/// A disabled one (↑ on the first entry, ↓ on the last) is drawn faint and keeps its place, so the columns line up as
/// the Mac's do; it is not reachable.
func symbolButton(_ p: Painter, _ glyph: String, right: Double, y: Double, enabled: Bool = true, draw: Bool) -> Box {
    let b = p.box(right - 26, y, 26, 26)
    if draw {
        p.canvas.fillCut(b, cut: Rog.smallCut * p.k, Ink.white) { _ in enabled ? 0.08 : 0.03 }
        drawText(p.context, glyph, p.f(10, FW_NORMAL, Face.icons), b, DT_CENTER | DT_VCENTER, enabled ? Ink.white : 0x5A_5A5A)
    }
    return b
}

// MARK: - The page

func drawJobs(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad, dash = "\u{2014}"
    var y = pad
    p.pageTitle(RailPage.jobs.title, p.box(pad, y, inner, 34))
    y += 38 + Painter.titleSlash
    y += p.wrapped(t(.jobsSubtitleWindows), x: pad, y: y, w: inner, 12, FW_NORMAL, Ink.dim) + 18

    // The Mac's tiles: the heavy job (a job the gate started for an agent; heavy-run's lock is the Mac's wrapper), jobs
    // running, renders, paused.
    let demo = demoJobsShown, now = Date()
    let read = demo ? DemoJobs.work(now: now) : jobItems
    let items = read ?? []
    let control = jobControl
    let work = items.filter { $0.kind == .render || $0.kind == .command }
    let counts = read.map { _ in
        (work.filter { !control.isPaused($0.key) }.count, items.filter { $0.kind == .render }.count,
         items.filter { control.isPaused($0.key) }.count)
    }
    let heavy = demo ? DemoJobs.gateRunning(now: now).first?.name : gateState?.running.first?.name
    let tiles: [(String, String, UInt32)] = [
        (heavy ?? t(.jobsNone), t(.jobsTileHeavy), heavy == nil ? Ink.dim : Ink.amber),
        (counts.map { numberText($0.0) } ?? dash, t(.jobsTileRunning), (counts?.0 ?? 0) == 0 ? Ink.dim : Rog.charge),
        (counts.map { numberText($0.1) } ?? dash, t(.jobsTileRenders), (counts?.1 ?? 0) == 0 ? Ink.dim : Ink.violet),
        (counts.map { numberText($0.2) } ?? dash, t(.workPaused), (counts?.2 ?? 0) == 0 ? Ink.dim : Ink.red),
    ]
    let tileGap = 12.0, tileWidth = (inner - Double(tiles.count - 1) * tileGap) / Double(tiles.count), tileHeight = 74.0
    for (index, tile) in tiles.enumerated() {
        let x = pad + Double(index) * (tileWidth + tileGap)
        let b = p.box(x, y, tileWidth, tileHeight)
        p.card(b)
        p.text(tile.0, p.box(x + 14, y + 12, tileWidth - 28, 28), 22, FW_BOLD, tile.2)
        p.eyebrow(tile.1, x: x + 14, y: y + 46)
        parts.append(Drawn(box: b, target: .card(index)) { labelledText(tile.1, tile.0) })
    }
    y += tileHeight + 18

    if !demo, let news = jobNews {
        let h = max(48, wrappedHeight(p.context, news, p.f(12, FW_NORMAL), width: (inner - 28) * p.k) / p.k + 24)
        p.card(p.box(pad, y, inner, h))
        drawWrapped(p.context, news, p.f(12, FW_NORMAL), p.box(pad + 14, y, inner - 28, h), Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { news })
        y += h + 18
    }

    if !demo, control.order.isOn { y = drawOrderCard(p, x: pad, y: y, w: inner, parts: &parts) + 18 }
    y = drawGateWaiting(p, x: pad, y: y, w: inner, parts: &parts)

    drawnJobs = items
    if read == nil {
        p.text(t(.runningReading), p.box(pad, y, inner, 20), 12, FW_NORMAL, Ink.dim)
        y += 30
    } else if items.isEmpty {
        p.text(t(.jobsNothingRunning), p.box(pad, y, inner, 20), 12, FW_NORMAL, Ink.dim)
        y += 30
    }
    var lastKind: WorkItem.Kind?
    for (index, item) in items.enumerated() {
        if item.kind != lastKind {
            if lastKind != nil { y += 10 }
            lastKind = item.kind
            p.eyebrow(jobSectionTitle(item.kind, count: items.filter { $0.kind == item.kind }.count), x: pad, y: y)
            y += 14 + 10
        }
        y = drawJobRow(p, item, index: index, x: pad, y: y, w: inner, now: now, parts: &parts) + 8
    }
    y = drawConductorSwitch(p, x: pad, y: y + 10, w: inner, parts: &parts)
    return (y + pad, parts)
}

/// The Mac's gate section (T27): agents' jobs that asked and wait for the GPU or memory - they hold nothing yet. Each
/// has its reason, its place and Cancel, which needs no confirmation: a waiting job has run nothing, and its agent is
/// told the owner cancelled it (DECISIONS 2026-11-17).
func drawGateWaiting(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let waiting = demoJobsShown ? DemoJobs.waiting() : shownGateWaiting
    guard !waiting.isEmpty else { return y }
    var y = y
    p.eyebrow(tf(.gateWaiting, ["count": numberText(waiting.count)]), x: x, y: y)
    y += 24
    let h = 46.0
    for (place, job) in waiting.enumerated() {
        let shows = p.isVisible(p.box(x, y, w, h))
        if shows { p.card(p.box(x, y, w, h)) }
        var right = x + w - 12
        let cancel = p.pill(t(.commonCancel), x: right, y: y + 9, fromRight: true, kind: .destructive, draw: shows)
        parts.append(Drawn(box: cancel, target: .gateCancel(place)) { t(.commonCancel) + ", " + job.name })
        right = cancel.x / p.k - p.originX - 8
        // Places counted on the rows shown: after a Cancel the next row is #1 at once, not at the next look.
        let placeText = tf(.orderPlace, ["place": numberText(place + 1)])
        right = chip(p, placeText, right: right, y: y + 12, Ink.dim, draw: shows) - 8
        let why = GateWords.reason(job.wait)
        if let why {
            let whyW = min(p.width(why, 12, FW_NORMAL) + 4, (right - x) / 2)
            if shows { p.text(why, p.box(right - whyW, y, whyW, h), 12, FW_NORMAL, Ink.dim) }
            right -= whyW + 8
        }
        if shows {
            drawText(p.context, "\u{E823}", p.f(14, FW_NORMAL, Face.icons), p.box(x + 12, y, 24, h), DT_CENTER | DT_VCENTER, Ink.amber)
            p.text(job.name, p.box(x + 44, y, right - x - 44, h), 13, FW_SEMIBOLD, Ink.white)
        }
        let said = [job.name, why, placeText].compactMap { $0 }.joined(separator: ", ")
        parts.append(Drawn(box: p.box(x, y, right - x, h), target: .gateRow(place)) { said })
        y += h + 8
    }
    return y + 10
}

/// One job: name and facts on the left; from the right Stop… (or Force Quit…), then the order's buttons or Pause /
/// Resume and Start an order / Add to order, then its chips (paused, place in the order, slowed) - the Mac's
/// `JobControls` in its order.
func drawJobRow(_ p: Painter, _ item: WorkItem, index: Int, x: Double, y: Double, w: Double, now: Date,
                parts: inout [Drawn]) -> Double {
    let control = jobControl, key = item.key, h = 54.0
    let shows = p.isVisible(p.box(x, y, w, h))
    if shows { p.card(p.box(x, y, w, h)) }
    var right = x + w - 12
    let buttonY = y + 13, chipY = y + 16
    func next(_ b: Box) { right = b.x / p.k - p.originX - 8 }
    var chips: [String] = []

    let offersForce = jobAsked.map { $0.key == key && now.timeIntervalSince($0.at) >= jobForceAfter } ?? false
    let stopTitle = offersForce ? t(.forceQuitEllipsis) : t(.stopEllipsis)
    let stop = p.pill(stopTitle, x: right, y: buttonY, fromRight: true, kind: .destructive, draw: shows)
    parts.append(Drawn(box: stop, target: offersForce ? .jobForce(index) : .jobStop(index)) { stopTitle + ", " + item.name })
    next(stop)

    let paused = control.isPaused(key)
    if let joins = control.order.joinsAt(key) {
        // Arrived while the order is on: it joins the end by itself unless the owner adds it or leaves it running.
        let leave = p.pill(t(.orderLeaveRunning), x: right, y: buttonY, fromRight: true, kind: .plain, draw: shows)
        parts.append(Drawn(box: leave, target: .jobLeave(index)) { t(.orderLeaveRunning) + ", " + item.name })
        next(leave)
        let add = p.pill(t(.orderAddNow), x: right, y: buttonY, fromRight: true, kind: .prominent, draw: shows)
        parts.append(Drawn(box: add, target: .jobAdd(index)) { t(.orderAddNow) + ", " + item.name })
        next(add)
        let inTime = tf(.orderJoinsIn, ["time": Format.shortDuration(max(0, joins.timeIntervalSince(now).rounded(.up)))])
        right = chip(p, inTime, right: right, y: chipY, Ink.amber, draw: shows) - 8
        chips.append(inTime)
    } else {
        if item.joinsOrder, control.order.position(of: key) == nil {
            let title = t(control.order.isOn ? .orderAdd : .orderStart)
            let add = p.pill(title, x: right, y: buttonY, fromRight: true, kind: .plain, draw: shows)
            parts.append(Drawn(box: add, target: .jobAdd(index)) { title + ", " + item.name })
            next(add)
        }
        let pauseTitle = paused ? t(.commonResume) : t(.commonPause)
        let pause = p.pill(pauseTitle, x: right, y: buttonY, fromRight: true, kind: paused ? .prominent : .plain, draw: shows)
        parts.append(Drawn(box: pause, target: .jobPause(index)) { pauseTitle + ", " + item.name })
        next(pause)
    }
    if let place = control.order.position(of: key) {
        let (words, colour) = place > 0 && control.order.isRunning(key) ? (t(.orderRunning), Rog.charge)
            : place == 0 ? (t(.orderFirst), Rog.charge) : (tf(.orderPlace, ["place": numberText(place + 1)]), Ink.amber)
        right = chip(p, words, right: right, y: chipY, colour, draw: shows) - 8
        chips.append(words)
    }
    if control.isSlowed(key) {
        right = chip(p, t(.workSlowed), right: right, y: chipY, Ink.amber, draw: shows) - 8
        chips.append(t(.workSlowed))
    }
    if paused {
        right = chip(p, t(.workPaused), right: right, y: chipY, Ink.red, draw: shows) - 8
        chips.append(t(.workPaused))
    }

    let detail = item.kind == .claudeApp ? t(.workClaudeAppDetail) : item.detail
    let cpu = item.cpuPercent.map { tf(.workCPU, ["percent": Format.percent($0)]) } ?? t(.workCPUWaiting)
    let facts = [detail, cpu, Format.bytes(item.bytes)].filter { !$0.isEmpty }.joined(separator: " · ")
    let textW = right - x - 14
    if shows {
        p.text(item.name, p.box(x + 14, y + 8, textW, 20), 13, FW_SEMIBOLD, paused ? Ink.dim : Ink.white)
        p.text(facts, p.box(x + 14, y + 28, textW, 16), 11, FW_NORMAL, Ink.dim)
    }
    let said = ([item.name, facts] + chips).joined(separator: ", ")
    parts.append(Drawn(box: p.box(x, y, right - x, h), target: .jobRow(index)) { said })
    return y + h
}

/// The Mac's `OrderCard`: the order's title and Resume all and clear, each entry with its place, running or waiting
/// (the first waiting one says why), ↑ ↓ ✕, and the join note.
func drawOrderCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let order = jobControl.order, entries = order.entries, rowH = 34.0
    let note = tf(.orderJoinNote, ["time": Format.duration(RunOrder.joinDelay), "app": ThisApp.name])
    let noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: (w - 28) * p.k) / p.k
    let h = 44 + Double(entries.count) * rowH + 6 + noteH + 14
    let shows = p.isVisible(p.box(x, y, w, h))
    if shows { p.card(p.box(x, y, w, h)) }
    let resume = p.pill(t(.orderResumeAll), x: x + w - 14, y: y + 10, fromRight: true, kind: .plain, draw: shows)
    parts.append(Drawn(box: resume, target: .orderResumeAll) { t(.orderResumeAll) + ". " + tf(.orderResumeAllHelp, ["app": ThisApp.name]) })
    if shows { p.eyebrow(t(.orderTitleWindows), x: x + 14, y: y + 17) }
    let firstWaiting = entries.first { !order.isRunning($0.key) }?.key
    var rowY = y + 44
    for (i, e) in entries.enumerated() {
        let runs = order.isRunning(e.key)
        let visible = p.isVisible(p.box(x, rowY, w, rowH))
        var right = x + w - 14
        let buttonY = rowY + (rowH - 26) / 2
        // ↑ is reachable on all but the first and ↓ on all but the last: a part that would do nothing is not offered.
        let out = symbolButton(p, "\u{E711}", right: right, y: buttonY, draw: visible)
        parts.append(Drawn(box: out, target: .orderOut(i)) { tf(.orderTakeOut, ["job": e.name]) })
        right = out.x / p.k - p.originX - 6
        let canDown = i < entries.count - 1, canUp = i > 0
        let down = symbolButton(p, "\u{E70D}", right: right, y: buttonY, enabled: canDown, draw: visible)
        if canDown { parts.append(Drawn(box: down, target: .orderDown(i)) { tf(.orderMoveDown, ["job": e.name]) }) }
        right = down.x / p.k - p.originX - 6
        let up = symbolButton(p, "\u{E70E}", right: right, y: buttonY, enabled: canUp, draw: visible)
        if canUp { parts.append(Drawn(box: up, target: .orderUp(i)) { tf(.orderMoveUp, ["job": e.name]) }) }
        right = up.x / p.k - p.originX - 6
        let state = t(runs ? .orderRunning : .orderWaiting)
        let why = !runs && e.key == firstWaiting ? GateWords.reason(order.waitReason) : nil
        if let why {
            let whyW = min(p.width(why, 12, FW_NORMAL) + 4, (right - x) / 3)
            if visible { p.text(why, p.box(right - whyW, rowY, whyW, rowH), 12, FW_NORMAL, Ink.dim) }
            right -= whyW + 8
        }
        right = chip(p, state, right: right, y: rowY + (rowH - 22) / 2, runs ? Rog.charge : Ink.amber, draw: visible) - 8
        if visible {
            p.text(numberText(i + 1), p.box(x + 14, rowY, 20, rowH), 13, FW_BOLD, i == 0 ? Rog.accent : Ink.dim)
            p.text(e.name, p.box(x + 40, rowY, right - x - 40, rowH), 13, i == 0 ? FW_SEMIBOLD : FW_NORMAL, Ink.white)
        }
        let said = [numberText(i + 1), e.name, state, why].compactMap { $0 }.joined(separator: ", ")
        parts.append(Drawn(box: p.box(x, rowY, right - x, rowH), target: .orderEntry(i)) { said })
        rowY += rowH
    }
    if shows { p.wrapped(note, x: x + 14, y: rowY + 6, w: w - 28, 11, FW_NORMAL, Ink.dim) }
    return y + h
}

/// The Mac's Settings switch "Ease off jobs when memory is red or the SoC is hot" with its note: a tick the whole card
/// presses. Windows' sentences name this PC, whose hottest sensor `Heat`'s lines read (T116).
func drawConductorSwitch(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let on = conductorOn, title = t(.settingsConductorHeatWindows)
    let note = sentencesText([tf(.settingsConductorNoteWindows, ["app": ThisApp.name]),
                              tf(.settingsConductorHeatNoteWindows, ["hot": Format.celsius(Heat.hotAt),
                                                                     "cool": Format.celsius(Heat.coolBelow)])])
    let noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: (w - 60) * p.k) / p.k
    let h = 14 + 20 + 4 + noteH + 14
    let b = p.box(x, y, w, h)
    if p.isVisible(b) {
        p.card(b)
        let tick = p.box(x + 14, y + 15, 18, 18)
        if on {
            p.canvas.fillCut(tick, cut: 4 * p.k, Rog.accent) { _ in 0.9 }
            drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
        } else {
            p.canvas.strokeCut(tick, cut: 4 * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
        }
        p.text(title, p.box(x + 46, y + 14, w - 60, 20), 13, FW_SEMIBOLD, Ink.white)
        p.wrapped(note, x: x + 46, y: y + 38, w: w - 60, 11, FW_NORMAL, Ink.dim)
    }
    parts.append(Drawn(box: b, target: .conductorSwitch) {
        [title, t(on ? .commonSelected : .commonNotSelected), note].joined(separator: ", ")
    })
    return y + h
}
