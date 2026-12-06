import Foundation
import Testing
@testable import PulseCore

@Suite struct MinuteLogTests {
    static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00:00 UTC, a minute boundary

    func reading(_ s: Double, mem: Double? = 10, swap: Double? = 0, p: PressureLevel = .normal, groups: [String: Double]? = nil) -> MinuteAggregator.Reading {
        .init(time: t0.addingTimeInterval(s), memGB: mem, swapGB: swap, pressure: p, cpu: 20, gpu: nil,
              diskFreeGB: 200, diskTotalGB: 1000, groups: groups)
    }

    @Test func aMinuteClosesWhenTheNextStarts() throws {
        var a = MinuteAggregator()
        #expect(a.add(reading(0, mem: 10, swap: 1)) == nil)
        #expect(a.add(reading(30, mem: 12, swap: 3, p: .critical, groups: ["browsers": 4.123])) == nil)
        let closed = a.add(reading(60, mem: 9))
        let r = try #require(closed)
        #expect(r.t == t0.timeIntervalSince1970)
        #expect(r.mem == 11 && r.memMax == 12 && r.swap == 3)
        #expect(r.press == PressureLevel.critical.rawValue)
        #expect(r.groups == ["browsers": 4.12])
        #expect(r.gpu == nil)   // never read is absent, not 0
    }

    /// Unknown pressure all minute is "not read", never "normal".
    @Test func unknownPressureIsAbsent() throws {
        var a = MinuteAggregator()
        _ = a.add(reading(0, p: .unknown))
        let flushed = a.flush()
        let r = try #require(flushed)
        #expect(r.press == nil)
        #expect(a.flush() == nil)
    }

    /// T32: the minute keeps the last battery health and cycle count read; a line from before T32 still reads.
    @Test func batteryHealthAndCyclesAreKeptAndOldLinesStillRead() throws {
        var a = MinuteAggregator()
        var first = reading(0); first.batteryHealth = 99.996; first.cycles = 13
        var second = reading(20); second.batteryHealth = nil; second.cycles = nil  // a missed read keeps the last one
        _ = a.add(first); _ = a.add(second)
        let flushed = a.flush()
        let r = try #require(flushed)
        #expect(r.batHealth == 100 && r.cycles == 13)
        var noBattery = MinuteAggregator()
        _ = noBattery.add(reading(0))
        let flushedNone = noBattery.flush()
        let n = try #require(flushedNone)
        #expect(n.batHealth == nil && n.cycles == nil)   // a Mac without a battery: absent, not 0
        let old = MinuteLog.parse("{\"mem\":11,\"t\":60}\n")
        #expect(old.badLines == 0 && old.records.first?.batHealth == nil)
        #expect(MinuteLog.parse(MinuteLog.line(r)).records == [r])
    }

    /// T94: the minute keeps its hottest die reading; a minute with none read has none, never 0 °C.
    @Test func theHottestReadingOfTheMinuteIsKept() throws {
        var a = MinuteAggregator()
        var r1 = reading(0); r1.socC = 88.123
        var r2 = reading(20); r2.socC = 101.987
        var r3 = reading(40); r3.socC = 95
        _ = a.add(r1); _ = a.add(r2); _ = a.add(r3)
        let closed = a.add(reading(60))
        #expect(try #require(closed).tMax == 101.99)
        let none = a.flush()
        #expect(try #require(none).tMax == nil)
        let old = MinuteLog.parse(#"{"t":1800000000,"mem":10}"#)
        #expect(old.records.first?.tMax == nil && old.badLines == 0)
    }

    @Test func linesRoundTripAndABrokenLineIsCountedNotZeroed() {
        var r = MinuteRecord(t: 60)
        r.mem = 11.5
        r.groups = ["claude": 3]
        let text = MinuteLog.line(r) + "{\"t\":120,\"mem\":" + "\n" + MinuteLog.line(MinuteRecord(t: 180))
        let parsed = MinuteLog.parse(text)
        #expect(parsed.records == [r, MinuteRecord(t: 180)])
        #expect(parsed.badLines == 1)
    }

    /// A Mac set to the Buddhist calendar (year 2570 for 2027): day files stay Gregorian, or the 35-day prune reads
    /// every "2026-…" file as older than "2569-…" and deletes the whole log, and the report's dates read 2570.
    @Test func dayKeysAreGregorianWhateverTheMacsCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC")!
        #expect(MinuteLog.fileName(for: t0, calendar: buddhist) == "2027-01-15.jsonl")
        #expect(MinuteLog.expired(["2026-12-10.jsonl", "2027-01-14.jsonl"], now: t0, calendar: buddhist) == ["2026-12-10.jsonl"])
        #expect(MinuteLog.files(from: t0.addingTimeInterval(-86_400), to: t0, calendar: buddhist) == ["2027-01-14.jsonl", "2027-01-15.jsonl"])
        // The report's dates on the same calendar: WeeklyReportTests.theReportsDatesAreGregorian (PulseText writes them).
    }

    @Test func dayFilesAndRetention() {
        let cal = Self.utc
        #expect(MinuteLog.fileName(for: t0, calendar: cal) == "2027-01-15.jsonl")
        let names = ["2026-12-10.jsonl", "2026-12-11.jsonl", "2027-01-15.jsonl", "notes.txt", "2026-01-01.jsonl.bad"]
        // 35 days before 2027-01-15 is 2026-12-11: that day is kept, the one before goes; foreign files are never touched.
        #expect(MinuteLog.expired(names, now: t0, calendar: cal) == ["2026-12-10.jsonl"])
        #expect(MinuteLog.files(from: t0.addingTimeInterval(-2 * 86_400), to: t0, calendar: cal)
                == ["2027-01-13.jsonl", "2027-01-14.jsonl", "2027-01-15.jsonl"])
    }
}
