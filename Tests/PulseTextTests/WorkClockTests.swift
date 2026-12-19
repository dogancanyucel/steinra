import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T144 (2026-12-18): an idle My jobs row's age stuck (`tail · 11s` over 20 s on a process ps gave 74 s), because the
/// row read the clock itself and an equal row is not drawn again. The section now hands each row its clock texts.
@Suite struct WorkClockTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func theTextsMoveWithTheReadAndAreEqualOnlyWhenTheyReadTheSame() {
        let a = WorkClock(started: start, session: nil, now: start.addingTimeInterval(11))
        let b = WorkClock(started: start, session: nil, now: start.addingTimeInterval(74))
        #expect(a.age == Format.shortDuration(11) && b.age == Format.shortDuration(74))
        #expect(a != b, "a new text draws the row again")
        let hour = WorkClock(started: start, session: nil, now: start.addingTimeInterval(3_600 + 61))
        #expect(hour == WorkClock(started: start, session: nil, now: start.addingTimeInterval(3_600 + 64)),
                "past a minute the text, and so the row, changes once a minute")
        #expect(WorkClock(started: nil, session: nil, now: start).age == "")
    }

    @Test func onlyAnIdleSessionHasAnIdleText() {
        let idle = WorkClock(started: start, session: .idle(since: start), now: start.addingTimeInterval(120))
        #expect(idle.idle == Format.shortDuration(120))
        #expect(WorkClock(started: start, session: .working, now: start).idle == nil)
    }

    @Test func theRowReadsNoClockOfItsOwn() throws {
        let source = try String(contentsOf: Self.repo.appendingPathComponent("Sources/Pulse/WorkRows.swift"), encoding: .utf8)
        let from = try #require(source.range(of: "private struct WorkRow: View {"))
        let to = try #require(source.range(of: "private var symbol: String", range: from.upperBound..<source.endIndex))
        #expect(!source[from.upperBound..<to.lowerBound].contains("Date()"), "the row's times come from WorkClock")
    }
}
