import Foundation

/// The ticks of Steinra's own charts. History's charts are drawn with shapes, not Swift Charts, which took about 40 MB of
/// graphics memory on every redraw (T55, 2026-11-20); the round steps Swift Charts chose by itself are chosen here.
public enum ChartAxis {
    /// Value ticks from 0 to the top of the scale, in a round step (1, 2 or 5 × 10ⁿ) so that about `count` steps reach
    /// `maxValue`. A chart with nothing above 0 gets 0 and 1, so it still has a scale.
    public static func values(upTo maxValue: Double, count: Int) -> [Double] {
        guard maxValue > 0, maxValue.isFinite, count > 0 else { return [0, 1] }
        let raw = maxValue / Double(count)
        let magnitude = pow(10, (log10(raw)).rounded(.down))
        // 2.5 is left out: its labels need one more decimal than the step's neighbours ("2.5 GB" between "0" and "5").
        let step = [1.0, 2, 5, 10].map { $0 * magnitude }.first { $0 >= raw * (1 - 1e-9) } ?? 10 * magnitude
        let steps = Int((maxValue / step - 1e-9).rounded(.up))
        return (0...max(steps, 1)).map { Double($0) * step }
    }

    /// Decimals a value label needs to tell its ticks apart: 0 for whole steps, 1 for 0.5, 2 for 0.05.
    public static func digits(for ticks: [Double]) -> Int {
        guard ticks.count >= 2 else { return 0 }
        let step = ticks[1] - ticks[0]
        return step >= 1 - 1e-9 ? 0 : Int((-log10(step) - 1e-9).rounded(.up))
    }

    /// The round clock steps a time axis may use, in seconds: minutes, hours, days, a week.
    static let timeSteps: [Double] = [60, 120, 300, 600, 900, 1800, 3600, 7200, 10_800, 21_600, 43_200,
                                      86_400, 172_800, 604_800]

    /// Time ticks inside from...to: the smallest round step that gives at most about `count` ticks, laid from local
    /// midnight, so a 24 h axis reads 00:00, 06:00, 12:00, 18:00 rather than wherever the window starts. Steps of a day
    /// or more go by the calendar's days. On a day the clock changes (summer time) the ticks after the change sit an
    /// hour off the round hour; their labels still say the time they mark.
    public static func times(from: Double, to: Double, count: Int, calendar: Calendar = .current) -> [Double] {
        guard to > from, count > 0 else { return [] }
        let step = timeSteps.first { $0 >= (to - from) / Double(count) } ?? timeSteps[timeSteps.count - 1]
        var day = calendar.startOfDay(for: Date(timeIntervalSince1970: from))
        var ticks: [Double] = []
        if step < 86_400 {
            while day.timeIntervalSince1970 <= to {
                var t = day.timeIntervalSince1970
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
                while t < next.timeIntervalSince1970 && t <= to {
                    if t >= from { ticks.append(t) }
                    t += step
                }
                day = next
            }
        } else {
            let days = Int(step / 86_400)
            while day.timeIntervalSince1970 <= to {
                if day.timeIntervalSince1970 >= from { ticks.append(day.timeIntervalSince1970) }
                guard let next = calendar.date(byAdding: .day, value: days, to: day) else { break }
                day = next
            }
        }
        return ticks
    }
}
