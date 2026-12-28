import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T44's words: My jobs' reason for a timed job, and the notice that one was set.
@Suite struct TimedJobWordsTests {
    init() { English.use() }

    static let set = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func myJobsSaysWhenItStarts() {
        let at = Self.set + 600
        #expect(GateWords.reason(.timed(at: at)) == "starts at " + Format.moment(at))
    }

    /// "03:00" read next week on the Weekly report page would mislead: a time on another day than the notice names it.
    @Test func theNoticeNamesTheJobAndItsTimeAndTheDayWhenItIsNotThatDay() {
        let sameDay = Calendar.current.startOfDay(for: Self.set) + 3 * 3600
        let nextDay = sameDay + 86_400
        let today = TimedNotices.alert(TimedJob(id: "a", name: "render-shot-12", at: sameDay), now: sameDay - 60)
        #expect(today.titleText == "An agent set a timed job")
        #expect(today.bodyText.hasPrefix("render-shot-12 starts at " + Format.clock(sameDay) + ","))
        #expect(today.bodyText.contains("My jobs"))
        let tomorrow = TimedNotices.alert(TimedJob(id: "b", name: "model", at: nextDay), now: sameDay)
        #expect(tomorrow.bodyText.contains(Format.moment(nextDay, from: sameDay)))
        #expect(Format.moment(nextDay, from: sameDay) != Format.clock(nextDay), "the day is named")
        #expect(!today.bodyText.contains("{") && !tomorrow.bodyText.contains("{"))
    }

    @Test func theKindHasANameAndLightsNoWarning() {
        #expect(AlertKind.timedJob.title == "Timed job")
        #expect(WarningReason.current(holding: [.timedJob], hot: false).isEmpty)
    }

    /// T133: the long memory wait names the job, how long it waited, its line and the free memory now.
    @Test func theLongMemoryWaitNoticeSaysTheLineAndTheFreeMemory() {
        let alert = Alert(kind: .memoryWait, key: "memwait-a",
                          facts: .memoryWait(job: "nw-p2-export", startsAt: 24 << 30, free: 17 << 30, waitedSeconds: 1800), time: Self.set)
        #expect(alert.titleText == "nw-p2-export has waited " + Format.duration(1800) + " for memory")
        #expect(alert.bodyText.hasPrefix("It starts when 24.0 GB is free; 17.0 GB is free now."))
        let near = Alert(kind: .memoryWait, key: "memwait-c", facts: .memoryWait(job: "nw-p2-export", startsAt: 24 << 30, free: (24 << 30) - (40 << 20), waitedSeconds: 1800), time: Self.set)
        #expect(near.bodyText.hasPrefix("It starts when 24.0 GB is free; 23.9 GB is free now."), "never the same amount twice (T353)")
        // T223, J7: what Windows can still promise is not free memory; the page beside it shows more free.
        let promised = Alert(kind: .memoryWait, key: "memwait-b",
                             facts: .memoryWait(job: "suite", startsAt: 6 << 30, free: 3 << 29, waitedSeconds: 1800, promised: true), time: Self.set)
        #expect(promised.bodyText.hasPrefix("It starts when Windows can give 6.0 GB; it can give 1.5 GB now, as the rest is reserved for open apps."))
        #expect(AlertKind.memoryWait.title == "Long wait for memory")
        #expect(WarningReason.current(holding: [.memoryWait], hot: false).isEmpty)
    }
}
