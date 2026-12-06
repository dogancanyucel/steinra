import Foundation
import PulseCore

/// The health check's sentences, written from `HealthCheck`'s facts (T33). A fact that could not be read says so — it is
/// never worded as the good case.
public enum HealthWords {
    public static func space(free: UInt64, total: UInt64) -> String {
        tf(.healthSpaceFacts, ["free": Format.diskBytes(free), "total": Format.diskBytes(total)])
    }

    public static func smart(_ s: HealthCheck.Smart?) -> String {
        switch s {
        case .verified: t(.healthSmartVerified)
        case .failing: t(.healthSmartFailing)
        case .notReported: t(.healthSmartUnknown)
        case nil: t(.healthNotRead)
        }
    }

    /// macOS's verdict first, then the numbers the Overview's battery card shows.
    public static func battery(needsService: Bool?, health: Double?, cycles: Int?, designCycles: Int?) -> String {
        let verdict: String? = switch needsService {
        case false: t(.healthBatteryNormal)
        case true: t(.healthBatteryService)
        case nil: nil
        }
        let healthText = health.map { tf(.batteryHealth, ["percent": Format.percent($0)]) }
        let cycleText = cycles.map { count in
            designCycles.map { tf(.batteryCyclesOf, ["count": numberText(count), "design": numberText($0)]) }
                ?? tf(.batteryCycles, ["count": numberText(count)])
        }
        let numbers = [healthText, cycleText].compactMap { $0 }.joined(separator: " · ")
        let lines = [verdict, numbers.isEmpty ? nil : numbers].compactMap { $0 }
        return lines.isEmpty ? t(.healthNotRead) : lines.joined(separator: "\n")
    }

    public static func backup(_ b: HealthCheck.Backup?, now: Date) -> String {
        switch b {
        case .notSetUp: return t(.healthBackupNone)
        case .last(let date):
            if HealthCheck.status(b, now: now) == .attention {
                return tf(.healthBackupStale, ["date": Format.day(date), "days": numberText(HealthCheck.backupStaleDays)])
            }
            return tf(.healthBackupLast, ["date": Format.day(date)])
        case .dateUnknown: return t(.healthBackupDateUnknown)
        case nil: return t(.healthNotRead)
        }
    }

    public static func updates(_ u: HealthCheck.Updates?) -> String {
        guard let u else { return t(.healthUpdatesUnknown) }
        var lines = [u.waiting.isEmpty ? t(.healthUpdatesNone) : tf(.healthUpdatesWaiting, ["names": Format.list(u.waiting)])]
        if !u.upgrades.isEmpty { lines.append(tf(.healthUpdatesUpgrade, ["names": Format.list(u.upgrades)])) }
        if let checked = u.checked { lines.append(tf(.healthUpdatesChecked, ["date": Format.day(checked)])) }
        return lines.joined(separator: "\n")
    }

    // MARK: T79 — App Store, Homebrew, macOS support

    public static func appStore(_ a: UpdateChannels.AppStore?) -> String {
        guard let a else { return t(.healthAppStoreUnknown) }
        var lines = [a.waiting == 0 ? t(.healthUpdatesNone) : tf(.healthAppStoreWaiting, ["count": numberText(a.waiting)])]
        if let checked = a.checked { lines.append(tf(.healthAppStoreChecked, ["date": Format.day(checked)])) }
        return lines.joined(separator: "\n")
    }

    public static func homebrew(_ h: UpdateChannels.Homebrew?) -> String {
        switch h {
        case .outdated(let names) where names.isEmpty: return t(.healthUpdatesNone)
        case .outdated(let names):
            return tf(.healthBrewOutdated, ["count": numberText(names.count), "names": shortList(names)]) + "\n"
                + tf(.healthBrewHow, ["command": UpdateChannels.upgradeCommand])
        case .listMissing: return tf(.healthBrewListMissing, ["command": UpdateChannels.updateCommand])
        case .notInstalled, nil: return t(.healthNotRead)
        }
    }

    /// The first `UpdateChannels.namesShown` names, the rest as "+N" (no words, so no plural to translate).
    static func shortList(_ names: [String]) -> String {
        let shown = Format.list(Array(names.prefix(UpdateChannels.namesShown)))
        let rest = names.count - UpdateChannels.namesShown
        return rest > 0 ? shown + " +" + numberText(rest) : shown
    }

    /// Whether Apple likely still fixes this macOS (versions in plain digits, as macOS names itself in every language), then where this Mac can move — or, past support with nowhere to
    /// move, what is left to do.
    public static func support(_ s: UpdateChannels.Support, upgrades: [String]) -> String {
        let ended = UpdateChannels.status(s) == .attention
        var lines = [ended ? tf(.healthSupportEnded, ["newest": String(s.newest), "version": String(s.running)])
                           : tf(.healthSupportFixed, ["version": String(s.running)])]
        if !upgrades.isEmpty { lines.append(tf(.healthSupportCanMove, ["names": Format.list(upgrades)])) }
        else if ended { lines.append(t(.healthSupportNoMove)) }
        return lines.joined(separator: "\n")
    }

    /// "—" for a count that could not be read (the login list needs System Events; launchd's disabled list may fail).
    public static func login(apps: Int?, helpers: Int?) -> String {
        tf(.healthLoginFacts, ["apps": apps.map { numberText($0) } ?? "—", "helpers": helpers.map { numberText($0) } ?? "—"])
    }

    public static func summary(attention: Int) -> String {
        attention == 0 ? t(.healthSummaryClear) : tf(.healthSummaryCount, ["count": numberText(attention)])
    }

    /// What VoiceOver says for a row's state; an `info` row has none.
    public static func status(_ s: HealthCheck.Status) -> String? {
        switch s {
        case .good: t(.healthStatusGood)
        case .attention: t(.healthStatusAttention)
        case .unknown: t(.healthStatusUnknown)
        case .info: nil
        }
    }

}
