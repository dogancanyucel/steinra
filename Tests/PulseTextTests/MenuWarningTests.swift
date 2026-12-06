import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T24 (owner, 2026-11-14: "warning colour"): the menu bar label and its preview warn while an alert condition holds.
@Suite struct MenuWarningTests {
    init() { English.use() }

    let gb: UInt64 = 1_000_000_000

    @Test func reasonsComeFromTheAlertKindsMostUrgentFirst() {
        #expect(WarningReason.current(holding: [.jobTime, .disk, .pressure], hot: true) == [.pressure, .disk, .job, .heat])
        #expect(WarningReason.current(holding: [.jobMemory, .jobTime], hot: false) == [.job])
        #expect(WarningReason.current(holding: [], hot: true) == [.heat])
        #expect(WarningReason.current(holding: [], hot: false).isEmpty)
    }

    /// The preview's warning row sent a full disk to Windows' Storage settings while Overview's card opened Steinra's
    /// own Clean up disk (T113 part 12): one rule now, the alerts' own pages (a toast for the same condition opens there).
    @Test func eachReasonsActionOpensTheAlertsOwnPage() {
        #expect(WarningReason.disk.page == .disk)
        #expect(WarningReason.pressure.page == .freeUp)
        #expect(WarningReason.job.page == .jobs && WarningReason.heat.page == .jobs)
        #expect(WarningReason.disk.page == WinToast.page(for: .disk))
        #expect(WarningReason.pressure.page == WinToast.page(for: .pressure))
        #expect(WarningReason.job.page == WinToast.page(for: .jobTime))
    }

    @Test func aTestAlertIsNeverAWarning() {
        #expect(WarningReason.current(holding: [.selftest], hot: false).isEmpty)
    }

    #if canImport(Darwin)
    /// macOS's own signal, not a degree line: "Fair" is what this M5 shows at 97 °C under a render.
    @Test func onlySeriousOrCriticalThermalStateIsHot() {
        #expect(!WarningReason.isHot(.nominal))
        #expect(!WarningReason.isHot(.fair))
        #expect(WarningReason.isHot(.serious))
        #expect(WarningReason.isHot(.critical))
    }
    #endif

    /// The label follows the condition, not the notification: during the hour's cooldown nothing rings, but the disk is
    /// still low and the label must stay red.
    @Test func holdingFollowsTheConditionThroughTheCooldown() {
        var e = AlertEngine()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let low = AlertInput(pressure: .normal, diskFree: 10 * gb, diskTotal: 100 * gb)
        #expect(e.evaluate(low, now: t0).count == 1)
        #expect(e.holding == [.disk])
        #expect(e.evaluate(low, now: t0.addingTimeInterval(60)).isEmpty)     // no second notification
        #expect(e.holding == [.disk])                                          // still red
        _ = e.evaluate(AlertInput(pressure: .normal, diskFree: 50 * gb, diskTotal: 100 * gb), now: t0.addingTimeInterval(120))
        #expect(e.holding.isEmpty)
    }

    /// Red pressure counts only after the alert's own 30 s, so a one-sample spike does not paint the menu bar.
    @Test func pressureHoldsOnlyAfterTheAlertsRedStreak() {
        var e = AlertEngine()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        _ = e.evaluate(AlertInput(pressure: .critical), now: t0)
        #expect(e.holding.isEmpty)
        _ = e.evaluate(AlertInput(pressure: .critical), now: t0.addingTimeInterval(AlertEngine.redSeconds))
        #expect(e.holding == [.pressure])
    }

    @Test func aWarningChangesTheLabelSoItRedraws() {
        let plain = MenuLabel(memory: nil)
        #expect(MenuLabel(memory: nil, warnings: [.disk]) != plain)
        #expect(MenuLabel(memory: nil, warnings: []) == plain)
    }

    @Test func everyReasonFitsOneShortLine() {
        for r in WarningReason.allCases { #expect(r.text.count <= 20, "\(r): \(r.text)") }
        // The percent is Foundation's, one token: "15%", Turkish "%15", French "15 %" with its no-break space.
        #expect(WarningReason.disk.text == "Disk under 15% free")
    }
}
