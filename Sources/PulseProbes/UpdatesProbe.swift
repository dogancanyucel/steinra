import Foundation
import PulseCore

/// Reads T79's update facts for the health check, only while the page reads (no timer). Nothing here reaches the
/// network: the App Store's count is what macOS's own check left in its preferences, and Homebrew answers from the
/// package list `brew update` last downloaded.
public enum UpdatesProbe {
    /// The App Store's waiting count and last check, from `com.apple.appstored`'s preferences (read through
    /// cfprefsd, so the values are current).
    public static func appStore() -> UpdateChannels.AppStore? {
        let domain = "com.apple.appstored" as CFString
        var prefs: [String: Any] = [:]
        for key in ["BadgeCount", "LastUpdatesCheck"] {  // not words: the daemon's keys
            if let v = CFPreferencesCopyAppValue(key as CFString, domain) { prefs[key] = v }
        }
        return UpdateChannels.appStore(prefs)
    }

    /// Where Homebrew installs itself: Apple silicon, then Intel.
    static let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    /// Switches that keep brew from fetching anything: no `brew update` before the command, and the downloaded package
    /// list is used however old it is (brew re-downloads it otherwise after `HOMEBREW_API_AUTO_UPDATE_SECS`).
    static let offline = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1"]

    /// `brew outdated --json=v2` (2.1 s measured 2026-11-27: 36 formulae and 3 casks on this Mac). Run only when brew's
    /// package list is already on disk — without it brew would download one (`UpdateChannels.Homebrew.listMissing`).
    public static func homebrew(home: String = NSHomeDirectory()) -> UpdateChannels.Homebrew? {
        switch brewList(fetch: false, home: home) {
        case .notInstalled: .notInstalled
        case .listMissing: .listMissing
        // Not the ones he pinned: they stay at their version because he said so, and kept the row amber for good.
        case .packages(let list): .outdated(list.filter { !$0.pinned }.map(\.name), listed: listDate(home: home))
        case .failed: nil
        }
    }

    static var brew: String? { brewPaths.first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// What Update apps shows. `fetch` false reads the list `brew update` last downloaded (no network, the page's first
    /// look); true first runs `brew update` — Homebrew fetches the newest list from its servers, only on the owner's
    /// Check for updates (owner, 2026-12-05).
    public enum BrewList: Sendable, Equatable {
        case notInstalled
        case listMissing
        case packages([UpdateChannels.Package])
        /// `brew update` or `brew outdated` failed: brew's exit code, nil when it timed out or could not start.
        case failed(Int32?)
    }

    public static func brewList(fetch: Bool, home: String = NSHomeDirectory()) -> BrewList {
        guard let brew else { return .notInstalled }
        if fetch {
            // 120 s: a first `brew update` downloads Homebrew's whole package list.
            let u = Subprocess.run(brew, ["update", "--quiet"], timeout: 120, environment: quiet)
            guard u.succeeded else { return .failed(exitCode(u)) }
        } else {
            guard UpdateChannels.hasPackageList(apiFiles(home: home)) else { return .listMissing }
        }
        let r = Subprocess.run(brew, ["outdated", "--json=v2"], timeout: 30, environment: offline)
        guard r.succeeded, let list = UpdateChannels.packages(brewJSON: Data(r.stdout.utf8)) else { return .failed(exitCode(r)) }
        let casks = list.filter(\.cask).map(\.name)
        return .packages(UpdateChannels.withoutOwn(casks.isEmpty ? list : UpdateChannels.withApps(list, caskPlaces(casks)), own: Bundle.main.bundleURL.path))
    }

    static func apiFiles(home: String) -> [String] { (FileManager.default.enumerator(atPath: home + "/Library/Caches/Homebrew/api")?.allObjects as? [String]) ?? [] }
    /// When Homebrew last asked for its package list: it stamps the file also when the servers had nothing newer.
    static func listDate(home: String) -> Date? {
        apiFiles(home: home).filter { UpdateChannels.hasPackageList([$0]) }
            .compactMap { (try? FileManager.default.attributesOfItem(atPath: home + "/Library/Caches/Homebrew/api/" + $0))?[.modificationDate] as? Date }.max()
    }

    /// Where each cask puts its apps, in one `brew info` for all of them (T91); nil when brew did not answer.
    static func caskPlaces(_ casks: [String]) -> [String: UpdateChannels.CaskPlace]? {
        guard let brew else { return nil }
        let r = Subprocess.run(brew, ["info", "--cask", "--json=v2"] + casks, timeout: 30, environment: offline)
        return r.succeeded ? UpdateChannels.caskPlaces(infoJSON: Data(r.stdout.utf8)) : nil
    }

    /// Updates one package. 30 minutes: a large app downloads and installs inside it; past it the owner checks again.
    /// No `brew update` first — Check for updates already fetched the list this Update came from.
    /// - inUse: the formulae something runs from (`UpdateChannels.formulaeInUse`), whose old files stay: a job that reads one later found none. They go with a later update.
    public static func upgrade(_ p: UpdateChannels.Package, inUse: [String]) -> UpdateChannels.UpgradeOutcome {
        guard let brew else { return .noAnswer }
        let r = Subprocess.run(brew, UpdateChannels.upgradeArguments(p), timeout: 1800, outlivesUs: true, environment: environment(inUse: inUse))
        return UpdateChannels.upgradeOutcome(exitCode: exitCode(r), stderr: r.stderr)
    }

    /// Where a cask puts its apps, read now: an update names an app still open before it replaces it. nil when brew did not
    /// say: read as no app, the update went on and replaced one that was running (T196).
    public static func place(cask: String) -> UpdateChannels.CaskPlace? { caskPlaces([cask])?[cask] }

    static func environment(inUse: [String]) -> [String: String] {
        inUse.isEmpty ? offline : offline.merging(["HOMEBREW_NO_CLEANUP_FORMULAE": inUse.joined(separator: ",")]) { a, _ in a }
    }

    /// The processes that run from a package now (`UpdateChannels.running`).
    public static func running(_ p: UpdateChannels.Package, place: UpdateChannels.CaskPlace?, rows: [ProcessRow]) -> [ProcessRow] {
        guard let prefix else { return [] }
        let held = UpdateChannels.running(p, place: place, prefix: prefix, paths: rows.map(\.path))
        return rows.filter { held.contains($0.path) }
    }

    /// Homebrew's own folder: `brew` lies in its `bin`.
    private static var prefix: String? { brew.map { (($0 as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent } }
    public static func formulaeInUse(_ rows: [ProcessRow]) -> [String] { prefix.map { UpdateChannels.formulaeInUse(prefix: $0, paths: rows.map(\.path)) } ?? [] }

    /// `offline` without its no-update switch, for `brew update` itself.
    static let quiet = offline.filter { $0.key != "HOMEBREW_NO_AUTO_UPDATE" }

    static func exitCode(_ r: Subprocess.Result) -> Int32? {
        if case .exited(let c) = r.outcome { return c }
        return nil
    }
}
