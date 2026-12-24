import Foundation
import Testing
@testable import PulseCore
@testable import PulseWinProbes

/// History's recording on Windows (T51): the rings at the strip's pace and the minute log's lines.
@Suite struct HistoryRecorderTests {
    let t0 = 1_800_000_000.0   // 2027-01-15 08:00 UTC, the start of a minute

    func reading(usedGB: UInt64 = 8, cpu: Double? = 20, gpu: Double? = 5, celsius: Double? = 50) -> WinReadings {
        var r = WinReadings()
        r.total = 16 << 30; r.used = usedGB << 30; r.free = r.total - r.used
        r.cpu = cpu; r.gpu = gpu; r.celsius = celsius
        r.diskFree = 200_000_000_000; r.diskTotal = 500_000_000_000
        return r
    }

    /// The strip reads every 2 s; History takes every third reading, so 24 h hold 14,400 points a metric.
    @Test func aPointEveryThirdReading() {
        var rec = WinHistoryRecorder()
        for i in 0..<10 { _ = rec.add(reading(), groups: nil, at: Date(timeIntervalSince1970: t0 + Double(i) * 2)) }
        #expect(rec.rings[.memory]?.points.map(\.t) == [t0, t0 + 6, t0 + 12, t0 + 18])
        #expect(rec.samples == 10)
        #expect(WinHistoryRecorder.capacity == 14_400)
    }

    /// A reading Windows did not answer leaves a gap in its own line only, never a 0.
    @Test func anUnreadValueIsAGapNotAZero() {
        var rec = WinHistoryRecorder()
        _ = rec.add(reading(cpu: nil, celsius: nil), groups: nil, at: Date(timeIntervalSince1970: t0))
        #expect(rec.rings[.cpu]?.count == 0 && rec.rings[.temperature]?.count == 0)
        #expect(rec.rings[.memory]?.points.first?.v == 8)
        #expect(rec.rings[.gpu]?.points.first?.v == 5)
    }

    /// A clock set back drops the points that now lie in the future and keeps recording (HistoryStep.rewind).
    @Test func aClockSetBackDropsTheFuture() {
        var rec = WinHistoryRecorder()
        for i in 0..<4 { _ = rec.add(reading(), groups: nil, at: Date(timeIntervalSince1970: t0 + Double(i) * 6)) }
        _ = rec.add(reading(usedGB: 9), groups: nil, at: Date(timeIntervalSince1970: t0 + 7))
        #expect(rec.rings[.memory]?.points.map(\.t) == [t0, t0 + 6, t0 + 7])
    }

    /// The minute's line is handed back when the next minute starts, with Windows' facts: memory mean and max, the
    /// 7 % pressure rule, disk in decimal GB, the groups read that minute, and no swap.
    @Test func theMinuteIsHandedBackWhenTheNextStarts() {
        var rec = WinHistoryRecorder()
        #expect(rec.add(reading(usedGB: 8), groups: nil, at: Date(timeIntervalSince1970: t0)) == nil)
        var low = reading(usedGB: 15)
        low.free = (16 << 30) / 20   // 5 % available: Windows' red line
        #expect(rec.add(low, groups: ["browsers": 3.25], at: Date(timeIntervalSince1970: t0 + 30)) == nil)
        let line = rec.add(reading(), groups: nil, at: Date(timeIntervalSince1970: t0 + 60))
        #expect(line?.t == t0)
        #expect(line?.mem == 11.5 && line?.memMax == 15)
        #expect(line?.press == PressureLevel.critical.rawValue)
        #expect(line?.diskFree == 200 && line?.diskTotal == 500)
        #expect(line?.groups == ["browsers": 3.25])
        #expect(line?.swap == nil)
    }

    /// T116: the minute's hottest sensor reading reaches the line as tMax, the weekly report's heat line; a minute with no
    /// sensor read has none, never a 0.
    @Test func theMinutesHottestReadingReachesTheLine() {
        var rec = WinHistoryRecorder()
        _ = rec.add(reading(celsius: 71.5), groups: nil, at: Date(timeIntervalSince1970: t0))
        _ = rec.add(reading(celsius: 99.2), groups: nil, at: Date(timeIntervalSince1970: t0 + 2))
        _ = rec.add(reading(celsius: nil), groups: nil, at: Date(timeIntervalSince1970: t0 + 4))
        let line = rec.add(reading(celsius: nil), groups: nil, at: Date(timeIntervalSince1970: t0 + 60))
        #expect(line?.tMax == 99.2)
        let next = rec.add(reading(), groups: nil, at: Date(timeIntervalSince1970: t0 + 120))
        #expect(next?.t == t0 + 60 && next?.tMax == nil)
    }

    /// The battery's health and cycles read with the minute's walk reach the line, for the weekly report's battery card;
    /// a minute without a read keeps the last one, as the Mac's aggregator does.
    @Test func theBatteryReadReachesTheMinutesLine() {
        var rec = WinHistoryRecorder()
        _ = rec.add(reading(), groups: nil, battery: (69.66, 212), at: Date(timeIntervalSince1970: t0))
        _ = rec.add(reading(), groups: nil, at: Date(timeIntervalSince1970: t0 + 30))
        let line = rec.add(reading(), groups: nil, at: Date(timeIntervalSince1970: t0 + 60))
        #expect(line?.batHealth == 69.66 && line?.cycles == 212)
        let next = rec.add(reading(), groups: nil, at: Date(timeIntervalSince1970: t0 + 120))
        #expect(next?.batHealth == nil)   // a PC without a battery, or no read that minute: nothing, never 0
    }

    /// The pressure alert names the biggest group that is not Windows' own.
    @Test func theBiggestGroupLeavesWindowsOut() {
        let b = WinHistoryRecorder.biggest(["system": 9, "browsers": 2.5, "claude": 1, "nonsense": 50], of: 16 << 30)
        #expect(b?.group == .browsers && b?.bytes == UInt64(2.5 * 1_073_741_824))
        #expect(WinHistoryRecorder.biggest(["system": 9], of: 16 << 30) == nil)
    }

    /// The laptop on 2026-12-24 at 21:58: 15 GB in use, held by memory no list of programs counts, and the notice said "Biggest now: Claude 269 MB".
    @Test func noGroupIsNamedForMemoryItDoesNotHold() {
        let laptop: UInt64 = 16_904_912_896
        #expect(WinHistoryRecorder.biggest(["apps": 0.05, "claude": 0.263, "pythonAI": 0.02, "system": 0.07], of: laptop) == nil)
        #expect(WinHistoryRecorder.biggest(["claude": 1.57], of: laptop) == nil)
        #expect(WinHistoryRecorder.biggest(["claude": 1.58], of: laptop)?.group == .claude, "a tenth of the 15.7 GB")
    }

    @Test func groupsGoToTheLogInGBByTheirRawName() {
        let groups = [GroupSummary(group: .browsers, bytes: 2 << 30, items: []),
                      GroupSummary(group: .system, bytes: 1 << 29, items: [])]
        #expect(WinHistoryRecorder.groupGB(groups) == ["browsers": 2, "system": 0.5])
    }
}
