import PulseCore

/// The health check's sentences on Windows (T51), from `WinHealth`'s facts. Where the Mac's row says the same thing
/// (free space, the disk's verdict, waiting updates, the summary) `HealthWords` is used; a fact that could not be read
/// says so, never the good case.
public enum WinHealthWords {
    /// The disk's verdict, then Windows Settings' "Estimated remaining life" when the disk reports it.
    public static func disk(_ d: WinHealth.Disk?) -> String {
        guard let d else { return t(.healthNotRead) }
        let verdict = HealthWords.smart(d.smart)
        guard let life = d.lifeLeft else { return verdict }
        return verdict + "\n" + tf(.healthSmartLifeWindows, ["percent": Format.percent(Double(life))])
    }

    /// T287: on or off, and what it would give while it is off.
    public static func compression(_ state: WinCompression?) -> String {
        switch state {
        case .on: t(.compressionOn)
        case .off: t(.compressionOff) + "\n" + t(.compressionWhy)
        case nil: t(.healthNotRead)
        }
    }

    /// The share of design capacity a full charge holds, why a low one matters, and the cycle count when it is kept.
    public static func battery(percent: Double?, cycles: Int?) -> String {
        var lines: [String] = []
        if let percent {
            lines.append(tf(.healthBatteryCapacityWindows, ["percent": Format.percent(percent)]))
            if WinHealth.batteryStatus(percent: percent) == .attention {
                lines.append(tf(.healthBatteryWornWindows, ["limit": Format.percent(WinHealth.batteryWornBelow)]))
            }
        }
        if let cycles { lines.append(tf(.batteryCycles, ["count": numberText(cycles)])) }
        return lines.isEmpty ? t(.healthNotRead) : lines.joined(separator: "\n")
    }

    public static func backup(_ b: WinHealth.Backup?) -> String {
        switch b {
        case .notSetUp: t(.healthBackupNoneWindows)
        case .oneDrive(let folders) where folders >= WinHealth.backupFolders: t(.healthBackupOneDriveWindows)
        case .oneDrive(let folders): tf(.healthBackupOneDrivePartWindows, ["count": numberText(folders)])
        case .fileHistory: t(.healthBackupFileHistoryWindows)
        case nil: t(.healthNotRead)
        }
    }

    /// The Mac row's lines (waiting, or none), a pending restart, Settings' optional updates and the last check's day.
    public static func updates(_ u: WinHealth.Updates?) -> String {
        guard let u else { return t(.healthUpdatesUnknownWindows) }
        var lines: [String] = []
        if u.restart == true { lines.append(t(.healthUpdatesRestartWindows)) }
        lines.append(!u.waiting.isEmpty ? tf(.healthUpdatesWaiting, ["names": Format.list(u.waiting)]) : t(u.isWhole || u.restart == true && !u.partly ? .healthUpdatesNone : .healthNotRead))
        if !u.optional.isEmpty { lines.append(tf(.healthUpdatesOptionalWindows, ["names": Format.list(u.optional)])) }
        // Without a look there is no day to name, and "none waits" alone would sound sure.
        if u.checked != nil || u.waiting.isEmpty { lines.append(tf(.healthUpdatesCheckedWindows, ["date": u.checked.map { Format.day($0) } ?? "\u{2014}"])) }
        return lines.joined(separator: "\n")
    }

    /// "—" for counts that could not be read (a startup place refused), as the Mac's row shows them.
    public static func login(on: Int?, off: Int?) -> String {
        tf(.healthLoginFactsWindows, ["on": on.map { numberText($0) } ?? "—", "off": off.map { numberText($0) } ?? "—"])
    }
}
