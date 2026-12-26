import Foundation
import Testing
@testable import PulseCore

/// T311: he restarted the Mac on 2026-12-25 at 10:44, saw some 50 GB free and asked why it was still so little; from 10:50 on it was 106.
@Suite struct RestartClearingTests {
    private static let started = Date(timeIntervalSince1970: 1_798_191_834)

    @Test func itIsOnWhileThingsLieInTheFolderAndForAnHourAtMost() {
        func on(_ links: Int?, _ after: TimeInterval, _ started: Date? = Self.started) -> Bool { RestartClearing.isOn(links: links, started: started, now: Self.started + after) }
        #expect(on(3, 60) && on(40, 360) && !on(2, 60), "2 is an empty folder")
        #expect(!on(3, 3_601) && !on(3, 30 * 86_400), "what cannot be deleted does not keep it on for good")
        #expect(!on(nil, 60) && !on(3, 60, nil), "unread is not on")
    }

    /// The notice says a number that is out of date a minute later; a disk that fills up is told of all the same.
    @Test func aLowDiskIsToldOfOnceItIsOver() {
        func disk(_ gb: Double, clearing: Bool, filling: DiskFall.Filling? = nil) -> AlertInput {
            var i = AlertInput(pressure: .normal, diskFree: UInt64(gb * 1e9), diskTotal: 1_000_000_000_000, filling: filling)
            i.isClearing = clearing
            return i
        }
        var e = AlertEngine()
        #expect(e.evaluate(disk(40, clearing: true), now: Self.started + 60).isEmpty && e.evaluate(disk(80, clearing: true), now: Self.started + 300).isEmpty)
        #expect(e.evaluate(disk(106, clearing: false), now: Self.started + 370).map(\.key) == ["disk"], "still low")
        var room = AlertEngine()
        #expect(room.evaluate(disk(100, clearing: true), now: Self.started + 60).isEmpty && room.evaluate(disk(400, clearing: false), now: Self.started + 370).isEmpty)
        var fast = AlertEngine()
        #expect(fast.evaluate(disk(40, clearing: true, filling: .init(free: 40_000_000_000, lost: 12_000_000_000, seconds: 60)), now: Self.started + 60).map(\.key) == ["filling"])
    }

    /// Told of before the restart, it is not told of again six hours after that because the first looks held it back.
    @Test func aLowDiskToldOfBeforeTheRestartStaysTold() {
        let before = Alert(kind: .disk, key: "disk", facts: .disk(percentFree: 10, free: 100_000_000_000, total: 1_000_000_000_000), time: Self.started - 600)
        for clearing in [true, false] {
            var e = AlertEngine(recent: [before]), rung = 0
            for t in stride(from: 60.0, through: 8 * 3_600, by: 60) {
                var i = AlertInput(pressure: .normal, diskFree: 100_000_000_000, diskTotal: 1_000_000_000_000)
                i.isClearing = clearing && t < 400
                rung += e.evaluate(i, now: Self.started + t).count
            }
            #expect(rung == 0, "clearing at the start: \(clearing)")
        }
    }
}
