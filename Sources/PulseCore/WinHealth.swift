import Foundation

/// The Mac health check (T33) on Windows (T51): the same six rows and four states (`HealthCheck.Status`), each judged
/// from what Windows itself reports without admin rights or the network (PLAN.md "T51 Health check on Windows").
/// Free space uses the Mac's rule as it is (`HealthCheck.space`); the other rows have Windows' own facts, judged here.
public enum WinHealth {
    // MARK: Disk health

    /// What the system disk's own driver says: its verdict and, for an NVMe disk, how much of its rated life is left.
    public struct Disk: Sendable, Equatable {
        public var smart: HealthCheck.Smart
        /// 100 less the NVMe log's Percentage Used, never below 0 (the field may pass 100 when the rated life is spent).
        /// Windows Settings shows the same number as "Estimated remaining life".
        public var lifeLeft: Int?

        public init(smart: HealthCheck.Smart, lifeLeft: Int?) {
            self.smart = smart
            self.lifeLeft = lifeLeft
        }
    }

    /// The NVMe SMART / Health Information log (page 02h, NVMe base spec 5.16.1.3) as the storage driver returns it.
    /// Byte 0 is the Critical Warning bit field the disk itself sets (spare below its threshold, temperature, reliability
    /// degraded, read-only, backup power): any bit set is the disk reporting a fault. Byte 5 is Percentage Used.
    /// Measured 2026-11-28 on the laptop's Micron 2400: critical 0, spare 100 %, used 8 %.
    public static func disk(nvmeLog log: [UInt8]) -> Disk? {
        guard log.count >= 6 else { return nil }
        return Disk(smart: log[0] == 0 ? .verified : .failing, lifeLeft: max(0, 100 - Int(log[5])))
    }

    /// A SATA disk's verdict from IOCTL_STORAGE_PREDICT_FAILURE's PredictFailure field: non-zero = failure predicted.
    public static func disk(predictFailure: UInt32) -> Disk {
        Disk(smart: predictFailure == 0 ? .verified : .failing, lifeLeft: nil)
    }

    // MARK: Battery

    /// Windows gives no verdict on the battery (macOS's "service recommended" has no Windows twin), so the row judges
    /// the share of its design capacity a full charge holds: below 80 % it is worn - the line Apple's service rule and
    /// laptop makers' warranties draw (an Apple battery is "designed to retain up to 80 %" at its rated cycles).
    public static let batteryWornBelow = 80.0

    /// FullChargedCapacity ÷ DesignedCapacity from IOCTL_BATTERY_QUERY_INFORMATION, capped at 100 as the Mac's card
    /// caps it. nil when either is 0 (the driver does not know) or the capacities are relative (BATTERY_CAPACITY_RELATIVE,
    /// where both are a scale, not mWh). Measured 2026-11-28 on the laptop: 33,434 of 47,997 mWh = 69.7 %.
    public static func batteryPercent(designed: UInt32, fullCharged: UInt32, relative: Bool) -> Double? {
        guard !relative, designed > 0, fullCharged > 0 else { return nil }
        return min(Double(fullCharged) / Double(designed) * 100, 100)
    }

    public static func batteryStatus(percent: Double?) -> HealthCheck.Status {
        guard let percent else { return .unknown }
        return percent < batteryWornBelow ? .attention : .good
    }

    /// BATTERY_INFORMATION.CycleCount: 0 means the battery does not count them (the laptop's says 0), never "no cycles".
    public static func cycles(_ count: UInt32) -> Int? { count == 0 ? nil : Int(count) }

    // MARK: Backup

    public enum Backup: Sendable, Equatable {
        /// Neither Windows Backup's OneDrive folders nor File History is set up (the laptop, 2026-11-28).
        case notSetUp
        /// Windows Backup keeps this many of the three folders it offers (Desktop, Documents, Pictures) in OneDrive.
        case oneDrive(folders: Int)
        /// File History has a configuration, but its last backup's date is not read: unknown, never "backed up".
        case fileHistory
    }

    /// The three folders Windows Backup offers to keep in OneDrive.
    public static let backupFolders = 3

    /// How many of `folders` (the Desktop, Documents and Pictures paths as Windows resolves them) lie inside one of the
    /// signed-in OneDrive accounts' folders: Windows Backup moves a backed-up folder there ("Known Folder Move").
    public static func foldersInOneDrive(_ folders: [String], oneDriveRoots: [String]) -> Int {
        func normal(_ path: String) -> String {
            var p = path.replacingOccurrences(of: "/", with: "\\").lowercased()
            while p.hasSuffix("\\") { p.removeLast() }
            return p
        }
        let roots = oneDriveRoots.map(normal).filter { !$0.isEmpty }
        return folders.map(normal).filter { folder in roots.contains { folder == $0 || folder.hasPrefix($0 + "\\") } }.count
    }

    /// All three folders in OneDrive is a backup; File History, set up, is one whose date is not read; some folders in
    /// OneDrive and no File History leave the rest unprotected.
    public static func backup(foldersInOneDrive: Int, fileHistory: Bool) -> Backup {
        if foldersInOneDrive >= backupFolders { return .oneDrive(folders: backupFolders) }
        if fileHistory { return .fileHistory }
        return foldersInOneDrive > 0 ? .oneDrive(folders: foldersInOneDrive) : .notSetUp
    }

    public static func status(_ backup: Backup?) -> HealthCheck.Status {
        switch backup {
        case .oneDrive(let folders): folders >= backupFolders ? .good : .attention
        case .notSetUp: .attention
        case .fileHistory, nil: .unknown
        }
    }

    // MARK: Windows Update

    /// One update Windows Update's last search left in its local store (IUpdateSearcher with Online off: no network).
    public struct Update: Sendable, Equatable {
        public var title: String
        /// IUpdate.AutoSelectOnWebSites: Windows installs it by itself (security, quality, important). Off for what
        /// Settings lists under "Optional updates" (drivers, previews).
        public var automatic: Bool
        public var categories: [String]

        public init(title: String, automatic: Bool, categories: [String]) {
            self.title = title
            self.automatic = automatic
            self.categories = categories
        }
    }

    /// Windows Update's "Definition Updates" category id (language-independent; the laptop's Defender update carries it).
    public static let definitionCategory = "e0789628-ce08-4437-be74-2495b842f43b"

    public struct Updates: Sendable, Equatable {
        /// Updates Windows installs by itself and has not yet: the fixes the Mac's row calls waiting.
        public var waiting: [String]
        /// Settings' "Optional updates": offered, not required.
        public var optional: [String]
        /// When Windows Update's last search succeeded (IAutomaticUpdatesResults.LastSearchSuccessDate).
        public var checked: Date?
        /// Updates are installed and wait for a restart (ISystemInformation.RebootRequired); nil = not read.
        public var restart: Bool?

        public init(waiting: [String], optional: [String], checked: Date?, restart: Bool?) {
            self.waiting = waiting
            self.optional = optional
            self.checked = checked
            self.restart = restart
        }
    }

    /// Defender's security intelligence updates are left out: they come several times a day and Defender installs them
    /// itself within hours, so the row would always read "needs attention" (the laptop had one waiting, 2026-11-28);
    /// Windows Security warns on its own when they fall behind.
    public static func updates(_ list: [Update], checked: Date?, restart: Bool?) -> Updates {
        var result = Updates(waiting: [], optional: [], checked: checked, restart: restart)
        for update in list where !update.categories.contains(where: { $0.lowercased() == definitionCategory }) {
            if update.automatic { result.waiting.append(update.title) } else { result.optional.append(update.title) }
        }
        return result
    }

    public static func status(_ updates: Updates?) -> HealthCheck.Status {
        guard let updates else { return .unknown }
        return updates.waiting.isEmpty && updates.restart != true ? .good : .attention
    }

    /// An OLE Automation date (VT_DATE: days since 1899-12-30, the fraction the time of day) as a Date, read as UTC,
    /// which is how Windows Update keeps its dates. nil for 0, Windows Update's "never".
    public static func date(oleAutomation days: Double) -> Date? {
        guard days > 0, days.isFinite else { return nil }
        return Date(timeIntervalSince1970: (days - 25_569) * 86_400)
    }
}
