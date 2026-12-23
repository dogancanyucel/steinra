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

    public static func status(_ a: AppStore?, now: Date = Date()) -> HealthCheck.Status {
        guard let a else { return .unknown }
        return a.waiting > 0 ? .attention : isRecent(a.checked, now: now) ? .good : .unknown
    }

    /// How old a look at the updates may be to say that there are none: with the automatic check switched off, "nothing waits" was
    /// a green row over an answer of last spring (T206).
    public static let recentDays = 30.0
    public static func isRecent(_ checked: Date?, now: Date) -> Bool { checked.map { now.timeIntervalSince($0) <= recentDays * 86_400 } ?? false }

    // MARK: Homebrew

    public enum Homebrew: Sendable, Equatable {
        /// No `brew` on this Mac: the row is left out.
        case notInstalled
        /// Homebrew's package list is not on disk: asking would make brew download it, and Steinra has no network.
        case listMissing
        /// What `brew upgrade` would update, by name (formulae, then casks), and from when the list it was compared with is.
        /// Empty = up to date with that list.
        case outdated([String], listed: Date?)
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

    /// Where a cask puts what can be open.
    public struct CaskPlace: Sendable, Equatable {
        /// Its apps' paths, a suite's folder; none for a command-line tool or a font.
        public var apps: [String]
        /// A package or an installer puts it, or a part of it, where the cask does not say. brew ends the app itself then, and a
        /// package needs the administrator's password.
        public var hasInstaller: Bool
        public init(apps: [String], hasInstaller: Bool = false) { (self.apps, self.hasInstaller) = (apps, hasInstaller) }
    }

    /// `brew info --cask --json=v2 <casks…>`'s answer as each cask's place (its `app` artifacts' `target`, the full path, e.g.
    /// /Applications/DockDoor.app; measured 2026-12-05, one call for 4 casks 0.9 s); nil when not that shape. A renamed app is
    /// written `"app": ["Telegram.app", {"target": "Telegram Desktop.app"}]`: read as a list of names it was no app at all, and brew
    /// replaced one that was open (64 casks, T206).
    public static func caskPlaces(infoJSON data: Data) -> [String: CaskPlace]? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = d["casks"] as? [[String: Any]] else { return nil }
        var places: [String: CaskPlace] = [:]
        for c in casks {
            guard let token = c["token"] as? String else { continue }
            let artifacts = (c["artifacts"] as? [[String: Any]]) ?? []
            let apps = artifacts.compactMap { a -> String? in
                // Three casks put their app in place as a plain artifact (isabelle, jameica, liclipse).
                if a["artifact"] != nil { return (a["target"] as? String).flatMap { $0.hasSuffix(".app") ? $0 : nil } }
                guard let name = ((a["app"] ?? a["suite"]) as? [Any])?.lazy.compactMap({ $0 as? String }).first else { return nil }
                return a["target"] as? String ?? "/Applications/" + name  // not words: a path
            }
            places[token] = CaskPlace(apps: apps, hasInstaller: artifacts.contains { $0["pkg"] != nil || $0["installer"] != nil })
        }
        return places
    }

    /// Whether an app at `path` is one of the cask's: at the path itself, or in a suite's folder.
    public static func holds(_ places: [String], _ path: String) -> Bool { places.contains { path == $0 || path.hasPrefix($0 + "/") } }

    /// Which of the running programs run from a package: from one of its apps, also without a window, or from where Homebrew unpacked it (`Cellar/<name>`, `Caskroom/<name>`). Asked by
    /// their windows alone, a Blender that rendered from the command line was replaced under its render, and `claude` under the chats that ran it (the laptop's 9562735b; T242).
    /// - prefix: Homebrew's own folder. - paths: the programs, each by its real path.
    public static func running(_ p: Package, place: CaskPlace?, prefix: String, paths: [String]) -> Set<String> {
        // A tap's package is called "maker/tap/name"; its folder only "name".
        let unpacked = prefix + (p.cask ? "/Caskroom/" : "/Cellar/") + String(p.name.split(separator: "/").last ?? "")  // not words: Homebrew's folders
        return Set(paths.filter { holds((place?.apps ?? []) + [unpacked], $0) })
    }

    /// The formulae something runs from. An update clears the old files of its own package, of the outdated ones that depend on it and come along, and once a month of all: a
    /// Python's went from under the job that ran in it, by an update of OpenSSL (T242).
    public static func formulaeInUse(prefix: String, paths: [String]) -> [String] {
        let cellar = prefix + "/Cellar/"  // not words: Homebrew's folder
        return Set(paths.compactMap { $0.hasPrefix(cellar) ? $0.dropFirst(cellar.count).split(separator: "/").first.map(String.init) : nil }).sorted()
    }

    /// Steinra itself is not updated here: its row said "Quit it first", and its Quit took the page away. It updates itself (Settings).
    public static func withoutOwn(_ packages: [Package], own: String) -> [Package] { packages.filter { !($0.apps?.contains(own) ?? false) } }

    /// The packages with each cask's apps filled in; a cask the answer does not name stays unknown.
    public static func withApps(_ packages: [Package], _ places: [String: CaskPlace]?) -> [Package] {
        packages.map { p in
            var p = p
            // What only an installer puts there may be an app or a tool: unknown.
            if p.cask { p.apps = places?[p.name].flatMap { $0.apps.isEmpty && $0.hasInstaller ? nil : $0.apps } }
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

    public static func status(_ h: Homebrew?, now: Date = Date()) -> HealthCheck.Status {
        switch h {
        case .outdated(let names, let listed): !names.isEmpty ? .attention : isRecent(listed, now: now) ? .good : .unknown
        case .notInstalled: .info
        case .listMissing, nil: .unknown
        }
    }

    /// Whether brew's downloaded package list is on disk, from the paths under its `api` cache folder. Its name changes
    /// between brew versions (`formula.jws.json`; brew 7: `internal/packages.arm64_tahoe.jws.json`), its ending does not.
    public static func hasPackageList(_ relativePaths: [String]) -> Bool {
        relativePaths.contains { $0.hasSuffix(".jws.json") }
    }

    /// The command the row names while Homebrew has no package list yet: the owner runs it once.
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
        /// Releases behind the newest (0 = the newest). Apple went from 15 to 26: counted by the numbers, macOS 15 was 12 behind 27,
        /// and every Mac on it read that Apple had stopped its security fixes (T206).
        public var behind: Int { Self.release(newest) - Self.release(running) }
        static func release(_ major: Int) -> Int { major >= 26 ? major - 10 : major }
    }

    /// `offered` are the major versions macOS's own check offers this Mac (`HealthCheck.Updates.upgradeMajors`).
    public static func support(running: Int, offered: [Int], newestKnown: Int = newestKnownMajor) -> Support {
        Support(running: running, newest: max(running, newestKnown, offered.max() ?? 0))
    }

    public static func status(_ s: Support) -> HealthCheck.Status {
        s.behind > fixedMajorsBehind ? .attention : .good
    }
}
