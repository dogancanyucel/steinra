import Foundation

/// The Mac health check (T33, owner 2026-11-17 "Mac health check"): six read-only facts, each judged here
/// and worded by PulseText, each row with a button to the place macOS fixes it. Steinra changes nothing on this page —
/// no "fix all", no admin, no network (the update row reads what macOS's own last check left on disk).
public enum HealthCheck {
    /// How a row reads. `unknown` is never folded into `good`: a fact that could not be read is not a healthy one.
    public enum Status: Sendable, Equatable {
        case good
        /// A fact with no right or wrong answer (how many apps open at login).
        case info
        case attention
        case unknown
    }

    // MARK: Free space

    /// Below these fractions of the disk free, the row and the Overview's Disk card turn amber and red — one rule for
    /// both (they were typed into the card alone before T33).
    public static let spaceAttention = 0.25
    /// The low-disk alert's line (the owner's default, 2026-11-12): the red the Overview's card turns is the moment the
    /// alert rings. One number; it was typed twice (T39 section 4).
    public static var spaceDanger: Double { AlertEngine.diskFreeFraction }

    public static func space(free: UInt64, total: UInt64) -> Status {
        guard total > 0 else { return .unknown }
        return Double(free) / Double(total) < spaceAttention ? .attention : .good
    }

    // MARK: Disk health

    /// The disk's own S.M.A.R.T. verdict as `diskutil info -plist /` gives it (measured 2026-11-18 on this M5:
    /// "Verified" for the internal APFS disk, 61 ms).
    public enum Smart: Sendable, Equatable {
        case verified
        case failing
        /// An external or virtual disk that does not report it, or a plist without the key.
        case notReported
    }

    public static func smart(diskutilPlist data: Data) -> Smart? {
        guard let d = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        switch d["SMARTStatus"] as? String {
        case "Verified": return .verified  // not words: diskutil's value
        case "Failing": return .failing  // not words: diskutil's value
        default: return .notReported
        }
    }

    public static func status(_ smart: Smart?) -> Status {
        switch smart {
        case .verified: .good
        case .failing: .attention
        case .notReported, nil: .unknown
        }
    }

    // MARK: Battery

    /// macOS's own verdict on the battery, from the power-source list (`IOPSCopyPowerSourcesInfo`). Measured
    /// 2026-11-18 on this M5 with Settings showing "Condition: Normal": `BatteryHealth` "Good",
    /// `BatteryHealthCondition` empty. Anything else is macOS saying the battery needs service.
    public static func batteryNeedsService(health: String?, condition: String?) -> Bool? {
        guard let health else { return nil }
        return health != "Good" || !(condition ?? "").isEmpty  // not words: IOKit's value
    }

    public static func batteryStatus(needsService: Bool?) -> Status {
        switch needsService {
        case false: .good
        case true: .attention
        case nil: .unknown
        }
    }

    // MARK: Backup

    public enum Backup: Sendable, Equatable {
        /// `tmutil destinationinfo` says "No destinations configured" (this Mac, 2026-11-18).
        case notSetUp
        case last(Date)
        /// Set up, but no backup date could be read (the preferences file is private without Full Disk Access, or its
        /// shape changed): unknown, never "never backed up".
        case dateUnknown
    }

    /// Time Machine itself warns when no backup finished for this many days.
    public static let backupStaleDays = 10

    public static func status(_ backup: Backup?, now: Date) -> Status {
        switch backup {
        case .notSetUp: return .attention
        case .last(let date): return now.timeIntervalSince(date) > Double(backupStaleDays) * 86_400 ? .attention : .good
        case .dateUnknown, nil: return .unknown
        }
    }

    /// `tmutil destinationinfo`'s answer when nothing is set up. Any other answer means at least one destination.
    public static func backupConfigured(destinationInfo text: String) -> Bool {
        !text.contains("No destinations configured")  // not words: tmutil's own output
    }

    /// The newest backup in `/Library/Preferences/com.apple.TimeMachine.plist`: each destination keeps a
    /// `SnapshotDates` list. Not measured on this Mac (no Time Machine set up, 2026-11-18): any other shape gives nil.
    public static func lastBackup(timeMachinePlist data: Data) -> Date? {
        guard let d = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let destinations = d["Destinations"] as? [[String: Any]] else { return nil }
        return destinations.flatMap { ($0["SnapshotDates"] as? [Date]) ?? [] }.max()
    }

    // MARK: Software Update

    public struct Updates: Sendable, Equatable {
        /// Updates within this Mac's macOS version, Safari and the like: the fixes macOS asks to install.
        public var waiting: [String]
        /// A newer major macOS: offered, not required — staying on a version is the owner's choice.
        public var upgrades: [String]
        /// When macOS last checked, as it recorded it.
        public var checked: Date?
        /// The major versions of `upgrades` (27 for "macOS 27.2.1"): what this Mac can move to (T79's support row).
        public var upgradeMajors: [Int] = []
    }

    /// Reads `/Library/Preferences/com.apple.SoftwareUpdate.plist`, which macOS's own background check writes
    /// (world-readable; measured 2026-11-18: "macOS Tahoe 26.7.3", "macOS 27.2.1" and "Safari" 27.2 waiting on 26.6.2).
    /// A macOS entry at or below the running version is left out: the list keeps it until the next check.
    public static func updates(softwareUpdatePlist data: Data, running: OperatingSystemVersion) -> Updates? {
        guard let d = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let list = d["RecommendedUpdates"] as? [[String: Any]] else { return nil }
        var result = Updates(waiting: [], upgrades: [], checked: nil)
        for entry in list {
            guard let name = entry["Display Name"] as? String else { continue }  // not words: the plist's key
            let isMacOS = (entry["MobileSoftwareUpdate"] as? Bool) == true
            guard isMacOS, let version = (entry["Display Version"] as? String).flatMap(Self.version) else {  // not words: the plist's key
                result.waiting.append(name)
                continue
            }
            if !newer(version, than: running) { continue }
            if version.majorVersion > running.majorVersion {
                result.upgrades.append(name)
                result.upgradeMajors.append(version.majorVersion)
            } else {
                result.waiting.append(name)
            }
        }
        let dates = ["LastSuccessfulDate", "LastFullSuccessfulDate", "LastSuccessfulBackgroundMSUScanDate"]
        result.checked = dates.compactMap { d[$0] as? Date }.max()
        return result
    }

    public static func status(_ updates: Updates?, now: Date = Date()) -> Status {
        guard let updates else { return .unknown }
        return !updates.waiting.isEmpty ? .attention : UpdateChannels.isRecent(updates.checked, now: now) ? .good : .unknown
    }

    static func version(_ text: String) -> OperatingSystemVersion? {
        let parts = text.split(separator: ".").map { Int($0) }
        guard let major = parts.first ?? nil, parts.allSatisfy({ $0 != nil }) else { return nil }
        return OperatingSystemVersion(majorVersion: major, minorVersion: parts.count > 1 ? parts[1]! : 0,
                                      patchVersion: parts.count > 2 ? parts[2]! : 0)
    }

    static func newer(_ a: OperatingSystemVersion, than b: OperatingSystemVersion) -> Bool {
        (a.majorVersion, a.minorVersion, a.patchVersion) > (b.majorVersion, b.minorVersion, b.patchVersion)
    }

    /// The rows that ask for the owner's attention — the page's summary line.
    public static func attentionCount(_ statuses: [Status]) -> Int {
        statuses.filter { $0 == .attention }.count
    }

    /// The page's summary line.
    public enum Summary: Sendable, Equatable {
        /// A row that could need attention is still being read: no claim yet.
        case reading
        /// Nothing read needs attention; `allKnown` is false when a row could not be read, so the page does not show
        /// its all-clear seal over an unknown.
        case clear(allKnown: Bool)
        case attention(Int)
    }

    /// `statuses` are the rows read so far; `waiting` counts the rows still out that could need attention (the login
    /// row is information only and may wait minutes for System Events, so it is not waited for). The page used to say
    /// "Nothing needs your attention" under a green seal before any row had arrived (T39 section 2).
    public static func summary(_ statuses: [Status], waiting: Int) -> Summary {
        guard waiting == 0 else { return .reading }
        let attention = attentionCount(statuses)
        return attention > 0 ? .attention(attention) : .clear(allKnown: !statuses.contains(.unknown))
    }
}
