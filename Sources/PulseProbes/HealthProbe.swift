import Foundation
import IOKit.ps
import PulseCore

/// Reads the health check's facts (T33). Each read is separate, so the page fills a row as soon as its fact arrives and
/// a slow one (the login list waits for System Events) holds back only its own row. Nothing here runs unless the page
/// is open: no timer, no steady cost.
public enum HealthProbe {
    /// The boot volume's S.M.A.R.T. verdict, from `diskutil info -plist /` (61 ms measured 2026-11-18). nil when
    /// diskutil does not answer.
    public static func smart() -> HealthCheck.Smart? {
        let r = Subprocess.run("/usr/sbin/diskutil", ["info", "-plist", "/"], timeout: 15)
        guard r.succeeded else { return nil }
        return HealthCheck.smart(diskutilPlist: Data(r.stdout.utf8))
    }

    /// macOS's own battery verdict (`HealthCheck.batteryNeedsService`); nil without a battery or when unreadable.
    public static func batteryNeedsService() -> Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return HealthCheck.batteryNeedsService(health: d[kIOPSBatteryHealthKey] as? String,
                                                   condition: d["BatteryHealthCondition"] as? String)  // not words: IOKit's key
        }
        return nil
    }

    static let timeMachinePrefs = "/Library/Preferences/com.apple.TimeMachine.plist"

    /// Whether Time Machine is set up and when it last finished. `tmutil destinationinfo` needs no admin and no Full Disk
    /// Access (measured 2026-11-18); the date comes from Time Machine's preferences, which may be private — then
    /// `.dateUnknown`.
    public static func backup() -> HealthCheck.Backup? {
        let r = Subprocess.run("/usr/bin/tmutil", ["destinationinfo"], timeout: 15)
        // With nothing set up tmutil exits 0 and says so on stdout (macOS 26.6.2). A failed tmutil is unknown, not "set up".
        guard r.succeeded else { return nil }
        if !HealthCheck.backupConfigured(destinationInfo: r.stdout) { return .notSetUp }
        guard let data = FileManager.default.contents(atPath: timeMachinePrefs),
              let date = HealthCheck.lastBackup(timeMachinePlist: data) else { return .dateUnknown }
        return .last(date)
    }

    static let softwareUpdatePrefs = "/Library/Preferences/com.apple.SoftwareUpdate.plist"

    /// What macOS's own last check found waiting; never asks Apple's servers (Steinra has no network).
    public static func updates() -> HealthCheck.Updates? {
        guard let data = FileManager.default.contents(atPath: softwareUpdatePrefs) else { return nil }
        return HealthCheck.updates(softwareUpdatePlist: data, running: ProcessInfo.processInfo.operatingSystemVersion)
    }
}
