import Foundation

/// T79 (owner 2026-11-27, option B; PLAN.md "T79 feature scout"): what is out of date beyond macOS itself, read offline
/// from what macOS and Homebrew left on disk. Steinra itself makes no network call, so an app that updates itself from
/// its maker's server (Sparkle, vendor updaters) cannot be judged here. Update apps (owner, 2026-12-05) has Homebrew
/// fetch its list and install one package on the owner's press.
public enum UpdateChannels {
    // MARK: App Store

    public struct AppStore: Sendable, Equatable {
        /// Updates the App Store shows waiting — the number on its Dock icon.
        public var waiting: Int
        /// When the App Store last looked for updates.
        public var checked: Date?
    }

    /// Reads the App Store daemon's preferences (`com.apple.appstored`: `BadgeCount`, `LastUpdatesCheck`; measured
    /// 2026-11-27 on macOS 26.6.2: 0 and that morning). Without `BadgeCount` the count is unknown, never zero.
    public static func appStore(_ prefs: [String: Any]) -> AppStore? {
        guard let count = (prefs["BadgeCount"] as? NSNumber)?.intValue, count >= 0 else { return nil }
        return AppStore(waiting: count, checked: prefs["LastUpdatesCheck"] as? Date)
    }

    public static func status(_ a: AppStore?) -> HealthCheck.Status {
        guard let a else { return .unknown }
        return a.waiting > 0 ? .attention : .good
    }

    // MARK: Homebrew

    public enum Homebrew: Sendable, Equatable {
        /// No `brew` on this Mac: the row is left out.
        case notInstalled
        /// Homebrew's package list is not on disk: asking would make brew download it, and Steinra has no network.
        case listMissing
        /// What `brew upgrade` would update, by name (formulae, then casks). Empty = up to date.
        case outdated([String])
    }

    /// The names in `brew outdated --json=v2`'s answer; nil when it is not that shape.
    public static func outdated(brewJSON data: Data) -> [String]? {
        packages(brewJSON: data)?.map(\.name)
    }

    /// One thing `brew upgrade` would update (owner, 2026-12-05: the Mac updates apps too, as Windows does with winget).
    public struct Package: Sendable, Equatable, Identifiable {
        public var name: String
        /// A cask is an app (`brew upgrade --cask`); a formula is a command-line tool or library.
        public var cask: Bool
        public var installed: String
        public var current: String
        /// `brew pin`ned: brew upgrades it only after `brew unpin`, so it gets no Update button.
        public var pinned: Bool
        /// Where the cask puts its apps (`caskApps`); empty for a formula and for a cask that installs none (T91:
        /// `diversion` puts only a `dv` binary in brew's bin); nil when brew's cask list could not be read.
        public var apps: [String]?
        public var id: String { (cask ? "cask:" : "formula:") + name }
        public init(name: String, cask: Bool, installed: String, current: String, pinned: Bool = false, apps: [String]? = nil) {
            self.name = name; self.cask = cask; self.installed = installed; self.current = current; self.pinned = pinned
            self.apps = cask ? apps : []
        }

        /// What the row calls it. A cask is not always an app (T91), and one whose kind could not be read is not shown
        /// as either.
        public enum Kind: Sendable { case app, tool, unknown }
        public var kind: Kind {
            guard let apps else { return .unknown }
            return apps.isEmpty ? .tool : .app
        }
    }

    /// `brew info --cask --json=v2 <casks…>`'s answer as each cask's app paths (its `app` artifacts' `target`, the full
    /// path, e.g. /Applications/DockDoor.app; measured 2026-12-05, one call for 4 casks 0.9 s); nil when not that shape.
    public static func caskApps(infoJSON data: Data) -> [String: [String]]? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = d["casks"] as? [[String: Any]] else { return nil }
        var apps: [String: [String]] = [:]
        for c in casks {
            guard let token = c["token"] as? String else { continue }
            apps[token] = ((c["artifacts"] as? [[String: Any]]) ?? []).compactMap { a -> String? in
                guard let names = a["app"] as? [String], let app = names.first else { return nil }
                return a["target"] as? String ?? "/Applications/" + app  // not words: a path
            }
        }
        return apps
    }

    /// The packages with each cask's apps filled in; a cask the answer does not name stays unknown.
    public static func withApps(_ packages: [Package], _ apps: [String: [String]]?) -> [Package] {
        packages.map { p in
            var p = p
            if p.cask { p.apps = apps?[p.name] }
            return p
        }
    }

    /// `brew outdated --json=v2`'s answer, formulae then casks; nil when it is not that shape. Measured 2026-12-05: each
    /// entry has `name`, `installed_versions` (a list), `current_version` and, for formulae, `pinned`.
    public static func packages(brewJSON data: Data) -> [Package]? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let formulae = d["formulae"] as? [[String: Any]], let casks = d["casks"] as? [[String: Any]] else { return nil }
        func package(_ e: [String: Any], cask: Bool) -> Package? {
            guard let name = e["name"] as? String else { return nil }
            let installed = (e["installed_versions"] as? [String])?.last ?? ""
            return Package(name: name, cask: cask, installed: installed, current: e["current_version"] as? String ?? "",
                           pinned: e["pinned"] as? Bool ?? false)
        }
        return formulae.compactMap { package($0, cask: false) } + casks.compactMap { package($0, cask: true) }
    }

    /// `brew upgrade`'s arguments for one package; `--formula`/`--cask` so a name both kinds share updates the right one.
    public static func upgradeArguments(_ p: Package) -> [String] {
        ["upgrade", p.cask ? "--cask" : "--formula", p.name]  // not words: brew's arguments
    }

    /// The command the owner runs in Terminal when an update needs his password, which Steinra never asks for.
    public static func upgradeCommand(_ p: Package) -> String {
        (["brew"] + upgradeArguments(p)).joined(separator: " ")  // not words: a shell command
    }

    /// How one `brew upgrade` ended.
    public enum UpgradeOutcome: Sendable, Equatable {
        case updated
        /// Its installer asked for an administrator password (`sudo` with no terminal): run it in Terminal instead.
        case needsPassword
        /// brew's own exit code.
        case failed(Int32)
        /// It did not end within the time allowed, or could not start.
        case noAnswer
    }

    /// `exitCode` nil = it timed out or never started. `stderr` is read only for sudo's own words, which macOS does not
    /// translate (`sudo: a terminal is required…`, `sudo: a password is required`).
    public static func upgradeOutcome(exitCode: Int32?, stderr: String) -> UpgradeOutcome {
        guard let exitCode else { return .noAnswer }
        if exitCode == 0 { return .updated }
        return stderr.contains("sudo:") ? .needsPassword : .failed(exitCode)  // not words: sudo's own prefix
    }

    public static func status(_ h: Homebrew?) -> HealthCheck.Status {
        switch h {
        case .outdated(let names): names.isEmpty ? .good : .attention
        case .notInstalled: .info
        case .listMissing, nil: .unknown
        }
    }

    /// Whether brew's downloaded package list is on disk, from the paths under its `api` cache folder. Its name changes
    /// between brew versions (`formula.jws.json`; brew 7: `internal/packages.arm64_tahoe.jws.json`), its ending does not.
    public static func hasPackageList(_ relativePaths: [String]) -> Bool {
        relativePaths.contains { $0.hasSuffix(".jws.json") }
    }

    /// The command the row's button copies; the owner runs it himself (it downloads, Steinra does not).
    public static let upgradeCommand = "brew upgrade"  // not words: a shell command, the same in every language
    public static let updateCommand = "brew update"  // not words: a shell command, the same in every language

    /// How many names the row lists before it gives the rest as a count.
    public static let namesShown = 8

    // MARK: macOS support

    /// The newest macOS major known when this Steinra was released (macOS's own check offered 27.2.1 on 2026-11-27).
    /// Only a floor: a newer major macOS offers this Mac wins. A stale floor reads a Mac offered nothing newer as nearer
    /// the newest than it is, so UpdatesProbeTests fails once this Mac runs or is offered a newer major.
    public static let newestKnownMajor = 27

    /// Apple publishes no end date; in practice it ships security fixes for the newest macOS and about two before it.
    public static let fixedMajorsBehind = 2

    public struct Support: Sendable, Equatable {
        public var running: Int
        public var newest: Int
        /// Majors behind the newest (0 = the newest).
        public var behind: Int { newest - running }
    }

    /// `offered` are the major versions macOS's own check offers this Mac (`HealthCheck.Updates.upgradeMajors`).
    public static func support(running: Int, offered: [Int], newestKnown: Int = newestKnownMajor) -> Support {
        Support(running: running, newest: max(running, newestKnown, offered.max() ?? 0))
    }

    public static func status(_ s: Support) -> HealthCheck.Status {
        s.behind > fixedMajorsBehind ? .attention : .good
    }
}
