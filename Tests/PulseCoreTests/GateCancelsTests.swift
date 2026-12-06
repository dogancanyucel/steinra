import Foundation
import Testing
@testable import PulseCore

/// The owner's Cancel on a waiting gate job (2026-11-17): when it may go out, and what its agent is told.
@Suite struct GateCancelsTests {
    static let a = GateCancels.Job(id: "aa", name: "render-a"), b = GateCancels.Job(id: "bb", name: "render-b")

    @Test func aCancelBetweenLooksGoesOutAtOnce() {
        var c = GateCancels()
        #expect(c.ask(Self.a) == [Self.a])
        #expect(c.ids == ["aa"])
    }

    @Test func aCancelDuringALookWaitsForItsEndAndTheNextLookCarriesIt() {
        // A look in progress may grant the job; only a look's end makes sending safe.
        var c = GateCancels()
        c.lookStarted()
        #expect(c.ask(Self.a).isEmpty)
        c.lookApplied(asked: ["aa"])
        #expect(c.lookFinished() == [Self.a])
        c.lookStarted()
        #expect(c.ids.contains("aa"), "the next look must not grant it")
        #expect(c.lookFinished().isEmpty, "sent once")
    }

    @Test func aSecondClickSendsNothing() {
        var c = GateCancels()
        _ = c.ask(Self.a)
        #expect(c.ask(Self.a).isEmpty)
    }

    @Test func aCancelledRequestThatIsGoneIsForgottenAndOneThatDidNotHappenComesBack() {
        var c = GateCancels()
        _ = c.ask(Self.a)
        _ = c.ask(Self.b)
        c.lookStarted()
        c.lookApplied(asked: ["bb"])
        _ = c.lookFinished()
        #expect(c.ids == ["bb"])
        c.undo("bb")
        #expect(c.ids.isEmpty)
    }

    @Test func theAgentIsToldTheOwnerCancelledOnlyWhenTheStateSaysSo() {
        let told = GateState(time: Date(), availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [],
                             cancelled: ["aa"])
        #expect(GateWaitEnd.afterSignal(id: "aa", state: told) == .cancelledByOwner)
        #expect(GateWaitEnd.afterSignal(id: "bb", state: told) == .stoppedWhileWaiting)
        #expect(GateWaitEnd.afterSignal(id: "aa", state: nil) == .stoppedWhileWaiting)
        #expect(GateWaitEnd.cancelledByOwner.note.contains("do not run it again unless the owner asks"))
        #expect(GateWaitEnd.allCases.allSatisfy { $0.note.contains("not started") })
    }
}
