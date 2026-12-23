import Testing
@testable import PulseCore

/// T223: of two reads on their way at once the newer one is shown, whichever ends last.
@Suite struct NewestInboxTests {
    @Test func anOlderReadThatEndsLastIsDropped() {
        let inbox = NewestInbox<String>()
        #expect(inbox.take() == nil)
        inbox.put(2, "new")
        inbox.put(1, "old")
        let taken = inbox.take()
        #expect(taken?.generation == 2 && taken?.answer == "new")
        #expect(inbox.take() == nil, "taken once")
        inbox.put(1, "late")
        #expect(inbox.take() == nil, "older than one already shown")
        inbox.put(2, "again")
        inbox.put(3, "next")
        #expect(inbox.take()?.answer == "next")
    }
}
