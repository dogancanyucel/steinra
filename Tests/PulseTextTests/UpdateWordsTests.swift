import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// What Settings says of Steinra's own updates.
@Suite(.serialized) struct UpdateWordsTests {
    init() { English.use() }

    /// It said that Steinra waits for the next version; since T224 the same one is tried once more after a week (T234).
    @Test func aVersionThatWentBackPromisesNothing() {
        var record = UpdateRecord()
        record.news = .wentBack("0.1.6")
        #expect(UpdateWords.line(doing: nil, record: record) == "Version 0.1.6 could not be installed here, so this version stays.")
        #expect(UpdateWords.button(record: record) == .page)
    }
}
