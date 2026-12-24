import Foundation

// T41 (owner, 2026-11-20, idea 1): RAM per app group over days, read back from the minute log's 35 days. History's
// rings hold 24 h of system-wide readings and die with Steinra; only the minute log knows which group held the memory
// last Tuesday. DECISIONS 2026-11-20 T41 has the shape and what was ruled out.

/// One clock hour of the minute log, folded: how many minutes had their groups read, and per group the sum and the
/// peak of those minutes. Sums, not means, so hours add up into days without weighting a 5-minute hour like a full one.
public struct GroupHour: Sendable, Equatable {
    public var start: Double
    public var minutes: Int
    public var sum: [AppGroup: Double]
    public var peak: [AppGroup: Double]

    public init(start: Double, minutes: Int = 0, sum: [AppGroup: Double] = [:], peak: [AppGroup: Double] = [:]) {
        self.start = start; self.minutes = minutes; self.sum = sum; self.peak = peak
    }

    mutating func add(_ other: GroupHour) {
        minutes += other.minutes
        for (g, v) in other.sum { sum[g, default: 0] += v }
        for (g, v) in other.peak { peak[g] = max(peak[g] ?? 0, v) }
    }
}

/// The ranges the card offers: the last 24 h in hour bars, the last 7 or 35 calendar days in day bars.
public enum GroupSpan: Int, CaseIterable, Sendable, Identifiable {
    case day = 1, week = 7, month = 35
    public var id: Int { rawValue }
    /// 35 is the minute log's own keep (`MinuteLog.keepDays`): a longer range would only ever show blanks.
    public var days: Int { self == .month ? MinuteLog.keepDays : rawValue }
}

public enum GroupHistory {
    /// One bar: mean GB per group over the minutes recorded in it. A group with no process in a recorded minute held
    /// 0 GB that minute, so the stacked bar is the mean of all groups together. A bar with no recorded minute is not
    /// built at all — a blank, never a zero-height bar that reads "used nothing".
    public struct Bar: Sendable, Equatable {
        public var start: Date, end: Date
        public var minutes: Int
        public var meanGB: [AppGroup: Double]
    }

    /// One group over the whole range: the mean over the recorded minutes (0 where it ran nothing) and the highest minute.
    public struct Row: Sendable, Equatable {
        public var group: AppGroup
        public var meanGB: Double, peakGB: Double
    }

    public struct Summary: Sendable, Equatable {
        public var span: GroupSpan
        public var from: Date, to: Date
        public var bars: [Bar]
        /// Biggest mean first; groups under 10 MB on average and at peak are left out (they would be a row of zeros).
        public var rows: [Row]
        /// Minutes with groups read — the card says how much of the range it is made of.
        public var recordedMinutes: Int
        public var isEmpty: Bool { recordedMinutes == 0 }

        /// The time axis's ticks, none past now: the last bar ends with its day or hour, and the axis named tomorrow (T206).
        public func ticks(calendar: Calendar = .current) -> [Double] {
            ChartAxis.times(from: from.timeIntervalSince1970, to: to.timeIntervalSince1970, count: span == .month ? 5 : span == .week ? 7 : 6, calendar: calendar)
        }
    }

    static let shownGB = 0.01

    /// Folds minute records into clock hours of `calendar`. A minute whose groups were not read is left out — not a
    /// minute of 0 GB. The same minute twice (a quick relaunch, a clock set back) counts once, the later line, as in
    /// `WeeklyReportBuilder`. Unknown group names (a newer Steinra's) are skipped.
    public static func hours(_ records: [MinuteRecord], calendar: Calendar = .current) -> [GroupHour] {
        let cal = MinuteLog.dayCalendar(calendar)
        var byMinute: [Double: [String: Double]] = [:]
        for r in records { if let g = r.groups { byMinute[r.t] = g } }
        var out: [Double: GroupHour] = [:]
        var cached: (start: Double, end: Double)?
        for t in byMinute.keys.sorted() {
            // One calendar lookup per hour, not per minute: the minutes come in order.
            if cached.map({ t < $0.start || t >= $0.end }) ?? true,
               let i = cal.dateInterval(of: .hour, for: Date(timeIntervalSince1970: t)) {
                cached = (i.start.timeIntervalSince1970, i.end.timeIntervalSince1970)
            }
            guard let start = cached?.start else { continue }
            var h = out[start] ?? GroupHour(start: start)
            h.minutes += 1
            for (k, v) in byMinute[t]! {
                // A size no Mac has comes from a damaged log, which any program can write: in a bar's sum it ended Steinra each time History was opened (T284).
                guard let g = AppGroup(rawValue: k), (0..<1e6).contains(v) else { continue }
                h.sum[g, default: 0] += v
                h.peak[g] = max(h.peak[g] ?? 0, v)
            }
            out[start] = h
        }
        return out.values.sorted { $0.start < $1.start }
    }

    /// The bars and rows of `span` ending at `now`. Hours outside the range are ignored.
    public static func summary(_ hours: [GroupHour], span: GroupSpan, now: Date, calendar: Calendar = .current) -> Summary {
        let cal = MinuteLog.dayCalendar(calendar)
        let edges = bucketEdges(span: span, now: now, calendar: cal)
        let from = edges.first!, to = now
        var buckets = Array(repeating: GroupHour(start: 0), count: edges.count - 1)
        var all = GroupHour(start: from.timeIntervalSince1970)
        for h in hours where h.start >= from.timeIntervalSince1970 && h.start <= to.timeIntervalSince1970 {
            // The last edge lies past `now`, so the bucket search always lands.
            guard let i = edges.lastIndex(where: { $0.timeIntervalSince1970 <= h.start }), i < buckets.count else { continue }
            buckets[i].add(h)
            all.add(h)
        }
        let bars = buckets.indices.compactMap { i -> Bar? in
            let b = buckets[i]
            guard b.minutes > 0 else { return nil }
            return Bar(start: edges[i], end: edges[i + 1], minutes: b.minutes,
                       meanGB: b.sum.mapValues { $0 / Double(b.minutes) }.filter { $0.value > 0 })
        }
        let rows = all.minutes == 0 ? [] : AppGroup.allCases.compactMap { g -> Row? in
            let mean = (all.sum[g] ?? 0) / Double(all.minutes), peak = all.peak[g] ?? 0
            return mean < shownGB && peak < shownGB ? nil : Row(group: g, meanGB: mean, peakGB: peak)
        }.sorted { $0.meanGB != $1.meanGB ? $0.meanGB > $1.meanGB : $0.group < $1.group }
        return Summary(span: span, from: from, to: to, bars: bars, rows: rows, recordedMinutes: all.minutes)
    }

    /// Bucket starts plus the end of the last bucket: 24 clock hours ending with the current one, or `days` calendar
    /// days ending with today. Built by the calendar, so a day with a clock change is one bar of 23 or 25 hours.
    static func bucketEdges(span: GroupSpan, now: Date, calendar cal: Calendar) -> [Date] {
        let unit: Calendar.Component = span == .day ? .hour : .day
        let count = span == .day ? 24 : span.days
        let current = cal.dateInterval(of: unit, for: now)?.start ?? now
        return (0...count).compactMap { cal.date(byAdding: unit, value: $0 - (count - 1), to: current) }
    }
}
