import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// The health check's reads, run against this machine (T51): each answers without admin rights. The laptop's facts on
/// 2026-11-28 are in PLAN.md "T51 Health check on Windows"; the checks here hold on any machine with a system disk.
@Suite struct HealthReadingsTests {
    @Test func systemDriveSpaceReads() throws {
        let space = try #require(HealthReadings.space())
        #expect(space.total > 0)
        #expect(space.free <= space.total)
    }

    /// The system disk is found by its volume, not assumed to be disk 0, and answers one of its two health queries.
    @Test func systemDiskAnswersItsHealthQuery() throws {
        #expect(HealthReadings.systemDiskNumber() != nil)
        let disk = try #require(HealthReadings.disk())
        #expect(disk.smart != .notReported)
        if let life = disk.lifeLeft { #expect((0...100).contains(life)) }
    }

    /// A battery device reads its capacities (a desktop reads `absent`, never nil).
    @Test func batteryReadsOrSaysThereIsNone() throws {
        let battery = try #require(HealthReadings.battery())
        if case .read(let percent, _) = battery, let percent { #expect(percent > 0 && percent <= 100) }
    }

    @Test func backupPlacesRead() {
        #expect(HealthReadings.backup() != nil)
    }

    /// The local search runs and Windows Update's last search date reads (1.7 s on the laptop).
    @Test func windowsUpdateLocalSearchRuns() throws {
        let updates = try #require(HealthReadings.updates())
        #expect(updates.checked != nil)
        #expect(updates.restart != nil)
    }

    @Test func loginCountsMatchTheStartupList() throws {
        try RunKeyLock.held {
            let counts = try #require(HealthReadings.login())
            let items = StartupItems.read().items
            #expect(counts.on + counts.off == items.count)
        }
    }
}
