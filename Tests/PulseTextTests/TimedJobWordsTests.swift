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
}
