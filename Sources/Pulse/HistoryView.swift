import SwiftUI
import PulseCore
import PulseText

/// History in the Pulse design language (owner, 2026-11-12: "the charts in the history section are badly designed"): one card per
/// metric with the current value, min / average / max for the range, and a gradient-filled line — two per row. Drawn
/// with shapes, not Swift Charts (T55: 40 MB of graphics memory on every redraw).
struct HistoryView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var theme
    @State private var hours = 1.0

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PulseSection.history.title).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                        Text(tf(.historySubtitle, ["interval": Format.duration(Monitor.historyStep),
                                               "span": Format.duration(Double(Monitor.historyCapacity) * Monitor.historyStep),
                                               "app": ThisApp.name]))
                            .font(.system(size: 12)).foregroundStyle(theme.dim)
                    }
                    Spacer()
                    Picker(t(.historyRange), selection: $hours) {
                        ForEach([1.0, 6.0, 24.0], id: \.self) { Text(Format.shortDuration($0 * 3600)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12)], spacing: 12) {
                    ForEach(Metric.allCases) { card($0) }
                }
                GroupHistoryCard()
            }
            .padding(24)
        }
        // Every number here comes from History's rings, which take a point every 5 s: no 2 s pace (T53).
        .showsReadings(live: false)
    }

    private func color(_ m: Metric) -> Color {
        switch m {
        case .pressure, .memory, .swap: Neon.cyan
        case .cpu: Color(red: 0.55, green: 0.45, blue: 1.0)    // violet
        case .gpu: Color(red: 0.25, green: 0.85, blue: 0.55)   // green
        case .soc: Neon.amber
        }
    }

    private func title(_ m: Metric) -> String {
        switch m {
        case .pressure: t(.historyPressure)
        case .memory: t(.historyMemory)
        case .swap: t(.historySwap)
        case .cpu: t(.cardCPU)
        case .gpu: t(.cardGPU)
        case .soc: t(.cardSoC)
        }
    }

    /// A value in its unit, written by the app's language: percents, GB (memory and swap are kept in GB), °C.
    private func fmt(_ v: Double, _ m: Metric) -> String {
        switch m {
        case .pressure, .cpu, .gpu: Format.percent(v)
        case .memory, .swap: Format.gigabytes(v)
        case .soc: Format.celsius(v)
        }
    }

    private func card(_ m: Metric) -> some View {
        let now = Date().timeIntervalSince1970
        let span = hours * 3600
        // The chart stops at the last 15 s step (HistoryPlot), so it is drawn again every 15 s, not on every sample.
        // About 240 points per chart: a 24 h window holds 17,280; drawing them all costs time for nothing. One run per
        // stretch of readings, so a sleep shows as a blank, not a slope (RingBuffer.runs).
        let end = HistoryPlot.end(now: now)
        let runs = monitor.history[m]?.runs(since: end - span, until: end, maxPoints: 240) ?? []
        let drawn = runs.reduce(0) { $0 + $1.count }
        // The numbers come from every point in the range, up to the latest; the chart's points are bucket maxima
        // (RingBuffer.summary).
        let sum = monitor.history[m]?.summary(since: now - span)
        // Now, not the last point there is: a sensor unread for 50 minutes stood there with its old number (T206).
        let current = monitor.sample.flatMap { m.value(in: $0) }
        return NeonCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: title(m))
                        Text(current.map { fmt($0, m) } ?? "—")
                            .font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(theme.text)
                    }
                    Spacer()
                    if let sum {
                        HStack(spacing: 14) {
                            stat(capitals(t(.historyMin)), fmt(sum.min, m))
                            stat(capitals(t(.historyAvg)), fmt(sum.mean, m))
                            stat(capitals(t(.historyMax)), fmt(sum.max, m))
                        }
                    }
                }
                let state = HistoryCard.state(drawn: drawn, current: current, samples: monitor.samples)
                if state != .chart {
                    Text(state == .notRead ? t(.healthNotRead) : t(.historyCollecting))
                        .font(.system(size: 12)).foregroundStyle(theme.dim).frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    HistoryChart(runs: runs, from: end - span, to: end, title: title(m), color: color(m)).equatable()
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label).font(.system(size: 9, weight: .semibold, design: .rounded)).tracking(captionTracking(label, 1.2)).foregroundStyle(theme.dim)
            Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(theme.text)
        }
    }
}

/// One History card's chart, apart so it is drawn only when its points or range change (`.equatable()`): the card
/// around it is evaluated on every 2 s sample for its numbers, and Swift Charts re-laying out six charts each time was
/// half of the page's busy time (T53).
struct HistoryChart: View, Equatable {
    let runs: [[RingBuffer.Point]]
    let from: Double, to: Double
    let title: String
    let color: Color

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.runs == b.runs && a.from == b.from && a.to == b.to && a.title == b.title && a.color == b.color
    }

    var body: some View {
        // The scale starts at 0 and ends on the round tick above the highest reading; the axis is the chosen range, not
        // the span of the readings — otherwise 1 h, 6 h and 24 h drew the same chart until Steinra had run for a day,
        // and the picker looked broken.
        let values = ChartAxis.values(upTo: runs.joined().map(\.v).max() ?? 0, count: 3)
        let digits = ChartAxis.digits(for: values)
        let scale = SparkScale(t0: from, t1: to, top: values.last ?? 1)
        let c = color
        PlotFrame(from: from, to: to, values: values, times: ChartAxis.times(from: from, to: to, count: 4),
                  valueText: { Format.axisNumber($0, digits: digits) },
                  timeText: { Format.clock(Date(timeIntervalSince1970: $0)) }) { size in
            ZStack(alignment: .topLeading) {
                SparkShape(runs: runs, scale: scale, closed: true)
                    .fill(LinearGradient(colors: [c.opacity(0.35), c.opacity(0)], startPoint: .top, endPoint: .bottom))
                SparkShape(runs: runs, scale: scale, closed: false)
                    .stroke(c, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                // A lone reading between two gaps has no line to sit on; a dot keeps it from vanishing.
                ForEach(runs.filter { $0.count == 1 }.map { $0[0] }, id: \.t) { p in
                    let at = scale.place(p, width: size.width, height: size.height)
                    Circle().fill(c).frame(width: 4.5, height: 4.5).position(x: at.x, y: at.y)
                }
            }
        }
        .frame(height: 120)
        // One element named by its metric: the card around it reads out the value, min, average and max.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
