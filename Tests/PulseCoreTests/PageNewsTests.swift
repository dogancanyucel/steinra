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

    /// T290, seen live on 2026-12-25: its turn had come, and "order-second waits as #2." went on standing over its row, which said that it ran.
    @Test func aSentenceOnATurnLeavesWhenTheTurnComes() {
        let job = JobKey(pid: 7, started: Date(timeIntervalSince1970: 5)), said = ContinuousClock.now
        let waits = PageNews("x waits as #2.", turn: .init(job, waits: true), said: said), runsOn = PageNews("x runs on until y can start.", turn: .init(job, waits: false), said: said)
        func over(_ news: PageNews, waiting: Bool, after: Int = 1) -> Bool { news.isOver(now: said + .seconds(after), isStopping: { _ in false }, isWaiting: { $0 == job && waiting }) }
        #expect(!over(waits, waiting: true) && over(waits, waiting: false))
        #expect(!over(runsOn, waiting: false) && over(runsOn, waiting: true))
        #expect(over(waits, waiting: true, after: 60), "and after a minute, as any other")
    }
}
