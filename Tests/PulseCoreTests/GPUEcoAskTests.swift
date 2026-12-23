import Testing
@testable import PulseCore

/// T202 (G6-2): an Eco pick was kept before its question; cancelled, or made during game mode, it was carried out later
/// by a switch Steinra started itself, which never asks - the separate GPU went off under programs using it.
@Suite struct GPUEcoAskTests {
    @Test func onlyOptimizedSwitchesUnasked() {
        #expect(LaptopGPU.goesUnasked(automatic: true, choice: .optimized))
        #expect(!LaptopGPU.goesUnasked(automatic: true, choice: .eco), "an Eco he picked asks before the GPU goes off")
        #expect(!LaptopGPU.goesUnasked(automatic: true, choice: nil))
        #expect(!LaptopGPU.goesUnasked(automatic: false, choice: .optimized))
    }

    @Test func aCancelledEcoIsNotKept() {
        #expect(LaptopGPU.afterCancel(choice: .eco, before: .standard, ecoNow: false) == .standard)
        #expect(LaptopGPU.afterCancel(choice: .eco, before: .optimized, ecoNow: false) == .optimized)
        #expect(LaptopGPU.afterCancel(choice: .eco, before: nil, ecoNow: false) == .standard, "picked in game mode, asked at its end")
        #expect(LaptopGPU.afterCancel(choice: .eco, before: .eco, ecoNow: true) == .eco, "already Eco: nothing to undo")
        #expect(LaptopGPU.afterCancel(choice: .optimized, before: .standard, ecoNow: false) == .optimized, "Optimized stays")
    }

    /// T223: what a No puts back belongs to that pick alone. Kept past its end, a No to game mode's Eco brought back the Optimized he had left
    /// long before, which turns the GPU off unasked.
    @Test func aPickCarriedOutIsNotPutBackLater() {
        var pick = LaptopGPU.Pick()
        pick.picked(over: .optimized, waiting: false)
        pick.ended()
        #expect(pick.refused(choice: .eco, ecoNow: false, pluggedIn: false).choice == .standard)
        pick.picked(over: .optimized, waiting: false)
        #expect(pick.refused(choice: .eco, ecoNow: false, pluggedIn: true).choice == .optimized)
        #expect(pick.refused(choice: .eco, ecoNow: false, pluggedIn: true).choice == .standard, "a No ends it too")
        // Eco pressed twice while game mode holds the first back.
        pick.picked(over: .optimized, waiting: true)
        pick.picked(over: .eco, waiting: false)
        let kept = pick.refused(choice: .eco, ecoNow: false, pluggedIn: false)
        #expect(kept.choice == .optimized && kept.waits)
    }

    /// An Optimized put back waits on if it was waiting; a No never makes it begin, or the GPU goes off unasked a minute later.
    @Test func anOptimizedPutBackWaitsOnlyIfItDid() {
        func waits(_ before: LaptopGPU?, _ choice: LaptopGPU, waiting: Bool = true, eco: Bool? = false, plugged: Bool? = false) -> Bool {
            var pick = LaptopGPU.Pick()
            pick.picked(over: before, waiting: waiting)
            return pick.refused(choice: choice, ecoNow: eco, pluggedIn: plugged).waits
        }
        #expect(waits(.optimized, .eco))
        #expect(!waits(.optimized, .eco, waiting: false) && !waits(.standard, .optimized) && !waits(.optimized, .optimized), "said No, and it was not waiting")
        #expect(!waits(.optimized, .eco, plugged: true), "on mains it wants the GPU on")
        #expect(!waits(.optimized, .eco, eco: true) && !waits(.standard, .eco) && !waits(.optimized, .eco, plugged: nil))
    }
}
