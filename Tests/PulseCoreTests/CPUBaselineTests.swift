import Foundation
import Testing
@testable import PulseCore

/// T165: two process reads milliseconds apart (the game frame's, then the strip's tick) made CPU % 0 or hundreds; a read
/// is measured against the newest earlier one at least a second old, and never across a reused pid.
@Suite struct CPUBaselineTests {
    static let t0 = Date(timeIntervalSince1970: 2_000_000)
    static func p(_ pid: Int32, nanos: UInt64, startedAgo: TimeInterval = 600) -> WinProcess {
        WinProcess(pid: pid, ppid: 1, path: "C:\\tools\\job.exe", cpuNanos: nanos, started: t0.addingTimeInterval(-startedAgo))
    }

    @Test func aReadMillisecondsAfterAnotherIsMeasuredAgainstTheOneBefore() {
        var b = CPUBaseline()
        #expect(b.base(for: [Self.p(7, nanos: 0)], now: Self.t0) == nil)
        b.add([Self.p(7, nanos: 0)], at: Self.t0)
        // 2 s later, one core busy the whole time.
        let second = [Self.p(7, nanos: 2_000_000_000)]
        let atTwo = b.base(for: second, now: Self.t0 + 2)
        #expect(atTwo?.interval == 2)
        #expect(atTwo?.previous[7] == 0)
        b.add(second, at: Self.t0 + 2)
        // 5 ms after that: still measured against the read 2.005 s back, not the one 5 ms back.
        let third = [Self.p(7, nanos: 2_005_000_000)]
        let soon = b.base(for: third, now: Self.t0 + 2.005)
        #expect(soon?.previous[7] == 0)
        #expect(abs((soon?.interval ?? 0) - 2.005) < 1e-6)
    }

    @Test func aReusedPidIsNotMeasuredAgainstTheOldProcess() {
        var b = CPUBaseline()
        b.add([Self.p(7, nanos: 0, startedAgo: 600)], at: Self.t0)
        let reused = [Self.p(7, nanos: 9_000_000_000, startedAgo: 1)]
        #expect(b.base(for: reused, now: Self.t0 + 2)?.previous[7] == nil)
    }
}
