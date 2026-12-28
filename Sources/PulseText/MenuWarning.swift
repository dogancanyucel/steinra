import Foundation
import PulseCore

/// Why the menu bar label turns red and the menu bar preview shows a warning row (owner, 2026-11-14, T24: "warning
/// colour"). Memory, disk and job reasons are the alert rules' own conditions (`AlertEngine.holding`) — one rule, no
/// second threshold. Heat is macOS's own thermal state, not a temperature line: this M5 sat at 97 °C under a render with
/// thermal state "Fair" (seen 2026-11-14), so a degree threshold would be red through every render; `.serious` and
/// `.critical` are when macOS starts slowing the chip.
public enum WarningReason: String, CaseIterable, Sendable, Comparable {
    case pressure, disk, job, heat

    /// One line each beside the preview's button (~140 pt at 11 pt semibold: longer texts wrapped mid-phrase,
    /// "15 / % free", in the first draw). The space before "%" is non-breaking for the same reason.
    public var text: String {
        switch self {
        case .pressure: t(.warningPressure)
        case .disk: tf(.warningDisk, ["percent": percentText(Int(AlertEngine.diskFreeFraction * 100))])
        case .job: t(.warningJob)
        case .heat: t(.warningHeat)
        }
    }

    /// The Windows page its one action opens, for the preview's warning row and Overview's why-is-it-slow card alike,
    /// as the Mac's `MenuPanel.act` and the alerts' toasts (`WinToast.page`) lead: memory to Free up memory (where
    /// Windows' Optimize is), a full disk to Clean up disk, a job or heat to My jobs.
    public var page: RailPage {
        switch self {
        case .pressure: .freeUp
        case .disk: .disk
        case .job, .heat: .jobs
        }
    }

    public static func < (a: Self, b: Self) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }

    #if canImport(Darwin)
    /// macOS's thermal state is Apple-only (T51); Windows reads its own heat signal and passes `current` a Bool.
    public static func isHot(_ state: ProcessInfo.ThermalState) -> Bool { state == .serious || state == .critical }
    #endif

    /// The reasons that hold now, most urgent first. A test alert (`selftest`) is never a reason.
    public static func current(holding: Set<AlertKind>, hot: Bool) -> [WarningReason] {
        var out: Set<WarningReason> = []
        for kind in holding {
            switch kind {
            case .pressure: out.insert(.pressure)
            case .disk: out.insert(.disk)
            case .jobMemory, .jobTime: out.insert(.job)
            // A leak is a one-off notice about one process (DECISIONS T43), not a condition the label keeps showing.
            case .selftest, .leak, .timedJob, .stuckReporter, .memoryWait, .systemCrash: break
            }
        }
        if hot { out.insert(.heat) }
        return out.sorted()
    }
}
