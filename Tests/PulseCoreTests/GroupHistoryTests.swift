import Foundation
import Testing
@testable import PulseCore

/// T41: RAM per app group over days, folded from the minute log.
@Suite struct GroupHistoryTests {
    static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    /// 2027-01-15 08:30 UTC.
    let now = Date(timeIntervalSince1970: 1_800_001_800)
    var hourStart: Double { 1_800_000_000 }  // 08:00

    func rec(_ t: Double, _ groups: [String: Double]?) -> MinuteRecord {
        var r = MinuteRecord(t: t); r.groups = groups; return r
    }

    @Test func aMinuteWithoutGroupsIsLeftOutAndAnAbsentGroupHeldNothing() {
        let h = GroupHistory.hours([
            rec(hourStart, ["browsers": 4, "claude": 2]),
            rec(hourStart + 60, ["browsers": 2]),          // claude ran nothing this minute: 0 GB, not "unknown"
            rec(hourStart + 120, nil),                      // groups not read: not a minute of 0 GB
        ], calendar: Self.utc)
        #expect(h == [GroupHour(start: hourStart, minutes: 2, sum: [.browsers: 6, .claude: 2], peak: [.browsers: 4, .claude: 2])])
        let s = GroupHistory.summary(h, span: .day, now: now, calendar: Self.utc)
        #expect(s.bars.count == 1 && s.bars[0].meanGB == [.browsers: 3, .claude: 1])
        #expect(s.rows.map(\.group) == [.browsers, .claude])
        #expect(s.rows[1] == GroupHistory.Row(group: .claude, meanGB: 1, peakGB: 2))
        #expect(s.recordedMinutes == 2)
    }

    /// T284: a damaged log ended Steinra each time History was opened, by a sum no whole number holds.
    @Test func aSizeNoMacHasIsLeftOut() {
        let h = GroupHistory.hours([rec(hourStart, ["browsers": 4, "claude": 1e300, "system": -3]), rec(hourStart + 60, ["browsers": .infinity, "claude": 2, "system": .nan])], calendar: Self.utc)
        #expect(h == [GroupHour(start: hourStart, minutes: 2, sum: [.browsers: 4, .claude: 2], peak: [.browsers: 4, .claude: 2])])
    }

    @Test func theSameMinuteTwiceCountsOnceTheLaterLine() {
        let h = GroupHistory.hours([rec(hourStart, ["apps": 1]), rec(hourStart, ["apps": 3])], calendar: Self.utc)
        #expect(h.count == 1 && h[0].minutes == 1 && h[0].sum == [.apps: 3])
    }

    @Test func anUnknownGroupNameIsSkippedButTheMinuteStillCounts() {
        let h = GroupHistory.hours([rec(hourStart, ["future": 9, "apps": 1])], calendar: Self.utc)
        #expect(h[0].minutes == 1 && h[0].sum == [.apps: 1])
    }

    @Test func hoursAddUpIntoDaysByTheirMinutesNotByTheirMeans() {
        // Day 1: one full hour at 1 GB (60 minutes) and one 5-minute hour at 13 GB → mean (60 + 65) / 65, not (1 + 13) / 2.
        let day = hourStart - 8 * 3600 - 86_400   // 2027-01-14 00:00
        var recs = (0..<60).map { rec(day + Double($0) * 60, ["xcode": 1]) }
        recs += (0..<5).map { rec(day + 3600 + Double($0) * 60, ["xcode": 13]) }
        let s = GroupHistory.summary(GroupHistory.hours(recs, calendar: Self.utc), span: .week, now: now, calendar: Self.utc)
        #expect(s.bars.count == 1)
        #expect(abs(s.bars[0].meanGB[.xcode]! - 125.0 / 65.0) < 1e-9)
        #expect(s.rows == [GroupHistory.Row(group: .xcode, meanGB: 125.0 / 65.0, peakGB: 13)])
    }

    @Test func aDayWithNothingRecordedHasNoBarAndTheRangeStartsOnACalendarDay() {
        let today = hourStart - 8 * 3600
        let recs = [rec(today - 3 * 86_400, ["apps": 2]), rec(today, ["apps": 4])]
        let s = GroupHistory.summary(GroupHistory.hours(recs, calendar: Self.utc), span: .week, now: now, calendar: Self.utc)
        #expect(s.from == Date(timeIntervalSince1970: today - 6 * 86_400))
        #expect(s.bars.map { $0.start.timeIntervalSince1970 } == [today - 3 * 86_400, today])
        #expect(s.recordedMinutes == 2)
    }

    /// T206: the last bar ends with its day, and at 16:00 on 22 December the axis ended in "Dec 23".
    @Test func theAxisNamesNoDayOrHourToCome() {
        for span in GroupSpan.allCases {
            let s = GroupHistory.summary(GroupHistory.hours([rec(hourStart, ["apps": 1])], calendar: Self.utc), span: span, now: now, calendar: Self.utc)
            let ticks = s.ticks(calendar: Self.utc), step = span == .day ? 21_600.0 : span == .week ? 86_400 : 604_800
            #expect(!ticks.isEmpty && ticks.allSatisfy { $0 <= now.timeIntervalSince1970 }, "\(span)")
            #expect(zip(ticks, ticks.dropFirst()).allSatisfy { $1 - $0 == step }, "\(span): the steps it had")
        }
        let week = GroupHistory.summary([], span: .week, now: now, calendar: Self.utc).ticks(calendar: Self.utc)
        #expect(week.count == 7 && week.last == hourStart - 8 * 3600, "today's midnight is the last")
    }

    @Test func hoursOutsideTheRangeAreIgnored() {
        let old = rec(hourStart - 40 * 86_400, ["apps": 50])
        let s = GroupHistory.summary(GroupHistory.hours([old, rec(hourStart, ["apps": 1])], calendar: Self.utc),
                                     span: .month, now: now, calendar: Self.utc)
        #expect(s.recordedMinutes == 1 && s.rows[0].peakGB == 1)
    }

    @Test func theDayRangeIsTwentyFourClockHoursEndingWithTheCurrentOne() {
        let e = GroupHistory.bucketEdges(span: .day, now: now, calendar: Self.utc)
        #expect(e.count == 25)
        #expect(e.first == Date(timeIntervalSince1970: hourStart - 23 * 3600))
        #expect(e.last == Date(timeIntervalSince1970: hourStart + 3600))
    }

    @Test func aDayWithAClockChangeIsOneBarOfItsOwnLength() {
        var berlin = Calendar(identifier: .gregorian); berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // 2027-03-28 is the spring change in Europe: 23 hours long.
        let noon = Date(timeIntervalSince1970: 1_806_228_000 + 86_400)   // 2027-03-29 ~ midday
        let e = GroupHistory.bucketEdges(span: .week, now: noon, calendar: berlin)
        let lengths = zip(e, e.dropFirst()).map { $1.timeIntervalSince($0) / 3600 }
        #expect(lengths.contains(23) && lengths.filter { $0 != 24 }.count == 1)
    }

    @Test func nothingRecordedIsEmptyNotZero() {
        let s = GroupHistory.summary([], span: .week, now: now, calendar: Self.utc)
        #expect(s.isEmpty && s.bars.isEmpty && s.rows.isEmpty)
    }

    @Test func groupsThatNeverReachedTenMegabytesAreNotListed() {
        let s = GroupHistory.summary(GroupHistory.hours([rec(hourStart, ["apps": 2, "pythonAI": 0.004])], calendar: Self.utc),
                                     span: .day, now: now, calendar: Self.utc)
        #expect(s.rows.map(\.group) == [.apps])
    }
}
