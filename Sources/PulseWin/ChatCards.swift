// My jobs' cards on Windows (T229, the Mac's ChatCards.swift, T226; owner, 2026-12-23): one for each chat that has work, its own buttons on its head and its
// jobs under it, then one for a project whose chat is closed, then what no chat started. What they say is `JobCards`, `JobTimes`, `JobRowWords`; which buttons
// a job has is `WinJobPiece`; whose button was pressed is `RowSlots`. Here they are only laid out and drawn.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// What the page shows instead of this PC's jobs, for the fit check: most of these lines stand there only while agents work.
struct JobsSample {
    var cards: JobCards
    var times: JobTimes
    var first: FirstProject?
    var paused: Set<JobKey> = [], slowed: Set<JobKey> = []
    /// Asked to stop, and still there after `jobForceAfter`.
    var asked: JobKey?
}
nonisolated(unsafe) var jobsSample: JobsSample?

/// A "Put first" button: the card it stands on (nil: the line of the projects no card offers) and the project it names.
struct FirstOffer: Hashable {
    var card: JobCards.Card.ID?
    var project: String
}

/// A button acts on the row it was drawn on: each row has a place of its own (`RowSlots`), and what stood there at the last paint is what a press reaches.
/// The demo's rows are made up, so none of its places leads anywhere.
nonisolated(unsafe) private var jobSlots = RowSlots<String>(capacity: Int(MainIDBand.jobRow.layout.capacity))
nonisolated(unsafe) private var gateSlots = RowSlots<String>(capacity: Int(MainIDBand.gateRow.layout.capacity))
nonisolated(unsafe) private var offerSlots = RowSlots<FirstOffer>(capacity: Int(MainIDBand.firstChoice.layout.capacity))
nonisolated(unsafe) var drawnJobs: [Int: WorkItem] = [:]
nonisolated(unsafe) var drawnGateWaiting: [Int: GateState.Waiting] = [:]
nonisolated(unsafe) var drawnOffers: [Int: FirstOffer] = [:]

/// The places of one paint's rows.
struct RowPlaces {
    /// By `WorkItem.id` for a job or a chat, by the row's own id for one without buttons.
    var jobs: [String: Int], gate: [String: Int], offers: [FirstOffer: Int]
}

func placeRows(_ cards: JobCards, now: Date) -> RowPlaces {
    let rows = cards.cards.flatMap(\.rows)
    var items = cards.cards.compactMap(\.chat), waiting: [GateState.Waiting] = [], ids: [String] = []
    for row in rows {
        switch row.job {
        case .work(let w): items.append(w)
        case .waiting(let w, _): waiting.append(w)
        case .render, .starting, .reserved, .heavy: ids.append(row.id)
        }
    }
    let offers = cards.cards.compactMap(offer) + cards.rest.map { FirstOffer(card: nil, project: $0) }
    let places = RowPlaces(jobs: jobSlots.take(items.map(\.id) + ids, now: now), gate: gateSlots.take(waiting.map(\.id), now: now), offers: offerSlots.take(offers, now: now))
    func drawn<Row>(_ rows: [Row], _ place: (Row) -> Int?) -> [Int: Row] {
        demoJobsShown ? [:] : Dictionary(rows.compactMap { row in place(row).map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
    }
    drawnJobs = drawn(items) { places.jobs[$0.id] }
    drawnGateWaiting = drawn(waiting) { places.gate[$0.id] }
    drawnOffers = drawn(offers) { places.offers[$0] }
    return places
}

/// The project a card can put first; the one that is first has its Turn off on the band.
private func offer(_ card: JobCards.Card) -> FirstOffer? {
    card.isFirst ? nil : card.project.map { FirstOffer(card: card.id, project: $0) }
}

func putOfferedProjectFirst(_ index: Int) {
    guard let offer = drawnOffers[index] else { return }
    putProjectFirst(offer.project)
}

// MARK: - A line of a card

/// The least a line's words keep beside its controls; below it the controls go under them (`RowControls`): "in the background · CPU 108% · 5.0 GB · 2m so far"
/// is 270 pt.
private let jobRowTextMinimum = 300.0

/// What a line of a card holds: a chat's head or one of its rows.
private struct CardLine {
    enum Control {
        case pill(String, Painter.PillKind, MainTarget)
        case chip(String, UInt32)
    }
    var name: String
    var size: Int32 = 13
    var isFaint = false
    var glyph: String
    var tint: UInt32 = Ink.dim
    var facts: String
    var end: String?
    var isKnown = false
    var done: Double?
    var controls: [Control] = []
    var target: MainTarget
    /// Said after its name: what only a colour shows.
    var alsoSaid: [String] = []

    /// For a screen reader: whole, also where the drawing cuts a name.
    var said: String {
        let chips = controls.compactMap { control in if case .chip(let words, _) = control { words } else { nil } }
        return ([name] + alsoSaid + [facts, end ?? ""] + chips).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// A line laid out: its height, and where its words and controls go. Laid out before its card is drawn, which is as tall as all of its lines.
private struct LaidLine {
    let line: CardLine
    let layout: RowControls
    let left: Double, textW: Double, endW: Double
    let nameH: Double, factsH: Double, endH: Double, controlsH: Double
    static let edge = 10.0, controlLine = 34.0, pillH = 28.0

    var endBeside: Bool { endW > 0 }
    var wordsH: Double { nameH + factsH + endH }
    /// The words, and the controls when they stand beside them.
    var bodyH: Double { layout.inline && !line.controls.isEmpty ? max(wordsH, Self.pillH) : wordsH }
    var height: Double { Self.edge + bodyH + controlsH + (line.done == nil ? 0 : 10) + Self.edge }

    /// Widths and heights by the numbers' widest digits, so that a line keeps its shape while they move.
    init(_ p: Painter, _ line: CardLine, x: Double, w: Double) {
        self.line = line
        let widths = line.controls.map { control in
            switch control {
            case .pill(let title, _, _): p.width(title, 12, FW_SEMIBOLD) + 28
            case .chip(let words, _): p.width(words, 11, FW_SEMIBOLD) + 18
            }
        }
        left = x + 46
        layout = RowControls(widths: widths, left: left, end: x + w - 14, minimum: jobRowTextMinimum)
        // Beside controls the words end 8 pt before them, as each control does before the next.
        let room = layout.textRight - left, facts = FontFit.widestDigits(line.facts), end = line.end.map(FontFit.widestDigits)
        let factsW = p.width(facts, 11, FW_NORMAL), whole = end.map { p.width($0, 12, FW_SEMIBOLD) + 4 } ?? 0
        endW = end != nil && max(factsW, 140) + 16 + whole <= room ? whole : 0
        textW = endW > 0 ? room - endW - 16 : room
        nameH = line.size > 13 ? 22 : 20
        factsH = facts.isEmpty ? 0 : factsW <= textW ? 16 : wrappedHeight(p.context, facts, p.f(11, FW_NORMAL), width: textW * p.k) / p.k
        endH = end == nil || endW > 0 ? 0 : max(16, wrappedHeight(p.context, end ?? "", p.f(12, FW_SEMIBOLD), width: textW * p.k) / p.k) + 2
        controlsH = layout.inline ? 0 : 8 + Double(layout.lines) * Self.controlLine - (Self.controlLine - Self.pillH)
    }

    /// At `y`; the words are the first part, then its buttons from the right, as Tab and a screen reader take them.
    func draw(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) {
        let shows = p.isVisible(p.box(x, y, w, height)), top = y + Self.edge
        parts.append(Drawn(box: p.box(x, y, layout.textRight - x, layout.inline ? height : Self.edge + wordsH), target: line.target) { [line] in line.said })
        for (control, place) in zip(line.controls, layout.places) {
            let at = layout.inline ? top + (bodyH - Self.pillH) / 2 : top + bodyH + 8 + Double(place.line) * Self.controlLine
            switch control {
            case .pill(let title, let kind, let target):
                let b = p.pill(title, x: place.right, y: at, fromRight: true, kind: kind, draw: shows)
                parts.append(Drawn(box: b, target: target) { [name = line.name] in title + ", " + name })
            case .chip(let words, let colour): _ = chip(p, words, right: place.right, y: at + 3, colour, draw: shows)
            }
        }
        guard shows else { return }
        drawText(p.context, line.glyph, p.f(14, FW_NORMAL, Face.icons), p.box(x + 12, top, 24, nameH), DT_CENTER | DT_VCENTER, line.tint)
        // A name may have any length and its end is cut; what follows it is never cut.
        p.text(line.name, p.box(left, top, textW, nameH), line.size, FW_SEMIBOLD, line.isFaint ? Ink.dim : Ink.white, mayCut: true)
        // Most are one line, and a wrapped text is measured three times over as it is drawn.
        if factsH == 16 {
            p.text(line.facts, p.box(left, top + nameH, textW, factsH), 11, FW_NORMAL, Ink.dim)
        } else if factsH > 0 {
            p.wrapped(line.facts, x: left, y: top + nameH, w: textW, 11, FW_NORMAL, Ink.dim)
        }
        if let end = line.end {
            let colour = line.isKnown ? Rog.warm : Ink.dim
            if endBeside {
                drawText(p.context, end, p.f(12, FW_SEMIBOLD), p.box(left + textW + 16, top, endW, bodyH), DT_RIGHT | DT_VCENTER, colour)
            } else {
                p.wrapped(end, x: left, y: top + nameH + factsH + 2, w: textW, 12, FW_SEMIBOLD, colour)
            }
        }
        if let done = line.done { p.bar(p.box(left, y + height - Self.edge - 4, x + w - 14 - left, 4), fraction: done, Rog.warm) }
    }
}

// MARK: - The cards

/// Returns where the next part of the page starts.
func drawChatCards(_ p: Painter, _ cards: JobCards, times: JobTimes, places: RowPlaces, x: Double, y: Double, w: Double, now: Date, parts: inout [Drawn]) -> Double {
    var y = y
    for (n, card) in cards.cards.enumerated() {
        var lines = [head(of: card, at: n, places: places, now: now)]
        // Who started a job stands among its facts, which wrap and are never cut: one long word of it would run past the card.
        lines += card.rows.map { row in line(of: row, times: times, places: places, now: now) { from in shortened(from) { p.width($0, 11, FW_NORMAL) <= w * 0.4 } } }
        let laid = lines.map { LaidLine(p, $0, x: x, w: w) }, h = laid.reduce(0) { $0 + $1.height }, b = p.box(x, y, w, h)
        if p.isVisible(b) {
            p.card(b)
            if card.isFirst { p.canvas.strokeCutBlend(b, cut: Rog.cut * p.k, lineWidth: 1.5 * p.k) }
        }
        var top = y
        for (i, one) in laid.enumerated() {
            let rule = p.box(x + 14, top, w - 28, 1)
            if i > 0, p.isVisible(rule) { p.canvas.fillRounded(rule, radius: 0, Rog.line, alpha: 1) }
            one.draw(p, x: x, y: top, w: w, parts: &parts)
            top += one.height
        }
        y += h + 12
    }
    return cards.cards.isEmpty ? y : y + 6
}

/// Whose card it is, whether that chat works now, and what it uses in all; to put its project first, and to pause or stop the chat itself.
private func head(of card: JobCards.Card, at n: Int, places: RowPlaces, now: Date) -> CardLine {
    let paused = card.chat.map { jobIsPaused($0.key) } ?? false
    let glyph = switch card.id {
    case .chat: "\u{E8BD}"
    case .project: "\u{E8B7}"
    case .other: "\u{E712}"
    }
    var line = CardLine(name: card.id == .other ? t(.unKindOther) : card.name, size: 15, isFaint: paused, glyph: glyph, tint: card.isFirst ? Rog.accent : Ink.dim,
                        facts: JobCardWords(card, isPaused: paused).facts, target: .group(n))
    if card.isFirst { line.alsoSaid = [t(.firstTitle)] }
    if let chat = card.chat {
        let place = places.jobs[chat.id] ?? noPlace
        line.controls = controls(of: chat, at: place, now: now)
        line.target = .jobRow(place)
    }
    if let offer = offer(card) { line.controls.append(.pill(t(.firstPut), .plain, .firstChoice(places.offers[offer] ?? noPlace))) }
    return line
}

/// A row past its band: `MainIDBand` gives it no button.
let noPlace = -1

private func line(of row: JobCards.Row, times: JobTimes, places: RowPlaces, now: Date, cut: (String) -> String) -> CardLine {
    var row = row
    row.from = row.from.map(cut)
    let words = JobRowWords(row, times: times)
    var line = CardLine(name: "", glyph: "\u{E756}", facts: words.facts, end: words.end, isKnown: words.isKnown, done: words.done, target: .jobRow(places.jobs[row.id] ?? noPlace))
    switch row.job {
    case .work(let w):
        let place = places.jobs[w.id] ?? noPlace
        line.name = w.name
        line.isFaint = jobIsPaused(w.key)
        line.controls = controls(of: w, at: place, now: now)
        line.target = .jobRow(place)
        switch w.kind {
        case .render: (line.glyph, line.tint) = ("\u{E8B2}", Ink.violet)
        case .claudeApp: line.glyph = "\u{E7F4}"
        case .command, .claudeSession: if w.viaGate { line.glyph = "\u{E768}" }
        }
    case .waiting(let w, _):
        // No question before it: a waiting job has run nothing, and its agent is told that he cancelled it (DECISIONS 2026-11-17).
        let place = places.gate[w.id] ?? noPlace
        (line.name, line.glyph, line.tint, line.target) = (w.name, "\u{E823}", Ink.amber, .gateRow(place))
        line.controls = [.pill(t(.commonCancel), .destructive, .gateCancel(place))]
    case .starting(let j): (line.name, line.glyph) = (j.name, "\u{E768}")
    // render-run and heavy-run are the Mac's: only the demo's page has such a row here, and nothing to press on it.
    case .render(let r, _): (line.name, line.glyph, line.tint) = (r.state.name, "\u{E8B2}", Ink.violet)
    case .reserved(let r): line.name = r.name
    case .heavy(let l): line.name = l.name
    }
    return line
}

func jobIsPaused(_ key: JobKey) -> Bool { jobsSample.map { $0.paused.contains(key) } ?? jobControl.isPaused(key) }

/// The buttons and chips of a job or a chat (`WinJobPiece`), in Windows' words and colours.
private func controls(of item: WorkItem, at place: Int, now: Date) -> [CardLine.Control] {
    let key = item.key, sample = jobsSample
    let offersForce = sample.map { $0.asked == key } ?? (jobsAsked[key].map { !$0.at.isWithin(jobForceAfter, of: now) } ?? false)
    let pieces = WinJobPiece.beside(item, order: jobControl.order, isPaused: jobIsPaused(key), isSlowed: sample.map { $0.slowed.contains(key) } ?? jobControl.isSlowed(key),
                                    offersForce: offersForce, now: now)
    return pieces.map { piece in
        switch piece {
        case .stop: .pill(t(.stopEllipsis), .destructive, .jobStop(place))
        case .forceQuit: .pill(t(.forceQuitEllipsis), .destructive, .jobForce(place))
        case .leaveRunning: .pill(t(.orderLeaveRunning), .plain, .jobLeave(place))
        case .addNow: .pill(t(.orderAddNow), .prominent, .jobAdd(place))
        case .startOrder: .pill(t(.orderStart), .plain, .jobAdd(place))
        case .addToOrder: .pill(t(.orderAdd), .plain, .jobAdd(place))
        case .pause: .pill(t(.commonPause), .plain, .jobPause(place))
        case .resume: .pill(t(.commonResume), .prominent, .jobPause(place))
        case .joins(let seconds): .chip(tf(.orderJoinsIn, ["time": Format.shortDuration(seconds)]), Ink.amber)
        case .firstInOrder: .chip(t(.orderFirst), Rog.charge)
        case .runningInOrder: .chip(t(.orderRunning), Rog.charge)
        case .place(let n): .chip(tf(.orderPlace, ["place": numberText(n)]), Ink.amber)
        case .slowed: .chip(t(.workSlowed), Ink.amber)
        case .paused: .chip(t(.workPaused), Ink.red)
        }
    }
}

// MARK: - Under the cards

/// The chats that wait for him, "Put first" for the projects no card offers, and what that does while a button offers it. The Mac has a menu there and a
/// tooltip; Windows' page has neither.
/// - isFirst: a project is first now: its band says what that does.
func drawIdleChats(_ p: Painter, _ cards: JobCards, isFirst: Bool, places: RowPlaces, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let left = x + 14, room = w - 28
    let names = cards.idle.map { shortened($0) { p.width($0, 12, FW_NORMAL) <= room * 0.6 } }
    let idle = names.isEmpty ? nil : tf(.jobsIdleChats, ["names": Format.list(names)])
    let note = !isFirst && (!cards.rest.isEmpty || cards.cards.contains { offer($0) != nil }) ? firstNote() : nil
    guard idle != nil || note != nil || !cards.rest.isEmpty else { return y }
    func height(_ words: String?, _ size: Int32) -> Double { words.map { wrappedHeight(p.context, $0, p.f(size, FW_NORMAL), width: room * p.k) / p.k } ?? 0 }
    let buttons = zip(cards.rest, jobAgents.titles(cards.rest)).map { (folder: $0, name: $1) }.sorted { ($0.name.lowercased(), $0.folder) < ($1.name.lowercased(), $1.folder) }
    // A project's folder may have any length: its button is never wider than the card, and its name is cut inside it. A row's controls run from its right
    // edge; these are the same lines from the left one.
    let flow = RowControls(widths: buttons.map { min(room, p.width($0.name, 12, FW_SEMIBOLD) + 28) }, left: 0, end: room, minimum: .infinity)
    let title = t(.firstPut), titleH = buttons.isEmpty ? 0 : p.eyebrowHeight(title, room: room)
    let idleH = height(idle, 12), restH = buttons.isEmpty ? 0 : titleH + 8 + Double(flow.lines) * LaidLine.controlLine - 6, noteH = height(note, 11)
    let blocks = [idleH, restH, noteH].filter { $0 > 0 }, h = 14 + blocks.reduce(0, +) + Double(blocks.count - 1) * 10 + 14
    let b = p.box(x, y, w, h), shows = p.isVisible(b)
    if shows { p.card(b) }
    var top = y + 14
    if let idle {
        if shows { p.wrapped(idle, x: left, y: top, w: room, 12, FW_NORMAL, Ink.dim) }
        parts.append(Drawn(box: p.box(x, top, w, idleH), target: .message) { [chats = cards.idle] in tf(.jobsIdleChats, ["names": Format.list(chats)]) })
        top += idleH + 10
    }
    if !buttons.isEmpty {
        if shows { p.eyebrow(title, x: left, y: top, room: room) }
        for (button, place) in zip(buttons, flow.places) {
            let at = places.offers[FirstOffer(card: nil, project: button.folder)] ?? noPlace
            let box = p.pill(button.name, x: left + room - place.right, y: top + titleH + 8 + Double(place.line) * LaidLine.controlLine, kind: .plain, atMost: room, draw: shows)
            parts.append(Drawn(box: box, target: .firstChoice(at)) { [title, button.name, HomePath.tilde(button.folder)].joined(separator: ", ") })
        }
        top += restH + 10
    }
    if let note {
        if shows { p.wrapped(note, x: left, y: top, w: room, 11, FW_NORMAL, Ink.dim) }
        parts.append(Drawn(box: p.box(x, top, w, noteH), target: .message) { note })
    }
    return y + h + 18
}

func firstNote() -> String { tf(.firstNote, ["time": Format.duration(FirstProject.lasts)]) }

/// The project he put first, while one is (T209): "Put first" is on each chat's card, its end here.
func drawFirstBand(_ p: Painter, _ first: FirstProject, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let off = t(.gameModeOff), left = x + 46, room = w - 46 - 14 - (p.width(off, 12, FW_SEMIBOLD) + 28) - 12
    // Told from another project of the same name, and never a word longer than the band, which GDI would draw past its edge.
    let name = jobAgents.titles([first.folder] + jobProjects.filter { !first.holds($0) })[0]
    func says(_ name: String) -> String { tf(.firstOn, ["project": name, "time": Format.clock(first.until)]) }
    let words = says(shortened(name) { p.width($0, 13, FW_SEMIBOLD) <= room * 0.6 }), note = firstNote()
    let wordsH = max(28, wrappedHeight(p.context, words, p.f(13, FW_SEMIBOLD), width: room * p.k) / p.k)
    let noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: (w - 60) * p.k) / p.k
    let h = 10 + wordsH + 6 + noteH + 14, b = p.box(x, y, w, h), shows = p.isVisible(b)
    if shows {
        p.card(b)
        p.canvas.strokeCutBlend(b, cut: Rog.cut * p.k, lineWidth: 1.5 * p.k)
        drawText(p.context, "\u{E74A}", p.f(14, FW_NORMAL, Face.icons), p.box(x + 12, y + 10, 24, wordsH), DT_CENTER | DT_VCENTER, Rog.accent)
        drawWrapped(p.context, words, p.f(13, FW_SEMIBOLD), p.box(left, y + 10, room, wordsH), Ink.white, centred: true)
        p.wrapped(note, x: left, y: y + 10 + wordsH + 6, w: w - 60, 11, FW_NORMAL, Ink.dim)
    }
    parts.append(Drawn(box: p.box(x, y, left + room - x, h), target: .message) { says(name) + ". " + note })
    let button = p.pill(off, x: x + w - 14, y: y + 10, fromRight: true, kind: .plain, draw: shows)
    parts.append(Drawn(box: button, target: .firstOff) { off + ", " + t(.firstTitle) })
    return y + h + 18
}
