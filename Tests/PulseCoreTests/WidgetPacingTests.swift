import Foundation
import Testing
@testable import PulseCore
import PulseWidgetData

/// T48: when Steinra writes the widget's file and when it asks macOS to redraw (`WidgetPacing`). macOS keeps a redraw
/// budget per app, so a reading every 5 s must not become a redraw every 5 s; what the owner acts on — the pressure
/// colour and the jobs — must still go out within `urgentGap`.
@Suite struct WidgetPacingTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// T202 (G7-5): with the clock set back an hour the last redraw lay in the future: a red pressure was written and
    /// never drawn, and a quiet change not even written, until the clock caught up.
    @Test func aClockSetBackHoldsNothing() {
        var urgent = WidgetPacing(), quiet = WidgetPacing()
        _ = urgent.step(status(), now: t0)
        _ = quiet.step(status(), now: t0)
        let back = t0.addingTimeInterval(-3600)
        #expect(urgent.step(status(.critical), now: back) == .writeAndReload)
        #expect(quiet.step(status(free: "3.0 GB"), now: back) == .writeAndReload)
    }

    func status(_ p: WidgetStatus.Pressure = .normal, free: String = "12.0 GB", jobs: [String] = ["No jobs running"],
                at time: Date? = nil) -> WidgetStatus {
        WidgetStatus(written: time ?? t0, pressure: p, memoryTitle: "Memory", memoryFree: free, pressureText: "Pressure Normal",
                     memoryLine: "Free: \(free)", diskLine: "Free disk: 158 GB", slowLine: "Nothing explains it.",
                     jobsTitle: "My jobs", jobLines: jobs, writtenText: "16:58")
    }

    @Test func theFirstStatusIsWrittenAndDrawn() {
        var p = WidgetPacing()
        #expect(p.step(status(), now: t0) == .writeAndReload)
    }

    @Test func aNewClockAloneIsNotAChange() {
        var p = WidgetPacing()
        _ = p.step(status(), now: t0)
        var later = status(at: t0.addingTimeInterval(600))
        later.writtenText = "17:08"
        #expect(p.step(later, now: t0.addingTimeInterval(600)) == .skip)
    }

    @Test func freeMemoryIsWrittenAtMostEveryMinuteAndDrawnAtMostEveryFive() {
        var p = WidgetPacing()
        _ = p.step(status(), now: t0)
        #expect(p.step(status(free: "11.9 GB"), now: t0.addingTimeInterval(5)) == .skip)
        #expect(p.step(status(free: "11.8 GB"), now: t0.addingTimeInterval(60)) == .write)
        #expect(p.step(status(free: "11.7 GB"), now: t0.addingTimeInterval(120)) == .write)
        #expect(p.step(status(free: "11.6 GB"), now: t0.addingTimeInterval(300)) == .writeAndReload)
    }

    /// T206: a number written while a redraw was too soon, and unchanged since, was drawn with the next write: a quarter of an hour later.
    @Test func aNumberWrittenTooSoonIsDrawnWhenItsTimeComes() {
        var p = WidgetPacing()
        _ = p.step(status(), now: t0)
        let changed = status(free: "8.0 GB")
        #expect(p.step(changed, now: t0.addingTimeInterval(60)) == .write)
        #expect(p.step(changed, now: t0.addingTimeInterval(WidgetPacing.quietGap - 5)) == .skip)
        #expect(p.step(changed, now: t0.addingTimeInterval(WidgetPacing.quietGap)) == .writeAndReload)
        #expect(p.step(changed, now: t0.addingTimeInterval(WidgetPacing.quietGap + 5)) == .skip && p.step(changed, now: t0.addingTimeInterval(2 * WidgetPacing.quietGap)) == .skip,
                "drawn: nothing is owed")
    }

    @Test func aPressureChangeIsDrawnAtOnceWhenTheLastRedrawWasLongEnoughAgo() {
        var p = WidgetPacing()
        _ = p.step(status(), now: t0)
        #expect(p.step(status(.critical), now: t0.addingTimeInterval(WidgetPacing.urgentGap)) == .writeAndReload)
    }

    @Test func aJobChangeTooSoonIsWrittenThenDrawnOnTheNextStepAfterTheGap() {
        var p = WidgetPacing()
        _ = p.step(status(), now: t0)
        let job = status(jobs: ["render · since 17:00"])
        #expect(p.step(job, now: t0.addingTimeInterval(5)) == .write)
        // Nothing changed since, but the redraw is owed: it goes out once the gap has passed.
        #expect(p.step(job, now: t0.addingTimeInterval(10)) == .skip)
        #expect(p.step(job, now: t0.addingTimeInterval(WidgetPacing.urgentGap)) == .writeAndReload)
        #expect(p.step(job, now: t0.addingTimeInterval(WidgetPacing.urgentGap + 5)) == .skip)
    }

    /// T196: numbers that did not change were written once and never again, so the widget could not tell a quiet Mac from a
    /// Steinra that had quit.
    @Test func unchangedNumbersAreWrittenAgainBeforeTheyCouldReadAsOld() {
        var p = WidgetPacing()
        _ = p.step(status(), now: t0)
        #expect(p.step(status(), now: t0.addingTimeInterval(WidgetPacing.keepGap - 5)) == .skip)
        #expect(p.step(status(), now: t0.addingTimeInterval(WidgetPacing.keepGap)) == .writeAndReload)
        #expect(p.step(status(), now: t0.addingTimeInterval(WidgetPacing.keepGap + 5)) == .skip)
        #expect(WidgetPacing.keepGap * 2 <= WidgetStatus.oldAfter, "one late write does not grey the widget")
    }

    /// T196: a clock set back put the last write later than now, and nothing was written until the clock had caught up.
    @Test func aClockSetBackWritesAtOnce() {
        var p = WidgetPacing()
        _ = p.step(status(), now: t0)
        let back = t0.addingTimeInterval(-7200)
        #expect(p.step(status(), now: back) == .writeAndReload)
        #expect(p.step(status(), now: back.addingTimeInterval(5)) == .skip)
        #expect(p.step(status(free: "11.8 GB"), now: back.addingTimeInterval(60)) == .write, "its own pace again, by the new clock")
    }

    /// T196: Steinra quit, and next day the widget's "16:58" and its green dot read as today's.
    @Test func numbersAnHourOldAreOldAndTheWidgetIsDrawnAgainThen() {
        let s = status()
        #expect(!s.isOld(at: t0) && !s.isOld(at: t0.addingTimeInterval(WidgetStatus.oldAfter - 1)))
        #expect(s.isOld(at: t0.addingTimeInterval(WidgetStatus.oldAfter)))
        #expect(!s.isOld(at: t0.addingTimeInterval(-5)) && s.isOld(at: t0.addingTimeInterval(-120)), "dated ahead of the clock, set back since: its age is not known")
        #expect(s.drawDates(now: t0.addingTimeInterval(60)) == [t0.addingTimeInterval(60), t0.addingTimeInterval(WidgetStatus.oldAfter)])
        #expect(s.drawDates(now: t0.addingTimeInterval(2 * WidgetStatus.oldAfter)) == [t0.addingTimeInterval(2 * WidgetStatus.oldAfter)],
                "old already: one drawing")
    }

    /// The file a Steinra before T196 wrote has no day: read, it must still show its numbers.
    @Test func aStatusWrittenBeforeTheDayWasKeptStillReads() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var fields = try #require(JSONSerialization.jsonObject(with: encoder.encode(status())) as? [String: Any])
        fields["writtenDayText"] = nil
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let read = try decoder.decode(WidgetStatus.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(read.memoryFree == "12.0 GB" && read.writtenDayText == nil)
    }
}
