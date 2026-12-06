import Foundation
import Testing
@testable import PulseCore

/// T90-Mac: Steinra is opened again after a crash macOS reported, never after a quit or a kill.
@Suite struct CrashRestartTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let end = start + 600

    @Test func aReportedCrashAfterAMinuteOpensSteinraAgain() {
        #expect(CrashRestart.reopens(closedBy: nil, started: Self.start, ended: Self.end, crashes: [Self.end - 0.5]))
        // The report's time may lie a moment after the end the watcher saw.
        #expect(CrashRestart.reopens(closedBy: nil, started: Self.start, ended: Self.end, crashes: [Self.end + 2]))
    }

    @Test func aQuitIsNeverUndone() {
        for by in [GateState.ClosedBy.owner, .backSoon] {
            #expect(!CrashRestart.reopens(closedBy: by, started: Self.start, ended: Self.end, crashes: [Self.end]))
        }
    }

    /// Force Quit and `kill -9` leave no report: the owner's own force quit stays.
    @Test func anEndWithoutItsOwnReportIsAKillAndLeftAlone() {
        #expect(!CrashRestart.reopens(closedBy: nil, started: Self.start, ended: Self.end, crashes: []))
        // An older crash, from before this Steinra started, is not this end's.
        #expect(!CrashRestart.reopens(closedBy: nil, started: Self.start, ended: Self.end, crashes: [Self.start - 1]))
    }

    @Test func aSteinraThatDiesWithinAMinuteIsNotStartedForEver() {
        let early = Self.start + CrashRestart.minimumRun - 1
        #expect(!CrashRestart.reopens(closedBy: nil, started: Self.start, ended: early, crashes: [early]))
        let justLongEnough = Self.start + CrashRestart.minimumRun
        #expect(CrashRestart.reopens(closedBy: nil, started: Self.start, ended: justLongEnough, crashes: [justLongEnough]))
    }

    @Test func aSteinraCrashingAgainAndAgainIsOpenedAtMostThreeTimesInTenMinutes() {
        let three = [Self.end - 400, Self.end - 200, Self.end]
        #expect(CrashRestart.reopens(closedBy: nil, started: Self.end - 100, ended: Self.end, crashes: three))
        let four = [Self.end - 500] + three
        #expect(!CrashRestart.reopens(closedBy: nil, started: Self.end - 100, ended: Self.end, crashes: four))
        let oneOld = [Self.end - CrashRestart.window - 1] + three
        #expect(CrashRestart.reopens(closedBy: nil, started: Self.end - 100, ended: Self.end, crashes: oneOld))
    }
}
