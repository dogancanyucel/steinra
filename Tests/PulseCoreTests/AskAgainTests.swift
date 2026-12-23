import Foundation
import Testing
@testable import PulseCore

/// T223: what fails for good is asked less and less, and what fails for a moment at once again.
@Suite struct AskAgainTests {
    static let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func whatFailsForGoodIsAskedLessAndLess() {
        var ask = AskAgain(), at: [Double] = []
        for s in stride(from: 0.0, to: 86_400, by: 2) where ask.isDue(Self.t0 + s) {
            ask.tried(Self.t0 + s)
            at.append(s)
        }
        #expect(at.prefix(30) == (0..<30).map { Double($0) * 2 }[...], "every look at first")
        #expect(at[30] == 118 && at[89] == 118 + 59 * 60, "then once a minute")
        #expect(at.count == 90 + 22, "and once an hour: \(at.count)")
        // A clock set back does not make it wait for the time to come round again.
        #expect(ask.isDue(Self.t0))
    }

    /// T242: with the disk full for a moment, a paused job stood on no list until something else changed, for hours, and a crash left it frozen for good.
    @Test func aListThatCouldNotBeWrittenIsTriedAgain() {
        var lists = UnsavedLists()
        #expect(lists.due(Self.t0).isEmpty, "nothing failed")
        lists.note("held.json", isSaved: false)
        #expect(lists.due(Self.t0) == ["held.json"] && lists.due(Self.t0 + 2) == ["held.json"], "at each look, until it is written")
        lists.note("slowed.json", isSaved: false)
        lists.note("held.json", isSaved: true)
        #expect(lists.due(Self.t0 + 4) == ["slowed.json"])
        // Never at every look for good; once all are written, the next failure begins anew.
        for i in 0..<40 { _ = lists.due(Self.t0 + 6 + Double(i) * 2) }
        #expect(lists.due(Self.t0 + 90).isEmpty)
        lists.note("slowed.json", isSaved: true)
        lists.note("held.json", isSaved: false)
        #expect(lists.due(Self.t0 + 92) == ["held.json"])
    }
}
