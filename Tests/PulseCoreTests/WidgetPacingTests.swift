import Foundation
import Testing
@testable import PulseCore
import PulseWidgetData

/// T48: when Steinra writes the widget's file and when it asks macOS to redraw (`WidgetPacing`). macOS keeps a redraw
/// budget per app, so a reading every 5 s must not become a redraw every 5 s; what the owner acts on — the pressure
/// colour and the jobs — must still go out within `urgentGap`.
@Suite struct WidgetPacingTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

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
}
