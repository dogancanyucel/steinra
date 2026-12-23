import SwiftUI
import PulseCore
import PulseText

/// History's "Memory by kind" card (T41): RAM per app group over the last 24 h, 7 or 35 days, read from the minute log —
/// stacked bars (each bar the mean of the minutes recorded in it) and a row per group with its mean and its highest
/// minute. Its own file, so HistoryView stays the 24 h ring cards.
struct GroupHistoryCard: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var theme
    @State private var span: GroupSpan = .week
    /// nil until the first read lands (well under a second); then the last read.
    @State private var summary: GroupHistory.Summary?

    /// While the card is on screen the minute log grows by a line a minute; reading it again each minute costs only
    /// today's file (ActivityStore.groupHours keeps the closed days folded).
    static let refreshSeconds = 60.0

    var body: some View {
        NeonCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Eyebrow(text: t(.dashByKind))
                    Spacer()
                    Picker(t(.historyRange), selection: $span) {
                        ForEach(GroupSpan.allCases) { Text(label($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
                if let s = summary, s.span == span {
                    if s.isEmpty {
                        Text(tf(.reportGroupsNotYet, ["app": ThisApp.name]))
                            .font(.system(size: 12)).foregroundStyle(theme.dim).frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        chart(s)
                        Text(tf(.historyRecorded, ["recorded": Format.minutes(s.recordedMinutes), "total": total(span)]))
                            .font(.system(size: 11)).foregroundStyle(theme.dim)
                        rows(s)
                        if let note = MemoryWords.byKind(sum: UInt64((s.bars.map { $0.meanGB.values.reduce(0, +) }.max() ?? 0) * 1_073_741_824), used: ProcessInfo.processInfo.physicalMemory) {
                            Text(note).font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 160)
                }
            }
        }
        .whileSeen(id: span) {
            while !Task.isCancelled {
                summary = await load(span)
                try? await Task.sleep(for: .seconds(Self.refreshSeconds))
            }
        }
    }

    private func load(_ span: GroupSpan) async -> GroupHistory.Summary {
        let now = Date()
        let hours = await monitor.store.groupHours(from: now.addingTimeInterval(-Double(span.days) * 86_400), to: now)
        return GroupHistory.summary(hours, span: span, now: now)
    }

    private func label(_ s: GroupSpan) -> String {
        s == .day ? Format.shortDuration(86_400) : Format.days(s.days, short: true)
    }

    private func total(_ s: GroupSpan) -> String {
        s == .day ? Format.duration(86_400) : Format.days(s.days)
    }

    /// Stacked bars drawn with shapes, not Swift Charts (T55: 40 MB of graphics memory on every redraw). The axis is the
    /// whole range: days Steinra did not run stay blank where they fall, not squeezed out.
    private func chart(_ s: GroupHistory.Summary) -> some View {
        let from = s.from.timeIntervalSince1970
        let end = (s.bars.last.map { max($0.end, s.to) } ?? s.to).timeIntervalSince1970
        let totals = s.bars.map { $0.meanGB.values.reduce(0, +) }
        let values = ChartAxis.values(upTo: totals.max() ?? 0, count: 3)
        let digits = ChartAxis.digits(for: values)
        let top = max(values.last ?? 1, 0.0001)
        return PlotFrame(from: from, to: end, values: values, times: s.ticks(),
                         valueText: { Format.gigabytes($0, digits: digits) },
                         timeText: { t in
                             let date = Date(timeIntervalSince1970: t)
                             return s.span == .day ? Format.clock(date, minutes: false) : Format.dayMonth(date)
                         }) { size in
            ZStack(alignment: .topLeading) {
                ForEach(s.bars, id: \.start) { bar in
                    let x0 = (bar.start.timeIntervalSince1970 - from) / (end - from) * size.width
                    let x1 = (bar.end.timeIntervalSince1970 - from) / (end - from) * size.width
                    // A fifth of each slot is left as the gap between bars, as Swift Charts drew them.
                    StackedBar(bar: bar, top: top, height: size.height)
                        .frame(width: max((x1 - x0) * 0.8, 1), height: size.height)
                        .position(x: (x0 + x1) / 2, y: size.height / 2)
                }
            }
        }
        .frame(height: 160)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t(.dashByKind))
    }

    private func rows(_ s: GroupHistory.Summary) -> some View {
        VStack(spacing: 6) {
            HStack {
                Spacer()
                header(capitals(t(.historyAvg)))
                header(capitals(t(.historyMax)))
            }
            ForEach(s.rows, id: \.group) { r in
                HStack(spacing: 8) {
                    Circle().fill(r.group.chartColor).frame(width: 8, height: 8)
                    Image(systemName: r.group.symbol).font(.system(size: 12)).foregroundStyle(theme.dim).frame(width: 16)
                    Text(r.group.title).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text)
                    Spacer()
                    value(Format.gigabytes(r.meanGB))
                    value(Format.gigabytes(r.peakGB))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold, design: .rounded)).tracking(captionTracking(text, 1.2)).foregroundStyle(theme.dim)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: 70, alignment: .trailing)
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(theme.text)
            .frame(width: 70, alignment: .trailing)
    }
}

/// One bar: the groups stacked from the foot in `AppGroup.allCases` order, each as tall as its mean GB. VoiceOver reads
/// each part's group and size.
private struct StackedBar: View {
    let bar: GroupHistory.Bar
    let top: Double
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ForEach(AppGroup.allCases.reversed().filter { bar.meanGB[$0] != nil }, id: \.self) { g in
                let gb = bar.meanGB[g] ?? 0
                Rectangle().fill(g.chartColor)
                    .frame(height: max(0, min(gb / top, 1)) * height)
                    .accessibilityElement()
                    .accessibilityLabel(g.title)
                    .accessibilityValue(Format.gigabytes(gb))
            }
        }
    }
}
