#if canImport(OSLog)
import Foundation
import OSLog
import Testing
@testable import PulseGateKit

/// T150 (2026-12-19): every gate error stood in the Mac's log as "<private>", so a grant or a state that was not written
/// could not be told from any other. Read back from the log itself, as whoever looks for a fault reads it.
@Suite struct GateLogTests {
    @Test func aGateErrorCanBeReadInTheLog() throws {
        let text = "gate: log check \(UUID().uuidString)", before = Date().addingTimeInterval(-5)
        GateFiles.logError(text)
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(at: store.position(date: before)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.category == "gate" }.map(\.composedMessage)
        #expect(entries.contains(text))
    }
}
#endif
