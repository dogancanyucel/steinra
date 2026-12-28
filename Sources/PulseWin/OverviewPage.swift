// Overview, the Mac's DashboardView on Windows (owner's photo, 2026-11-22): the title with Optimize, the why-is-it-slow
// card while a warning holds, six ring-gauge cards with the last 10 minutes under each, and memory by kind. Windows'
// facts only: no memory pressure, no thermal state, the page file in place of swap, the hottest of the thermal zone and
// the GPU's own sensor in place of the chip's hottest point (T64, T107).
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

nonisolated(unsafe) var overviewGroups: [GroupSummary] = []

/// One gauge card's facts, as the Mac's `metricCard` takes them.
struct GaugeCard {
    var title: String
    var value: String
    var detail: String
    var fraction: Double?
    var colour: UInt32
    /// The last 10 minutes and the scale's top, or nil for a fill bar (battery, disk).
    var history: (values: [Double], max: Double)?
    var action: (title: String, target: MainTarget)?
}

func overviewCards() -> [GaugeCard] {
    let r = readings
    let dash = "\u{2014}"
    let usedPercent = r.usedFraction * 100
    let battery: String = switch r.hasBattery {
    case true?: batteryState(r) ?? t(.batteryOnBattery)
    case false?: t(.batteryNone)
    case nil: dash  // not read yet, or Windows does not know: never "no battery"
    }
    let batteryInk: UInt32 = r.batteryPercent.map { $0 < 10 ? Ink.red : $0 < 20 ? Ink.amber : Graphite.accent } ?? Graphite.accent
    let freeFraction = r.diskFreeFraction
    let diskInk = warnings.contains(.disk) ? Ink.red : (freeFraction ?? 1) < 0.25 ? Ink.amber : Graphite.accent
    return [
        GaugeCard(title: t(.cardMemory), value: r.total > 0 ? Format.bytes(r.used) : dash,
                  detail: tf(.cardMemoryDetailWindows, ["free": r.total > 0 ? Format.bytes(r.free) : dash,
                                                        "pageFile": r.pageFileUsed.map { Format.bytes($0) } ?? dash]),
                  fraction: r.total > 0 ? r.usedFraction : nil, colour: Graphite.level(usedPercent, attention: 50, danger: 75),
                  history: (history.ram, max(Double(r.total) / 1_073_741_824, 1))),
        GaugeCard(title: t(.cardCPU), value: Format.percent(r.cpu),
                  detail: tf(.cardCores, ["count": numberText(ProcessInfo.processInfo.activeProcessorCount)]),
                  fraction: r.cpu.map { $0 / 100 }, colour: Graphite.level(r.cpu, attention: 60, danger: 85), history: (history.cpu, 100)),
        GaugeCard(title: t(.cardGPU), value: Format.percent(r.gpu), detail: "",
                  fraction: r.gpu.map { $0 / 100 }, colour: Graphite.level(r.gpu, attention: 60, danger: 85), history: (history.gpu, 100)),
        // The Mac's dial runs 30-105 C with its lines at 75 and 90; neither sensor is the chip, so the card is
        // "Temperature" (T64) and the system disk's own reading sits under it, named "Disk": a PC's disk may be a hard
        // disk, which answers the same storage temperature query (T113 part 14).
        GaugeCard(title: t(.cardTemperature), value: Format.celsius(r.celsius),
                  detail: r.ssdCelsius.map { t(.cardDisk) + " " + Format.celsius(Double($0)) } ?? "",
                  fraction: r.celsius.map { ($0 - 30) / 75 }, colour: Graphite.level(r.celsius, attention: 75, danger: 90),
                  history: (history.celsius, 105)),
        GaugeCard(title: t(.cardBattery), value: r.hasBattery == true ? (r.batteryPercent.map { percentText($0) } ?? dash) : dash,
                  detail: battery, fraction: r.hasBattery == true ? r.batteryPercent.map { Double($0) / 100 } : nil,
                  colour: batteryInk, history: nil,
                  action: r.hasBattery == true ? (t(.commonOpenSettings), .batterySettings) : nil),
        GaugeCard(title: t(.cardDisk), value: r.diskFree.map { Format.diskBytes($0) } ?? dash,
                  detail: tf(.cardDiskDetail, ["percent": Format.percent(freeFraction.map { $0 * 100 }),
                                               "total": r.diskTotal.map { Format.diskBytes($0) } ?? dash]),
                  fraction: freeFraction.map { 1 - $0 }, colour: diskInk, history: nil),
    ]
}

/// What the "Why is it slow?" card names now (`WinSlowCause`): red memory, a stuck crash reporter, the strip's reasons.
var overviewSlowCause: WinSlowCause? { forcedSlowCause ?? WinSlowCause.pick(warnings: warnings, stuck: stuckReporters.first) }

/// The cause the card is drawn with on a healthy machine, which draws none (T152): each in turn by `--fit-check`, one
/// named by `--force-cause <pressure|disk|job|stuck|ended>` for a picture (a check, never a setting); nil otherwise.
nonisolated(unsafe) var forcedSlowCause: WinSlowCause? = argument("--force-cause").flatMap { name in
    sampleCauses.first { $0.0 == name }?.1
}

/// Draws the page from `p`'s origin; returns its height in points and its drawn parts.
func drawOverview(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad

    // Header: the title and Optimize (the Mac's pressure pill has no Windows fact behind it).
    p.pageTitle(t(.dashTitle), p.box(pad, y, inner - 280, 34))
    let optimize = p.pill(t(.dashOptimize), x: pad + inner, y: y + 3, fromRight: true, kind: .prominent)
    parts.append(Drawn(box: optimize, target: .optimize) { t(.dashOptimize) })
    // Game mode (T114) beside Optimize; lit while on, when its card below has the way off too.
    let game = p.pill(t(.gamerTitle), x: optimize.x / p.k - p.originX - 8, y: y + 3, fromRight: true,
                      kind: gameModeOn ? .prominent : .plain)
    parts.append(Drawn(box: game, target: .gameMode) { t(.gamerTitle) + ", " + t(gameModeOn ? .commonSelected : .commonNotSelected) })
    y += 34 + 20

    if gameModeOn { y += drawGameCard(p, pad: pad, inner: inner, y: y, parts: &parts) + 20 }

    // Why is it slow: the reason the strip turned red, or a stuck crash reporter (T145), and the one action that helps.
    if let cause = overviewSlowCause {
        let text: String, action: String, spoken: String, ink: UInt32
        switch cause {
        case .warning(let reason):
            (text, action, ink) = (reason.text, reason == .disk ? t(.sectionDisk) : t(.sectionOptimize), Ink.red)
            spoken = action
        case .stuck(let s):
            // Any program's name may stand here (T343): one of 32 letters without a space, on the button too, left the sentence beside it less room than the name takes (Malayalam, Tamil).
            var shown = s
            shown.name = shortened(s.name) { p.width($0, 13, FW_NORMAL) <= inner * 0.2 }
            (text, action, ink) = (SlowCause.stuckReporter(shown).text, SlowAction.quitStuck(shown).title, Ink.amber)
            spoken = SlowAction.quitStuck(s).title
        }
        // Laid out before it is drawn: the sentence wraps beside the button and the card grows to hold it (T152).
        let room = (p.pill(action, x: pad + inner - 16, y: y, fromRight: true, kind: .plain, draw: false).x / p.k - p.originX) - pad - 56 - 12
        let caption = p.eyebrowHeight(t(.whySlowTitle), room: room)
        let textHeight = wrappedHeight(p.context, text, p.f(13, FW_NORMAL), width: room * p.k) / p.k
        let h = CauseCard.height(caption: caption, text: textHeight)
        p.card(p.box(pad, y, inner, h))
        drawText(p.context, "\u{E9CE}", p.f(22, FW_NORMAL, Face.icons), p.box(pad + 16, y, 26, h), DT_CENTER | DT_VCENTER, ink)
        let button = p.pill(action, x: pad + inner - 16, y: y + (h - 28) / 2, fromRight: true, kind: .plain)
        p.eyebrow(t(.whySlowTitle), x: pad + 56, y: y + 15, room: room)
        p.wrapped(text, x: pad + 56, y: y + CauseCard.textTop(caption: caption), w: room, 13, FW_NORMAL, Ink.white, shrinks: true)
        parts.append(Drawn(box: button, target: .whySlowAction) { spoken })
        y += h + 20
    }
    // The answer to the card's Quit (T145), under the card or where it stood.
    if pageMessagePage == .overview, let message = pageMessage {
        y += max(18, p.wrapped(message, x: pad, y: y - 8, w: inner, 12, FW_NORMAL, Graphite.dim)) + 2
    }

    // The six cards, as the Mac's grid: as many 220-point columns as fit, 12 apart.
    let gap = 12.0
    let columns = max(1, Int((inner + gap) / (220 + gap)))
    let cardWidth = (inner - gap * Double(columns - 1)) / Double(columns)
    let cards = overviewCards()
    // A title beside its link, wrapped there when its words fit beside it, else the link goes under the title; every
    // card as tall as the tallest title needs, so the rings stay on one line (T185: Russian's battery title ran into
    // Open settings, and Malayalam's link left its one word 26 pt).
    func linkWidth(_ card: GaugeCard) -> Double { card.action.map { p.width($0.title, 11, FW_NORMAL) + 4 } ?? 0 }
    func linkBeside(_ card: GaugeCard) -> Bool {
        card.action == nil || p.eyebrowWordsFit(card.title, room: cardWidth - 28 - linkWidth(card) - 8)
    }
    func titleRoom(_ card: GaugeCard) -> Double { cardWidth - 28 - (linkBeside(card) ? (card.action == nil ? 0 : linkWidth(card) + 8) : 0) }
    func titleBlock(_ card: GaugeCard) -> Double { p.eyebrowHeight(card.title, room: titleRoom(card)) + (linkBeside(card) ? 0 : 4 + 18) }
    let titleHeight = cards.map(titleBlock).max() ?? 14
    // A value too wide at 0.7 of its size wraps there (Georgian's "11,6 გიგაბაიტი" in 128 pt), and the cards grow.
    let textW = cardWidth - (14 + 58 + 14) - 14
    let valueHeights = cards.map { p.fittedHeight(FontFit.widestDigits($0.value), w: textW, h: 28, 22, FW_BOLD) }
    let cardHeight = 172.0 + titleHeight - 14 + (valueHeights.max() ?? 28) - 28
    for (index, card) in cards.enumerated() {
        let x = pad + Double(index % columns) * (cardWidth + gap), top = y + Double(index / columns) * (cardHeight + gap)
        let b = p.box(x, top, cardWidth, cardHeight)
        p.card(b)
        let titleH = p.eyebrow(card.title, x: x + 14, y: top + 14, room: titleRoom(card))
        var actionPart: Drawn?
        if let action = card.action {
            let w = min(linkWidth(card), cardWidth - 28)
            let link = linkBeside(card) ? p.box(x + cardWidth - 14 - w, top + 12, w, 18) : p.box(x + 14, top + 14 + titleH + 4, w, 18)
            drawText(p.context, action.title, p.f(11, FW_NORMAL), link, (linkBeside(card) ? DT_RIGHT : DT_LEFT) | DT_VCENTER, Graphite.accent)
            actionPart = Drawn(box: link, target: action.target) { action.title }
        }
        let ringTop = top + 14 + titleHeight + 10
        p.ring(cx: x + 14 + 29, cy: ringTop + 29, diameter: 58, lineWidth: 6, fraction: card.fraction, card.colour)
        let textX = x + 14 + 58 + 14
        p.fittedOrWrapped(card.value, x: textX, y: ringTop + 2, w: textW, h: 28, 22, FW_BOLD, Ink.white,
                          sample: FontFit.widestDigits(card.value))
        if !card.detail.isEmpty {
            p.wrapped(card.detail, x: textX, y: ringTop + 4 + valueHeights[index], w: textW, 11, FW_NORMAL, Graphite.dim, shrinks: true)
        }
        let strip = p.box(x + 14, top + cardHeight - 14 - 22, cardWidth - 28, 22)
        if let history = card.history {
            // The Mac draws at most 60 points for 10 minutes: every fifth 2-second reading.
            let points = stride(from: history.values.count % 5, to: history.values.count, by: 5).map { history.values[$0] }
            p.canvas.sparkline(points, in: strip, maxValue: history.max, card.colour, lineWidth: 1.5 * p.k)
        } else {
            p.bar(Box(x: strip.x, y: strip.y + strip.h / 2 - 2 * p.k, w: strip.w, h: 4 * p.k), fraction: card.fraction ?? 0, card.colour)
        }
        parts.append(Drawn(box: b, target: .card(index)) {
            labelledText(card.title, card.value) + (card.detail.isEmpty ? "" : ", " + card.detail)
        })
        // The card's own button after the card, so Tab and a screen reader name the card first.
        if let actionPart { parts.append(actionPart) }
    }
    let cardRows = (cards.count + columns - 1) / columns
    y += Double(cardRows) * (cardHeight + gap) - gap + 20

    // Memory by kind, biggest first, each with its share of the whole.
    let rowHeight = 34.0
    let groups = overviewGroups
    let kindTitleHeight = p.eyebrowHeight(t(.dashByKind), room: inner - 28)
    let h = 14 + kindTitleHeight + 10 + Double(max(groups.count, 1)) * rowHeight + 6
    p.card(p.box(pad, y, inner, h))
    p.eyebrow(t(.dashByKind), x: pad + 14, y: y + 14, room: inner - 28)
    var rowY = y + 14 + kindTitleHeight + 10
    if groups.isEmpty {
        p.fitted(t(.dashReading), p.box(pad + 14, rowY, inner - 28, 20), 12, FW_NORMAL, Graphite.dim)
    }
    let total = Double(max(groups.reduce(UInt64(0)) { $0 + $1.bytes }, 1))
    for (index, group) in groups.enumerated() {
        let glyph = groupGlyph(group.group)
        drawText(p.context, glyph, p.f(12, FW_NORMAL, Face.icons), p.box(pad + 14, rowY, 16, 20), DT_CENTER | DT_VCENTER, Graphite.accent)
        p.text(group.group.title, p.box(pad + 14 + 24, rowY, inner - 160, 20), 13, FW_SEMIBOLD, Ink.white)
        let size = Format.bytes(group.bytes)
        p.text(size, p.box(pad + inner - 14 - 120, rowY, 120, 20), 12, FW_SEMIBOLD, Ink.white, DT_RIGHT | DT_VCENTER)
        p.bar(p.box(pad + 14, rowY + 22, inner - 28, 4), fraction: Double(group.bytes) / total, Graphite.accent)
        parts.append(Drawn(box: p.box(pad + 8, rowY - 2, inner - 16, rowHeight - 4), target: .group(index)) {
            labelledText(group.group.title, size)
        })
        rowY += rowHeight
    }
    y += h + pad
    return (y, parts)
}

/// Segoe Fluent Icons for the Mac's group symbols.
func groupGlyph(_ group: AppGroup) -> String {
    switch group {
    case .browsers: "\u{E774}"       // globe
    case .electron: "\u{E737}"       // web app
    case .claude: "\u{E8F2}"         // chat
    case .pythonAI: "\u{E943}"       // code
    case .blenderUnreal: "\u{E7FC}"  // game
    case .xcode: "\u{EC7A}"          // developer tools
    case .apps: "\u{E71D}"           // all apps
    case .system: "\u{E770}"         // system
    }
}
