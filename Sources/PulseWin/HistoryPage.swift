// History, the Mac's HistoryView on Windows (T51): one card per metric with the current value, min / average / max for
// the chosen hour range and a gradient-filled line, two per row, then "Memory by kind" from the minute log - stacked bars
// over 24 h, 7 or 35 days and a row per group. Windows' four metrics (WinHistoryMetric); the rings and the log are
// HistoryRecording.swift's.
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// The hour ranges the page offers, as the Mac's picker.
let historyRanges = [1.0, 6.0, 24.0]
nonisolated(unsafe) var historyRange = 0
nonisolated(unsafe) var groupSpan = GroupSpan.week
/// The last read of the minute log; drawn only while its span is the chosen one.
nonisolated(unsafe) var groupSummary: GroupHistory.Summary?
/// When the card last asked, and for which span: the log is read again each minute while the page shows.
nonisolated(unsafe) var groupSummaryAsked: (span: GroupSpan, at: Date)?
let historyWorkMessage = UINT(WM_APP) + 15

/// Each read's number. Two span pills pressed in quick succession start two reads whose tasks may land in either order;
/// the older one, landing last, replaced the newer and its span no longer matched the card, which then said "Reading"
/// until the minute's re-read. Only a read at least as new as the one held is kept.
nonisolated(unsafe) var groupGeneration = 0

let summaryInbox = NewestInbox<GroupHistory.Summary>()

/// The minute log's groups over the chosen span, read off the UI thread (the store's actor). The closed days are kept
/// folded by the store, so a read after the first decodes only today's file (the Mac's 0.39-0.42 s for 35 days, once).
func startGroupHistoryRead() {
    guard let mainWindow else { return }
    let span = groupSpan, now = Date()
    groupSummaryAsked = (span, now)
    groupGeneration += 1
    let window = UInt(bitPattern: mainWindow), generation = groupGeneration
    Task {
        let hours = await activityStore?.groupHours(from: now.addingTimeInterval(-Double(span.days) * 86_400), to: now) ?? []
        summaryInbox.put(generation, GroupHistory.summary(hours, span: span, now: now))
        PostMessageW(HWND(bitPattern: window), historyWorkMessage, 0, 0)
    }
}

func takeGroupHistory() {
    guard let s = summaryInbox.take()?.answer else { return }
    groupSummary = s
    if currentPage == .history, let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// While History shows, its numbers follow every point and the card's log is read again once a minute.
func refreshHistory() {
    if groupSummaryAsked.map({ $0.span != groupSpan || abs(Date().timeIntervalSince($0.at)) >= 60 }) ?? true {
        startGroupHistoryRead()
    }
}

func chooseHistoryRange(_ index: Int) {
    guard historyRanges.indices.contains(index) else { return }
    historyRange = index
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func chooseGroupSpan(_ index: Int) {
    guard GroupSpan.allCases.indices.contains(index) else { return }
    groupSpan = GroupSpan.allCases[index]
    startGroupHistoryRead()
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

extension WinHistoryMetric {
    var title: String {
        switch self {
        case .memory: t(.historyMemory)
        case .cpu: t(.cardCPU)
        case .gpu: t(.cardGPU)
        case .temperature: t(.cardTemperature)
        }
    }

    /// The Mac's colours: memory cyan, CPU violet, GPU green, heat amber.
    var colour: UInt32 {
        switch self {
        case .memory: Graphite.accent
        case .cpu: Ink.violet
        case .gpu: 0x40_D98C
        case .temperature: Ink.amber
        }
    }

    func text(_ v: Double) -> String {
        switch self {
        case .memory: Format.gigabytes(v)
        case .cpu, .gpu: Format.percent(v)
        case .temperature: Format.celsius(v)
        }
    }
}

extension AppGroup {
    /// The Mac's `chartColor` (system colours in their dark look, as the glass is dark); System grey.
    var chartColour: UInt32 {
        switch self {
        case .browsers: 0x0A_84FF
        case .electron: 0xBF_5AF2
        case .claude: 0xFF_9F0A
        case .pythonAI: 0xFF_D60A
        case .blenderUnreal: 0xFF_375F
        case .xcode: 0x40_C8E0
        case .apps: 0x30_D158
        case .system: 0x8E_8E93
        }
    }
}

/// A 9 pt caption's width in points with its 1.2 pt tracking between letters (`drawTracked`); none when it is drawn
/// whole (`captionDrawnWhole`).
func trackedWidth(_ p: Painter, _ caps: String) -> Double {
    p.width(caps, 9, FW_SEMIBOLD) + (captionDrawnWhole(caps) ? 0 : 1.2 * Double(max(caps.count - 1, 0)))
}

func spanTitle(_ s: GroupSpan) -> String { s == .day ? Format.shortDuration(86_400) : Format.days(s.days, short: true) }

/// Draws the page from `p`'s origin; returns its height in points and its drawn parts.
func drawHistory(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad

    // Header: title and what the page keeps, the range pills at the right (the Mac's segmented picker).
    var pillX = pad + inner
    var pills: [(Int, Box)] = []
    for index in historyRanges.indices.reversed() {
        let title = Format.shortDuration(historyRanges[index] * 3600)
        let b = p.pill(title, x: pillX, y: y + 3, fromRight: true, kind: index == historyRange ? .prominent : .plain)
        pills.insert((index, b), at: 0)
        pillX = b.x / p.k - p.originX - 6
    }
    p.pageTitle(t(.sectionHistory), p.box(pad, y, pillX - pad - 12, 34))
    let subtitle = tf(.historySubtitle, ["interval": Format.duration(WinHistoryRecorder.step),
                                         "span": Format.duration(Double(WinHistoryRecorder.capacity) * WinHistoryRecorder.step),
                                         "app": ThisApp.name])
    y += 34
    y += p.wrapped(subtitle, x: pad, y: y, w: pillX - pad - 12, 12, FW_NORMAL, Graphite.dim) + 20
    parts.append(Drawn(box: p.box(pad, pad, inner, y - pad - 20), target: .message) { t(.sectionHistory) + ", " + subtitle })
    for (index, b) in pills {
        let title = Format.shortDuration(historyRanges[index] * 3600)
        parts.append(Drawn(box: b, target: .histRange(index)) {
            labelledText(t(.historyRange), title) + (index == historyRange ? ", " + t(.commonSelected) : "")
        })
    }

    // The metric cards, as many 340-point columns as fit (the Mac's adaptive grid), 12 apart.
    let gap = 12.0
    let columns = max(1, Int((inner + gap) / (340 + gap)))
    let cardWidth = (inner - gap * Double(columns - 1)) / Double(columns)
    let now = Date().timeIntervalSince1970
    let span = historyRanges[historyRange] * 3600
    // MIN AVG MAX as wide as they are, and the title beside them where it fits there on one line; else every card has a line for its title over them: at 61 pt
    // Hawaiian's word for memory ran past it, and a second line lay over the number (T261).
    func stats(_ metric: WinHistoryMetric) -> [(caps: String, words: String, width: Double)] {
        historyRecorder.rings[metric]?.summary(since: now - span).map { [(t(.historyMin), $0.min), (t(.historyAvg), $0.mean), (t(.historyMax), $0.max)] }?.map { label, v in
            let caps = capitals(label), words = metric.text(v)
            return (caps, words, max(p.width(words, 12, FW_SEMIBOLD), trackedWidth(p, caps)) + 2)
        } ?? []
    }
    let titlesBeside = WinHistoryMetric.allCases.allSatisfy { metric in
        p.width(capitals(metric.title), 10, FW_SEMIBOLD) <= cardWidth - 32 - stats(metric).reduce(0) { $0 + $1.width + 14 }
    }
    let lift = titlesBeside ? 0 : 6 + (WinHistoryMetric.allCases.map { p.eyebrowHeight($0.title, room: cardWidth - 32) }.max() ?? 14)
    // The number beside them at 0.7 of its size, else they have a line of their own under it: in Georgian, whose units are words, the three took 268 of 320 pt and lay over the number
    // (T304). By the widest digits, so that no card changes its shape as the numbers move.
    func number(_ metric: WinHistoryMetric) -> String { metric.value(in: readings).map(metric.text) ?? "\u{2014}" }
    let numbersBeside = WinHistoryMetric.allCases.allSatisfy { metric in
        let three = stats(metric).reduce(0) { $0 + max($1.width, p.width(FontFit.widestDigits($1.words), 12, FW_SEMIBOLD) + 2) + 14 }
        return p.width(FontFit.widestDigits(number(metric)), FontFit.smallest(of: 26), FW_BOLD) <= cardWidth - 32 - three
    }
    let under = numbersBeside ? 0 : 38.0
    let cardHeight = 16 + lift + 50 + under + 12 + 120 + 16.0
    // The chart ends at the last 15 s step (HistoryPlot), as the Mac's; the numbers come from every point up to now.
    let end = HistoryPlot.end(now: now)
    for (index, metric) in WinHistoryMetric.allCases.enumerated() {
        let x = pad + Double(index % columns) * (cardWidth + gap), top = y + Double(index / columns) * (cardHeight + gap)
        let b = p.box(x, top, cardWidth, cardHeight)
        let ring = historyRecorder.rings[metric], stats = stats(metric)
        // Now, not the last point there is: a sensor unread for 50 minutes stood there with its old number (T213, the Mac's T206).
        let value = number(metric)
        parts.append(Drawn(box: b, target: .card(index)) {
            ([labelledText(metric.title, value)] + stats.map { labelledText($0.caps, $0.words) }).joined(separator: ", ")
        })
        guard p.isVisible(b) else { continue }
        p.card(b)
        let headTop = top + lift
        let left = cardWidth - 32 - (numbersBeside ? stats.reduce(0) { $0 + $1.width + 14 } : 0)
        p.fitted(value, p.box(x + 16, headTop + 16 + 18, left, 32), 26, FW_BOLD, Ink.white)
        // MIN AVG MAX at the right, each label over its value, 14 apart.
        var statRight = x + cardWidth - 16
        for (caps, words, w) in stats.reversed() {
            let line = headTop + 22 + (numbersBeside ? 0 : 50)
            drawTracked(p.context, caps, p.f(9, FW_SEMIBOLD), x: (p.originX + statRight - w) * p.k, y: (p.originY + line) * p.k,
                        h: 12 * p.k, tracking: 1.2 * p.k, room: w * p.k, Graphite.dim)
            p.text(words, p.box(statRight - w, line + 14, w, 18), 12, FW_SEMIBOLD, Ink.white, DT_RIGHT | DT_VCENTER)
            statRight -= w + 14
        }
        // After MIN AVG MAX, which share its line: the title has what they leave.
        p.eyebrow(metric.title, x: x + 16, y: top + 16, room: titlesBeside && numbersBeside ? statRight - x - 16 : cardWidth - 32)
        let chartTop = headTop + 16 + 50 + under + 12
        let runs = ring?.runs(since: end - span, until: end, maxPoints: 240) ?? []
        let state = HistoryCard.state(drawn: runs.reduce(0) { $0 + $1.count }, current: metric.value(in: readings),
                                      samples: historyRecorder.samples)
        if state != .chart {
            // Wrapped and centred in the chart's place: Georgian's sentence is 491 pt in 316 at 820 (T185).
            drawWrapped(p.context, state == .notRead ? t(.healthNotRead) : t(.historyCollecting), p.f(12, FW_NORMAL),
                        p.box(x + 16, chartTop, cardWidth - 32, 120), Graphite.dim, align: DT_CENTER)
            continue
        }
        // The scale starts at 0 and ends on the round tick above the highest reading; the axis is the chosen range.
        let values = ChartAxis.values(upTo: runs.joined().map(\.v).max() ?? 0, count: 3)
        let digits = ChartAxis.digits(for: values)
        // Time runs left to right in every language, as on the Mac: the chart moves on a mirrored page, not its axis.
        keepingLeftToRight(p.box(x + 16, chartTop, cardWidth - 32, 120)) {
        let plot = drawPlotFrame(p, x: x + 16, y: chartTop, w: cardWidth - 32, h: 120, from: end - span, to: end,
                                 values: values, times: ChartAxis.times(from: end - span, to: end, count: 4),
                                 valueText: { Format.axisNumber($0, digits: digits) },
                                 timeText: { Format.clock(Date(timeIntervalSince1970: $0)) })
        let scale = SparkScale(t0: end - span, t1: end, top: values.last ?? 1)
        let pixels = p.box(plot.x, plot.y, plot.w, plot.h)
        for run in runs {
            let placed = run.map { point -> (x: Double, y: Double) in
                let at = scale.place(point, width: pixels.w, height: pixels.h)
                return (pixels.x + at.x, pixels.y + at.y)
            }
            if placed.count == 1 {
                // A lone reading between two gaps has no line to sit on; a dot keeps it from vanishing.
                p.canvas.dot(cx: placed[0].x, cy: placed[0].y, radius: 2.25 * p.k, metric.colour)
            } else {
                p.canvas.plotLine(placed, top: pixels.y, bottom: pixels.bottom, metric.colour, lineWidth: 2 * p.k, fillAlpha: 0.35)
            }
        }
        }
    }
    let cardRows = (WinHistoryMetric.allCases.count + columns - 1) / columns
    y += Double(cardRows) * (cardHeight + gap) - gap + 12
    let (used, groupParts) = drawGroupHistory(p, x: pad, y: y, width: inner)
    return (used + pad, parts + groupParts)
}

/// "Memory by kind" over days (the Mac's GroupHistoryCard, T41): stacked bars, each the mean of the minutes recorded in
/// it, the recorded share, and a row per group with its mean and its highest minute.
func drawGroupHistory(_ p: Painter, x: Double, y top: Double, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let summary = groupSummary.flatMap { $0.span == groupSpan ? $0 : nil }
    let rowHeight = 26.0, chartHeight = 160.0
    var bodyHeight = 40.0
    if let s = summary, !s.isEmpty { bodyHeight = chartHeight + 12 + 16 + 12 + 18 + Double(s.rows.count) * rowHeight }
    let h = 16 + 28 + 12 + bodyHeight + 16
    let b = p.box(x, top, width, h)
    p.card(b)
    var pillX = x + width - 16
    var pills: [(Int, Box)] = []
    for (index, s) in GroupSpan.allCases.enumerated().reversed() {
        let pill = p.pill(spanTitle(s), x: pillX, y: top + 16, fromRight: true, kind: s == groupSpan ? .prominent : .plain,
                          draw: p.isVisible(b))
        pills.insert((index, pill), at: 0)
        pillX = pill.x / p.k - p.originX - 6
    }
    p.eyebrow(t(.dashByKind), x: x + 16, y: top + 16 + 7, room: pillX - x - 16)
    parts.append(Drawn(box: p.box(x, top, pillX - x, 44), target: .group(0)) { t(.dashByKind) })
    for (index, pill) in pills {
        let s = GroupSpan.allCases[index]
        parts.append(Drawn(box: pill, target: .histSpan(index)) {
            labelledText(t(.historyRange), spanTitle(s)) + (s == groupSpan ? ", " + t(.commonSelected) : "")
        })
    }
    var y = top + 16 + 28 + 12
    guard let s = summary, !s.isEmpty else {
        let words = summary == nil ? t(.dashReading) : tf(.reportGroupsNotYet, ["app": ThisApp.name])
        drawWrapped(p.context, words, p.f(12, FW_NORMAL), p.box(x + 16, y, width - 32, bodyHeight), Graphite.dim, align: DT_CENTER)
        parts.append(Drawn(box: p.box(x + 16, y, width - 32, bodyHeight), target: .group(1)) { words })
        return (top + h, parts)
    }
    if p.isVisible(p.box(x, y, width, chartHeight)) { drawGroupBars(p, s, x: x + 16, y: y, w: width - 32, h: chartHeight) }
    parts.append(Drawn(box: p.box(x + 16, y, width - 32, chartHeight), target: .group(2)) { t(.dashByKind) })
    y += chartHeight + 12
    let total = s.span == .day ? Format.duration(86_400) : Format.days(s.span.days)
    let recorded = tf(.historyRecorded, ["recorded": Format.minutes(s.recordedMinutes), "total": total])
    p.text(recorded, p.box(x + 16, y, width - 32, 16), 11, FW_NORMAL, Graphite.dim)
    parts.append(Drawn(box: p.box(x + 16, y, width - 32, 16), target: .group(3)) { recorded })
    y += 16 + 12
    // The rows: swatch, symbol and name, then AVG and MAX in two columns at the right, 70 pt or the widest value's:
    // Georgian's "5,5 გიგაბაიტი" is 72 pt (T185).
    let widest = s.rows.flatMap { [Format.gigabytes($0.meanGB), Format.gigabytes($0.peakGB)] }.map { p.width($0, 12, FW_SEMIBOLD) }.max() ?? 0
    let column = max(70, widest + 8), right = x + width - 16
    for (i, label) in [t(.historyMax), t(.historyAvg)].enumerated() {
        let caps = capitals(label)
        let w = trackedWidth(p, caps) + 2
        drawTracked(p.context, caps, p.f(9, FW_SEMIBOLD), x: (p.originX + right - Double(i) * column - w) * p.k,
                    y: (p.originY + y + 2) * p.k, h: 12 * p.k, tracking: 1.2 * p.k, Graphite.dim)
    }
    y += 18
    for (index, row) in s.rows.enumerated() {
        let mean = Format.gigabytes(row.meanGB), peak = Format.gigabytes(row.peakGB)
        if p.isVisible(p.box(x, y, width, rowHeight)) {
            let cy = (p.originY + y + rowHeight / 2) * p.k
            p.canvas.dot(cx: (p.originX + x + 16 + 4) * p.k, cy: cy, radius: 4 * p.k, row.group.chartColour)
            drawText(p.context, groupGlyph(row.group), p.f(12, FW_NORMAL, Face.icons), p.box(x + 16 + 16, y, 16, rowHeight),
                     DT_CENTER | DT_VCENTER, Graphite.dim)
            p.text(row.group.title, p.box(x + 16 + 40, y, width - 32 - 40 - 2 * column, rowHeight), 13, FW_SEMIBOLD, Ink.white)
            p.text(mean, p.box(right - 2 * column, y, column, rowHeight), 12, FW_SEMIBOLD, Ink.white, DT_RIGHT | DT_VCENTER)
            p.text(peak, p.box(right - column, y, column, rowHeight), 12, FW_SEMIBOLD, Ink.white, DT_RIGHT | DT_VCENTER)
        }
        parts.append(Drawn(box: p.box(x + 8, y, width - 16, rowHeight), target: .group(4 + index)) {
            [row.group.title, labelledText(t(.historyAvg), mean), labelledText(t(.historyMax), peak)].joined(separator: ", ")
        })
        y += rowHeight
    }
    return (top + h, parts)
}

/// The stacked bars on the whole range's axis: days Steinra did not run stay blank where they fall. Each bar takes four
/// fifths of its slot, as the Mac's; the groups stack from the foot in `AppGroup.allCases` order.
func drawGroupBars(_ p: Painter, _ s: GroupHistory.Summary, x: Double, y: Double, w: Double, h: Double) {
    // Days run left to right in every language, as on the Mac: on a mirrored page the chart moves, not its axis.
    keepingLeftToRight(p.box(x, y, w, h)) { drawGroupBarsKept(p, s, x: x, y: y, w: w, h: h) }
}

private func drawGroupBarsKept(_ p: Painter, _ s: GroupHistory.Summary, x: Double, y: Double, w: Double, h: Double) {
    let from = s.from.timeIntervalSince1970
    let end = (s.bars.last.map { max($0.end, s.to) } ?? s.to).timeIntervalSince1970
    let values = ChartAxis.values(upTo: s.bars.map { $0.meanGB.values.reduce(0, +) }.max() ?? 0, count: 3)
    let digits = ChartAxis.digits(for: values)
    let plot = drawPlotFrame(p, x: x, y: y, w: w, h: h, from: from, to: end, values: values,
                             times: s.ticks(),
                             valueText: { Format.gigabytes($0, digits: digits) },
                             timeText: { t in
                                 let date = Date(timeIntervalSince1970: t)
                                 return s.span == .day ? Format.clock(date, minutes: false) : Format.dayMonth(date)
                             })
    let top = max(values.last ?? 1, 0.0001)
    for bar in s.bars {
        let x0 = plot.x + (bar.start.timeIntervalSince1970 - from) / (end - from) * plot.w
        let x1 = plot.x + (bar.end.timeIntervalSince1970 - from) / (end - from) * plot.w
        let barW = max((x1 - x0) * 0.8, 1)
        var foot = plot.bottom
        for g in AppGroup.allCases {
            guard let gb = bar.meanGB[g] else { continue }
            let part = max(0, min(gb / top, 1)) * plot.h
            p.canvas.fillRounded(p.box((x0 + x1 - barW) / 2, foot - part, barW, part), radius: 0, g.chartColour, alpha: 1)
            foot -= part
        }
    }
}
