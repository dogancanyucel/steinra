/// The product's name and identity, in one place. Owner, 2026-11-14: "Steinra", after `/name-check` blocked the working
/// name "Pulse" (DECISIONS.md, PLAN.md "Name check"). Every string a user sees takes the name from here, so a later
/// rename is one line plus `scripts/bundle.sh` (a test ties the two). The code keeps its working name internally
/// (PulseCore, PulseProbes) — users never see module names.
public enum ThisApp {
    public static let name = "Steinra"
    public static let bundleID = "com.dogancanyucel.steinra"
    /// The working name's bundle ID. Read once at launch to move its data (`LegacyData`); never written to.
    public static let legacyBundleID = "com.dogancanyucel.pulse"
    /// Who makes it (shared-brain BRAND.md: until the company exists, About and privacy say the studio and the person,
    /// so two seller names on two stores read as one maker). `scripts/bundle.sh` reads this line for the copyright.
    public static let maker = "Stonefold Studio — Doğancan Yücel"  // not words: the maker's name
    /// The studio's site and channel, shown as links in About (BRAND.md, measured live 2026-11-14: stonefold.studio
    /// 301 → stonefoldstudio.com 200; `@stonefold.studio` 404s, so the channel is `@stonefoldstudio`). Opening one hands
    /// the URL to the browser.
    public static let website = "https://stonefold.studio"
    public static let youTube = "https://www.youtube.com/@stonefoldstudio"
    /// The sidebar's Sponsor and Updates buttons (T54; owner's answers 2026-11-20, DECISIONS.md). GitHub Sponsors pays
    /// out through the Stripe account he connected, so there is no Stripe link of our own; `.github/FUNDING.yml` names
    /// the same account. Updates opens the Releases page in the browser: what each version changed, and the installed version
    /// stands next to it. `scripts/public.py` downloads from the same page (ThisAppTests ties the three).
    public static let sponsors = "https://github.com/sponsors/dogancanyucel"
    public static let releases = "https://github.com/dogancanyucel/steinra/releases"
    /// The same page's list for a program, the one address Steinra itself reads (T204, `NewVersion`).
    public static let releaseList = "https://api.github.com/repos/dogancanyucel/steinra/releases?per_page=30"
    /// The sidebar's "Report a bug" (T47; owner, 2026-11-20: "Sadece GitHub" — no e-mail address anywhere). The browser
    /// opens GitHub's new-issue form with the facts filled in (`BugReport`); the person sends it there, Steinra sends
    /// nothing. Same repository as `releases` (ThisAppTests).
    public static let newIssue = "https://github.com/dogancanyucel/steinra/issues/new"
}

/// The installed version, as the bundle states it: `scripts/bundle.sh` writes the short version from CHANGELOG.md's
/// top entry and the build number from the commit count. Outside a bundle (`swift run`, tests) the keys are missing and
/// this is nil, so the sidebar shows no number rather than an invented "0.0".
public struct AppVersion: Equatable, Sendable {
    public static let shortKey = "CFBundleShortVersionString"
    public static let buildKey = "CFBundleVersion"
    public let short: String
    public let build: String?

    public init?(info: [String: Any]?) {
        guard let short = (info?[Self.shortKey] as? String)?.trimmingCharacters(in: .whitespaces), !short.isEmpty
        else { return nil }
        self.short = short
        let build = (info?[Self.buildKey] as? String)?.trimmingCharacters(in: .whitespaces)
        self.build = build?.isEmpty == false ? build : nil
    }

    /// Windows has no Info.plist: `scripts/windows/install.ps1` writes `version.txt` beside the exe with the same two
    /// keys as `key=value` lines, from the same sources as bundle.sh. A build run in place has no file, so no number.
    public init?(lines: String?) {
        var info: [String: Any] = [:]
        for line in (lines ?? "").split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { info[String(parts[0]).trimmingCharacters(in: .whitespaces)] = String(parts[1]) }
        }
        self.init(info: info)
    }

    /// "0.1.0 (398)", the way Apple's About panel writes it; "0.1.0" when the build is unknown.
    public var full: String { build.map { "\(short) (\($0))" } ?? short }
}
