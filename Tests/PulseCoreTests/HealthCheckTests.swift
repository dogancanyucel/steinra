import Foundation
import Testing
@testable import PulseCore

/// T33: the health check's rules — each fact judged, an unread fact never judged healthy.
@Suite struct HealthCheckTests {
    static func plist(_ object: Any) -> Data {
        try! PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
    }

    @Test func freeSpaceNeedsAttentionBelowAQuarter() {
        #expect(HealthCheck.space(free: 412, total: 1000) == .good)
        #expect(HealthCheck.space(free: 249, total: 1000) == .attention)
        #expect(HealthCheck.space(free: 250, total: 1000) == .good)
        #expect(HealthCheck.space(free: 0, total: 0) == .unknown)
    }

    @Test func smartIsReadFromDiskutil() {
        #expect(HealthCheck.smart(diskutilPlist: Self.plist(["SMARTStatus": "Verified", "Internal": true])) == .verified)
        #expect(HealthCheck.smart(diskutilPlist: Self.plist(["SMARTStatus": "Failing"])) == .failing)
        #expect(HealthCheck.smart(diskutilPlist: Self.plist(["SMARTStatus": "Not Supported"])) == .notReported)
        #expect(HealthCheck.smart(diskutilPlist: Self.plist(["Internal": false])) == .notReported)
        #expect(HealthCheck.smart(diskutilPlist: Data("not a plist".utf8)) == nil)
        #expect(HealthCheck.status(.verified) == .good)
        #expect(HealthCheck.status(.failing) == .attention)
        #expect(HealthCheck.status(HealthCheck.Smart.notReported) == .unknown)
        #expect(HealthCheck.status(HealthCheck.Smart?.none) == .unknown)
    }

    /// Measured 2026-11-18 on this M5: "Good" with an empty condition is what Settings shows as "Normal".
    @Test func batteryFollowsMacOSVerdict() {
        #expect(HealthCheck.batteryNeedsService(health: "Good", condition: "") == false)
        #expect(HealthCheck.batteryNeedsService(health: "Good", condition: nil) == false)
        #expect(HealthCheck.batteryNeedsService(health: "Poor", condition: "") == true)
        #expect(HealthCheck.batteryNeedsService(health: "Good", condition: "Check Battery") == true)
        #expect(HealthCheck.batteryNeedsService(health: nil, condition: nil) == nil)
        #expect(HealthCheck.batteryStatus(needsService: false) == .good)
        #expect(HealthCheck.batteryStatus(needsService: true) == .attention)
        #expect(HealthCheck.batteryStatus(needsService: nil) == .unknown)
    }

    @Test func backupIsJudgedByTimeMachinesTenDays() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(HealthCheck.status(.notSetUp, now: now) == .attention)
        #expect(HealthCheck.status(.last(now.addingTimeInterval(-9 * 86_400)), now: now) == .good)
        #expect(HealthCheck.status(.last(now.addingTimeInterval(-11 * 86_400)), now: now) == .attention)
        #expect(HealthCheck.status(.dateUnknown, now: now) == .unknown)
        #expect(HealthCheck.status(HealthCheck.Backup?.none, now: now) == .unknown)
    }

    @Test func tmutilsAnswerTellsWhetherTimeMachineIsSetUp() {
        #expect(!HealthCheck.backupConfigured(destinationInfo: "tmutil: No destinations configured.\n"))
        #expect(HealthCheck.backupConfigured(destinationInfo: "====\nName          : Backup\nKind          : Local\n"))
    }

    @Test func lastBackupIsTheNewestSnapshotOfAnyDestination() {
        let a = Date(timeIntervalSince1970: 1_900_000_000), b = Date(timeIntervalSince1970: 1_950_000_000)
        let file = Self.plist(["Destinations": [["SnapshotDates": [a]], ["SnapshotDates": [b, a]]]])
        #expect(HealthCheck.lastBackup(timeMachinePlist: file) == b)
        // This Mac's file with nothing set up (2026-11-18), and a shape not seen: no date, never a made-up one.
        #expect(HealthCheck.lastBackup(timeMachinePlist: Self.plist(["PreferencesVersion": 6])) == nil)
        #expect(HealthCheck.lastBackup(timeMachinePlist: Self.plist(["Destinations": [["SnapshotDates": []]]])) == nil)
    }

    /// The shape of this Mac's SoftwareUpdate.plist on 2026-11-18 (macOS 26.6.2).
    static func updatesFile(checked: Date) -> Data {
        plist([
            "LastSuccessfulDate": checked.addingTimeInterval(-3600),
            "LastSuccessfulBackgroundMSUScanDate": checked,
            "RecommendedUpdates": [
                ["Display Name": "Safari", "Display Version": "27.2", "Identifier": "Safari27.2TahoeAuto"],
                ["Display Name": "macOS Tahoe 26.7.3", "Display Version": "26.7.3", "MobileSoftwareUpdate": true],
                ["Display Name": "macOS 27.2.1", "Display Version": "27.2.1", "MobileSoftwareUpdate": true],
                ["Display Name": "macOS Tahoe 26.6.2", "Display Version": "26.6.2", "MobileSoftwareUpdate": true],
            ],
        ])
    }

    @Test func updatesSplitFixesFromAnUpgradeAndDropWhatIsInstalled() throws {
        let checked = Date(timeIntervalSince1970: 1_990_000_000)
        let running = OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 2)
        let u = try #require(HealthCheck.updates(softwareUpdatePlist: Self.updatesFile(checked: checked), running: running))
        #expect(u.waiting == ["Safari", "macOS Tahoe 26.7.3"])
        #expect(u.upgrades == ["macOS 27.2.1"])
        #expect(u.checked == checked)
        #expect(HealthCheck.status(u) == .attention)
        // Only an upgrade offered: nothing needs attention — staying on a major version is the owner's choice.
        let onlyUpgrade = HealthCheck.Updates(waiting: [], upgrades: ["macOS 27.2.1"], checked: checked)
        #expect(HealthCheck.status(onlyUpgrade, now: checked + 86_400) == .good)
        // T206: with the automatic check off, "no update is waiting" is macOS's word of its last look, however old.
        #expect(HealthCheck.status(onlyUpgrade, now: checked + 60 * 86_400) == .unknown)
        #expect(HealthCheck.status(.init(waiting: [], upgrades: [], checked: nil), now: checked) == .unknown)
        #expect(HealthCheck.status(HealthCheck.Updates?.none) == .unknown)
        #expect(HealthCheck.updates(softwareUpdatePlist: Self.plist(["LastResultCode": 0]), running: running) == nil)
    }

    @Test func versionsCompareByNumberNotByText() {
        let v = { HealthCheck.version($0)! }
        #expect(HealthCheck.newer(v("26.10"), than: v("26.9.1")))
        #expect(!HealthCheck.newer(v("26.6.2"), than: v("26.6.2")))
        #expect(HealthCheck.version("26.x") == nil)
    }

    /// The page said "Nothing needs your attention" under a green seal the moment it opened, before any row was read,
    /// and kept the seal over a row that could not be read.
    @Test func theSummaryWaitsForTheRowsAndNeverSealsAnUnknown() {
        #expect(HealthCheck.summary([], waiting: 5) == .reading)
        #expect(HealthCheck.summary([.good, .attention], waiting: 3) == .reading)
        #expect(HealthCheck.summary([.good, .good, .info], waiting: 0) == .clear(allKnown: true))
        #expect(HealthCheck.summary([.good, .unknown, .info], waiting: 0) == .clear(allKnown: false))
        #expect(HealthCheck.summary([.attention, .unknown, .attention], waiting: 0) == .attention(2))
    }

    @Test func onlyAttentionRowsAreCounted() {
        #expect(HealthCheck.attentionCount([.good, .attention, .unknown, .info, .attention]) == 2)
    }
}
