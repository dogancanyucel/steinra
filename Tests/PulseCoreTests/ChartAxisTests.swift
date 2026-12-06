import Foundation
import Testing
@testable import PulseCore

/// History's charts choose their own ticks since T55 (Swift Charts took 40 MB of graphics memory on every redraw).
@Suite struct ChartAxisTests {
    @Test func valuesRiseInRoundStepsFromZeroPastTheHighest() {
        #expect(ChartAxis.values(upTo: 73.2, count: 3) == [0, 50, 100])
        #expect(ChartAxis.values(upTo: 30, count: 3) == [0, 10, 20, 30], "a maximum on a round tick ends there")
        #expect(ChartAxis.values(upTo: 9, count: 3) == [0, 5, 10])
        #expect(ChartAxis.values(upTo: 0.8, count: 3) == [0, 0.5, 1])
        #expect(ChartAxis.values(upTo: 14.2, count: 3) == [0, 5, 10, 15])
    }

    @Test func aChartWithNothingAboveZeroStillHasAScale() {
        #expect(ChartAxis.values(upTo: 0, count: 3) == [0, 1])
        #expect(ChartAxis.values(upTo: .nan, count: 3) == [0, 1])
    }

    @Test func labelsCarryTheDecimalsTheirStepNeeds() {
        #expect(ChartAxis.digits(for: [0, 50, 100]) == 0)
        #expect(ChartAxis.digits(for: [0, 0.5, 1]) == 1)
        #expect(ChartAxis.digits(for: [0, 0.05, 0.1]) == 2)
        #expect(ChartAxis.digits(for: [0, 1]) == 0)
    }

    private func utc() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func at(_ c: Calendar, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Double {
        c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!.timeIntervalSince1970
    }

    @Test func anHourReadsInQuarters() {
        let c = utc()
        let ticks = ChartAxis.times(from: at(c, 2026, 11, 20, 10, 7), to: at(c, 2026, 11, 20, 11, 7), count: 4, calendar: c)
        #expect(ticks == [at(c, 2026, 11, 20, 10, 15), at(c, 2026, 11, 20, 10, 30), at(c, 2026, 11, 20, 10, 45),
                          at(c, 2026, 11, 20, 11)])
    }

    @Test func aDayReadsOnRoundHoursAcrossMidnight() {
        let c = utc()
        let ticks = ChartAxis.times(from: at(c, 2026, 11, 20, 13, 22), to: at(c, 2026, 11, 21, 13, 22), count: 4, calendar: c)
        #expect(ticks == [at(c, 2026, 11, 20, 18), at(c, 2026, 11, 21, 0), at(c, 2026, 11, 21, 6), at(c, 2026, 11, 21, 12)])
    }

    @Test func weeksAndMonthsTickOnMidnights() {
        let c = utc()
        let week = ChartAxis.times(from: at(c, 2026, 11, 13, 20), to: at(c, 2026, 11, 20, 20), count: 7, calendar: c)
        #expect(week == (14...20).map { at(c, 2026, 11, $0, 0) })
        let month = ChartAxis.times(from: at(c, 2026, 10, 16, 20), to: at(c, 2026, 11, 20, 20), count: 5, calendar: c)
        #expect(month == [at(c, 2026, 10, 23, 0), at(c, 2026, 10, 30, 0), at(c, 2026, 11, 6, 0), at(c, 2026, 11, 13, 0),
                          at(c, 2026, 11, 20, 0)])
    }

    /// Warsaw leaves summer time on 25 October 2026 (03:00 → 02:00): the day has 25 hours. The next day's ticks start at
    /// its own midnight again instead of drifting an hour.
    @Test func theDayAfterAClockChangeStartsAtMidnightAgain() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        let ticks = ChartAxis.times(from: at(c, 2026, 10, 25, 0), to: at(c, 2026, 10, 26, 7), count: 6, calendar: c)
        #expect(ticks.first == at(c, 2026, 10, 25, 0))
        #expect(ticks.contains(at(c, 2026, 10, 26, 0)) && ticks.contains(at(c, 2026, 10, 26, 6)))
    }

    @Test func noRangeNoTicks() {
        #expect(ChartAxis.times(from: 100, to: 100, count: 4).isEmpty)
    }
}

@Suite struct SparkScaleRangeTests {
    @Test func aChartsRangeIsItsAxisNotItsReadings() {
        let s = SparkScale(t0: 0, t1: 3600, top: 50)
        let p = s.place(RingBuffer.Point(t: 1800, v: 25), width: 100, height: 41)
        #expect(p.x == 50 && p.y == 41 - 0.5 * 40)
        #expect(SparkScale(t0: 10, t1: 10, top: 0).t1 > 10, "an empty range never divides by zero")
    }
}
