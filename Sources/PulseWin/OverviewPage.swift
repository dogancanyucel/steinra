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
    let batteryInk: UInt32 = r.batteryPercent.map { $0 < 10 ? Ink.red : $0 < 20 ? Ink.amber : Rog.charge } ?? Rog.charge
    let freeFraction = r.diskFreeFraction
    let diskInk = warnings.contains(.disk) ? Ink.red : (freeFraction ?? 1) < 0.25 ? Ink.amber : Rog.charge
    return [
        GaugeCard(title: t(.cardMemory), value: r.total > 0 ? Format.bytes(r.used) : dash,
                  detail: tf(.cardMemoryDetailWindows, ["free": r.total > 0 ? Format.bytes(r.free) : dash,
                                                        "pageFile": r.pageFileUsed.map { Format.bytes($0) } ?? dash]),
                  fraction: r.total > 0 ? r.usedFraction : nil, colour: Rog.level(usedPercent, attention: 50, danger: 75),
                  history: (history.ram, max(Double(r.total) / 1_073_741_824, 1))),
        GaugeCard(title: t(.cardCPU), value: Format.percent(r.cpu),
                  detail: tf(.cardCores, ["count": numberText(ProcessInfo.processInfo.activeProcessorCount)]),
                  fraction: r.cpu.map { $0 / 100 }, colour: Rog.level(r.cpu, attention: 60, danger: 85), history: (history.cpu, 100)),
        GaugeCard(title: t(.cardGPU), value: Format.percent(r.gpu), detail: "",
                  fraction: r.gpu.map { $0 / 100 }, colour: Rog.level(r.gpu, attention: 60, danger: 85), history: (history.gpu, 100)),
        // The Mac's dial runs 30-105 C with its lines at 75 and 90; neither sensor is the chip, so the card is
        // "Temperature" (T64) and the system disk's own reading sits under it, named "Disk": a PC's disk may be a hard
        // disk, which answers the same storage temperature query (T113 part 14).
        GaugeCard(title: t(.cardTemperature), value: Format.celsius(r.celsius),
                  detail: r.ssdCelsius.map { t(.cardDisk) + " " + Format.celsius(Double($0)) } ?? "",
                  fraction: r.celsius.map { ($0 - 30) / 75 }, colour: Rog.level(r.celsius, attention: 75, danger: 90),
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
    y += 34 + 20 + Painter.titleSlash

    if gameModeOn { y += drawGameCard(p, pad: pad, inner: inner, y: y, parts: &parts) + 20 }

    // Why is it slow: the reason the strip turned red and the one action that helps.
    if let reason = warnings.first {
        let h = 70.0
        p.card(p.box(pad, y, inner, h))
        drawText(p.context, "\u{E9CE}", p.f(22, FW_NORMAL, Face.icons), p.box(pad + 16, y, 26, h), DT_CENTER | DT_VCENTER, Ink.red)
        let action = reason == .disk ? t(.sectionDisk) : t(.sectionOptimize)
        let button = p.pill(action, x: pad + inner - 16, y: y + (h - 28) / 2, fromRight: true, kind: .plain)
        p.eyebrow(t(.whySlowTitle), x: pad + 56, y: y + 15)
        p.text(reason.text, p.box(pad + 56, y + 33, (button.x / p.k - p.originX) - pad - 56 - 12, 22), 14, FW_SEMIBOLD, Ink.white)
        parts.append(Drawn(box: button, target: .whySlowAction) { action })
        y += h + 20
    }

    // The six cards, as the Mac's grid: as many 220-point columns as fit, 12 apart.
    let gap = 12.0, cardHeight = 172.0
    let columns = max(1, Int((inner + gap) / (220 + gap)))
    let cardWidth = (inner - gap * Double(columns - 1)) / Double(columns)
    let cards = overviewCards()
    for (index, card) in cards.enumerated() {
        let x = pad + Double(index % columns) * (cardWidth + gap), top = y + Double(index / columns) * (cardHeight + gap)
        let b = p.box(x, top, cardWidth, cardHeight)
        p.card(b)
        p.eyebrow(card.title, x: x + 14, y: top + 14)
        var actionPart: Drawn?
        if let action = card.action {
            let w = p.width(action.title, 11, FW_NORMAL) + 4
            let link = p.box(x + cardWidth - 14 - w, top + 12, w, 18)
            drawText(p.context, action.title, p.f(11, FW_NORMAL), link, DT_RIGHT | DT_VCENTER, Rog.warm)
            actionPart = Drawn(box: link, target: action.target) { action.title }
        }
        let ringTop = top + 14 + 14 + 10
        p.ring(cx: x + 14 + 29, cy: ringTop + 29, diameter: 58, lineWidth: 6, fraction: card.fraction, card.colour)
        let textX = x + 14 + 58 + 14, textW = cardWidth - (textX - x) - 14
        p.text(card.value, p.box(textX, ringTop + 2, textW, 28), 22, FW_BOLD, Ink.white)
        if !card.detail.isEmpty { p.wrapped(card.detail, x: textX, y: ringTop + 32, w: textW, 11, FW_NORMAL, Ink.dim) }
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
    let h = 14 + 14 + 10 + Double(max(groups.count, 1)) * rowHeight + 6
    p.card(p.box(pad, y, inner, h))
    p.eyebrow(t(.dashByKind), x: pad + 14, y: y + 14)
    var rowY = y + 14 + 14 + 10
    if groups.isEmpty {
        p.text(t(.dashReading), p.box(pad + 14, rowY, inner - 28, 20), 12, FW_NORMAL, Ink.dim)
    }
    let total = Double(max(groups.reduce(UInt64(0)) { $0 + $1.bytes }, 1))
    for (index, group) in groups.enumerated() {
        let glyph = groupGlyph(group.group)
        drawText(p.context, glyph, p.f(12, FW_NORMAL, Face.icons), p.box(pad + 14, rowY, 16, 20), DT_CENTER | DT_VCENTER, Rog.warm)
        p.text(group.group.title, p.box(pad + 14 + 24, rowY, inner - 160, 20), 13, FW_SEMIBOLD, Ink.white)
        let size = Format.bytes(group.bytes)
        p.text(size, p.box(pad + inner - 14 - 120, rowY, 120, 20), 12, FW_SEMIBOLD, Ink.white, DT_RIGHT | DT_VCENTER)
        p.bar(p.box(pad + 14, rowY + 22, inner - 28, 4), fraction: Double(group.bytes) / total, Rog.warm)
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
