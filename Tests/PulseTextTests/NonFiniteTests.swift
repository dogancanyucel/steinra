import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T202 (G8-6, G8-7/G7-7): a reading no whole number fits - NaN, infinite, or a size past Int64 from a scan log any
/// program can write - is shown as unknown, never handed to `Int(_:)`, which ends the app.
@Suite struct NonFiniteTests {
    init() { English.use() }

    @Test func aPercentNoNumberFitsIsADash() {
        for bad in [Double.nan, .infinity, -.infinity, 1e300] {
            #expect(Format.percent(bad) == "—")
        }
        #expect(Format.percent(72.4) == "72%")
        #expect(wholeNumber(.nan) == nil && wholeNumber(2.5) == 3 && wholeNumber(-1e16) == nil)
    }

    @Test func theMenuLabelDrawsAnUnreadableProcessorAsADash() {
        let label = MenuLabel(usedBytes: 8 << 30, totalBytes: 16 << 30, level: .unknown, cpuPercent: .nan, gpuPercent: .infinity)
        #expect(label.cpu.contains("—"), "\(label.cpu)")
    }

    @Test func aColumnCountFromAZeroWidthIsOne() {
        #expect(LanguageMenu.columns(width: 600, minimum: 0, gap: 0) == 1)
        #expect(LanguageMenu.columns(width: .nan, minimum: 120, gap: 8) == 1)
        #expect(LanguageMenu.columns(width: 600, minimum: 120, gap: 8) == 4)
    }

    /// T196: the clean-up idea's "N% is free now" took its share from the minute log, which any program can write, and a
    /// share no whole number fits ended the app with the report page open.
    @Test func aFreeShareNoWholeNumberFitsReadsAsUnread() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var minute = MinuteRecord(t: now.timeIntervalSince1970 - 60)
        minute.diskFree = 1e300
        minute.diskTotal = 1
        let scan = DiskScanRecord(t: now.timeIntervalSince1970 - 86_400, bytes: ["npm": 7], tickedBytes: 40_000_000_000)
        let report = WeeklyReportBuilder.build(now: now, records: [minute], scans: [scan], alerts: [])
        let idea = try #require(report.ideas.first { $0.id == "disk:caches" })
        #expect(idea.counter(.mac) == t(.ideaCachesCounterUnread))
    }

    /// A scan line whose size is past Int64 is left out of the change, and the report is still built.
    @Test func aScanSizePastInt64IsNoChange() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = DiskScanRecord(t: now.timeIntervalSince1970 - 2 * 86_400, bytes: ["derivedData": 1, "npm": 5], tickedBytes: 0)
        let new = DiskScanRecord(t: now.timeIntervalSince1970 - 86_400, bytes: ["derivedData": .max, "npm": 7], tickedBytes: 0)
        let report = WeeklyReportBuilder.build(now: now, records: [], scans: [old, new], alerts: [])
        #expect(report.disk.scanGrowth == ["npm": 2])
    }
}
