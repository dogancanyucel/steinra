import Foundation
import Testing
@testable import PulseCore

@Suite struct CachedTests {
    @Test func readsOnceUntilTheIntervalPassesAndTheOverrideWins() {
        var c = Cached<Int>(every: 60)
        var reads = 0
        let t0 = Date(timeIntervalSince1970: 1000)
        #expect(c.value(t0) { reads += 1; return reads } == 1)
        #expect(c.value(t0.addingTimeInterval(59)) { reads += 1; return reads } == 1)
        #expect(c.value(t0.addingTimeInterval(60)) { reads += 1; return reads } == 2)
        #expect(c.value(t0.addingTimeInterval(65), every: 4) { reads += 1; return reads } == 3)
    }

    /// The clock set back an hour after a read: the old value was kept until the clock passed it again.
    @Test func aClockSetBackReadsAgain() {
        var c = Cached<Int>(every: 60)
        var reads = 0
        let t0 = Date(timeIntervalSince1970: 10_000)
        _ = c.value(t0) { reads += 1; return reads }
        #expect(c.value(t0.addingTimeInterval(-3600)) { reads += 1; return reads } == 2)
        #expect(c.value(t0.addingTimeInterval(-3590)) { reads += 1; return reads } == 2, "then cached as usual")
    }
}
