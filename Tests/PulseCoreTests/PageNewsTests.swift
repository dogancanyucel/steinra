import Foundation
import Testing
@testable import PulseCore

/// T225 (seen 2026-12-23): "Asked t207-live to stop. If it is still running in 10 sec, Force Quit is offered." stood on My jobs 30 minutes after the
/// job had ended.
@Suite struct PageNewsTests {
    @Test func aStopsSentenceLeavesWithItsJobAndAnyOtherAfterAMinute() {
        let job = JobKey(pid: 7, started: Date(timeIntervalSince1970: 5)), said = ContinuousClock.now
        let stop = PageNews("Asked x to stop.", stops: job, said: said), paused = PageNews("Paused x.", said: said)
        #expect(!stop.isOver(now: said + .seconds(3600)) { $0 == job }, "it still runs: Force Quit is offered")
        #expect(stop.isOver(now: said + .seconds(1)) { _ in false }, "it has ended")
        #expect(!paused.isOver(now: said + .seconds(59)) { _ in false } && paused.isOver(now: said + .seconds(60)) { _ in false })
    }
}
