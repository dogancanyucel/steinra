import Foundation
import Testing
@testable import PulseCore

@Suite struct UninstallTests {
    let home = "/Users/x"
    let slack = AppIdentity(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", path: "/Applications/Slack.app", teamID: "BQR82RBBHL")

    @Test func candidatesCoverTheRegistryLikePlacesAndTickOnlyExactMatches() {
        let c = UninstallRules.candidates(for: slack, home: home)
        let exact = Set(c.filter { $0.match == .exact }.map(\.path))
        #expect(exact.contains("/Applications/Slack.app"))
        #expect(exact.contains("/Users/x/Library/Preferences/com.tinyspeck.slackmacgap.plist"))
        #expect(exact.contains("/Users/x/Library/Containers/com.tinyspeck.slackmacgap"))
        #expect(exact.contains("/Users/x/Library/Saved Application State/com.tinyspeck.slackmacgap.savedState"))
        #expect(exact.contains("/Library/Application Support/com.tinyspeck.slackmacgap"))
        #expect(c.contains(Leftover(kind: .support, path: "/Users/x/Library/Application Support/Slack", match: .name)))
    }

    /// "Google" as a folder name would take every Google app's data with Chrome.
    @Test func genericOrShortNamesAddNoNameMatches() {
        for name in ["Google", "Microsoft", "Go", "App"] {
            let a = AppIdentity(bundleID: "com.x.y", name: name, path: "/Applications/\(name).app", teamID: nil)
            #expect(UninstallRules.candidates(for: a, home: home).allSatisfy { $0.match == .exact }, "\(name)")
        }
    }

    @Test func groupContainersAreSharedSoOnlyNameMatchesAndByHostIsExact() {
        let g = UninstallRules.patternMatches(for: slack, folder: "/Users/x/Library/Group Containers",
                                              entries: ["BQR82RBBHL.com.tinyspeck.slackmacgap", "UBF8T346G9.Office"], home: home)
        #expect(g == [Leftover(kind: .groupContainer, path: "/Users/x/Library/Group Containers/BQR82RBBHL.com.tinyspeck.slackmacgap", match: .name)])
        let b = UninstallRules.patternMatches(for: slack, folder: "/Users/x/Library/Preferences/ByHost",
                                              entries: ["com.tinyspeck.slackmacgap.A1B2.plist", "com.tinyspeck.slackmacgapX.plist"], home: home)
        #expect(b.map(\.path) == ["/Users/x/Library/Preferences/ByHost/com.tinyspeck.slackmacgap.A1B2.plist"])
    }

    @Test func launchItemsAndReceiptsFound() {
        let items = [LaunchItem(plist: ["Label": "com.tinyspeck.slackmacgap.helper", "Program": "/x"], path: "/L/a.plist", domain: .userAgent),
                     LaunchItem(plist: ["Label": "com.other", "Program": "/Applications/Slack.app/Contents/MacOS/h"], path: "/L/b.plist", domain: .globalDaemon),
                     LaunchItem(plist: ["Label": "com.unrelated", "Program": "/Applications/SlackOther.app/x"], path: "/L/c.plist", domain: .userAgent)]
        #expect(UninstallRules.launchItems(for: slack, items: items).map(\.path) == ["/L/a.plist", "/L/b.plist"])
        let r = UninstallRules.receipts(for: slack, pkgs: ["com.tinyspeck.slackmacgap", "com.tinyspeck.slack_helper", "com.apple.pkg.X"])
        #expect(r == [Leftover(kind: .receipt, path: "com.tinyspeck.slackmacgap", match: .exact),
                      Leftover(kind: .receipt, path: "com.tinyspeck.slack_helper", match: .name)])
    }

    /// The last guard before a move: never a root folder, never outside the allowed roots, never through `..` or a link.
    @Test func removableGuard() {
        #expect(UninstallRules.isRemovable("/Users/x/Library/Caches/com.a.b", home: home, resolve: { $0 }))
        #expect(UninstallRules.isRemovable("/Applications/Slack.app", home: home, resolve: { $0 }))
        #expect(!UninstallRules.isRemovable("/Users/x/Library/Caches", home: home, resolve: { $0 }))
        #expect(!UninstallRules.isRemovable("/Users/x/Library/Caches/", home: home, resolve: { $0 }))
        #expect(!UninstallRules.isRemovable("/Users/x/Documents/thesis", home: home, resolve: { $0 }))
        #expect(!UninstallRules.isRemovable("/Users/x/Library/Caches/../../Documents", home: home, resolve: { $0 }))
        #expect(!UninstallRules.isRemovable("/System/Applications/Mail.app", home: home, resolve: { $0 }))
        #expect(!UninstallRules.isRemovable("relative/path", home: home, resolve: { $0 }))
        // A cache entry that is a symlink to the owner's Documents must not be followed.
        #expect(!UninstallRules.isRemovable("/Users/x/Library/Caches/evil", home: home,
                                            resolve: { $0 == "/Users/x/Library/Caches/evil" ? "/Users/x/Documents" : $0 }))
    }

    /// Measured on this Mac: /Applications/Safari.app is a link into /System/Volumes/Preboot/Cryptexes; GarageBand is a
    /// real folder in /Applications.
    @Test func sealedAppsAndPulseAreRefusedButAppleStoreAppsAreNot() {
        let cryptex = "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
        #expect(!UninstallRules.canUninstall(AppIdentity(bundleID: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app", teamID: nil),
                                             resolve: { $0 == "/Applications/Safari.app" ? cryptex : $0 }))
        #expect(!UninstallRules.canUninstall(AppIdentity(bundleID: "com.apple.mail", name: "Mail", path: "/System/Applications/Mail.app", teamID: nil)))
        #expect(!UninstallRules.canUninstall(AppIdentity(bundleID: ThisApp.bundleID, name: ThisApp.name, path: "/x/\(ThisApp.name).app", teamID: nil)))
        #expect(UninstallRules.canUninstall(AppIdentity(bundleID: "com.apple.garageband10", name: "GarageBand", path: "/Applications/GarageBand.app", teamID: nil),
                                            resolve: { $0 }))
        #expect(UninstallRules.canUninstall(slack, resolve: { $0 }))
    }
}

/// Two root-owned pieces of one app with the same name, removed in one admin step: each needs its own place in the
/// Trash, or `mv -n` leaves the second where it was and still exits 0.
@Suite struct UninstallTrashNameTests {
    @Test func piecesWithTheSameNameGetDifferentTrashNames() {
        let paths = ["/Library/Application Support/com.x.app", "/Library/Caches/com.x.app", "/Library/Logs/com.x.app",
                     "/Library/LaunchDaemons/com.x.app.helper.plist"]
        let d = UninstallRules.trashDestinations(for: paths, home: "/Users/x", stamp: 1_800_000_000)
        #expect(Set(d).count == paths.count)
        #expect(d[0] == "/Users/x/.Trash/com.x.app 1800000000")
        #expect(d.allSatisfy { $0.hasPrefix("/Users/x/.Trash/") && !$0.dropFirst("/Users/x/.Trash/".count).contains("/") })
    }
}

/// T206: what belongs to the app he picked, and what only looks like it. The names are the ones on the owner's Mac, 2026-12-22.
@Suite struct UninstallWhoseTests {
    let home = "/Users/o"
    func app(_ id: String, _ name: String, team: String? = nil, groups: [String] = [], helpers: [String] = []) -> AppIdentity {
        AppIdentity(bundleID: id, name: name, path: "/Applications/\(name).app", teamID: team, groups: groups, helpers: helpers)
    }
    /// Keka's Finder extension left a container and a script folder the page did not show (seen 2026-12-22).
    @Test func whatAnAppCarriesLeavesItsOwnFolders() {
        func parts(_ id: String, _ name: String, _ parts: [String], _ others: OtherApps = OtherApps()) -> [Leftover] {
            UninstallRules.parts(of: AppIdentity(bundleID: id, name: name, path: "/Applications/\(name).app", teamID: nil, parts: parts), home: home, others: others)
        }
        let keka = parts("com.aone.keka", "Keka", ["com.aone.keka.KekaFinderIntegration", "com.aone.keka"])
        #expect(keka.contains(Leftover(kind: .container, path: home + "/Library/Containers/com.aone.keka.KekaFinderIntegration", match: .exact)))
        #expect(keka.contains(Leftover(kind: .other, path: home + "/Library/Application Scripts/com.aone.keka.KekaFinderIntegration", match: .exact)))
        #expect(keka.allSatisfy { $0.match == .exact && $0.path.contains("KekaFinderIntegration") && UninstallRules.isRemovable($0.path, home: home, resolve: { $0 }) })
        // An id that is not under the app's own may be in a sibling too: shown, never ticked.
        let viewer = parts("com.teamviewer.TeamViewer", "TeamViewer", ["com.teamviewer.Desktop"])
        #expect(viewer.contains(Leftover(kind: .cache, path: home + "/Library/Caches/com.teamviewer.Desktop", match: .name)) && viewer.allSatisfy { $0.match == .name })
        // Another app's, macOS's, or none at all: not this app's to give away.
        #expect(parts("com.google.Chrome", "Chrome", ["com.google.Chrome.canary.helper"], OtherApps(ids: ["com.google.Chrome.canary"])).isEmpty)
        #expect(parts("com.x.notes", "Notes Pro", ["com.apple.mail", "../../x", "Google"]).isEmpty)
        #expect(!parts("com.apple.dt.Xcode", "Xcode", ["com.apple.dt.DVTFeedbackReporting.Extension"]).isEmpty, "Apple's own app carries Apple's ids")
        // A sibling carries the same helper: ticked, its data would have gone with this app's.
        let one = parts("com.x.one", "One", ["com.x.one.helper"], OtherApps(ids: ["com.x.two"], parts: ["com.x.one.helper"]))
        #expect(!one.isEmpty && one.allSatisfy { $0.match == .name })
        // The app whose id this one's continues is another app.
        #expect(parts("com.x.app.beta", "Beta", ["com.x.app"], OtherApps(ids: ["com.x.app"])).isEmpty)
    }

    @Test func anAppBehindALinkIntoMacOSIsSealed() {
        let resolve: (String) -> String = { $0 == "/Applications/Safari.app" ? "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app" : $0 }
        #expect(UninstallRules.isSealed("/Applications/Safari.app", resolve: resolve) && UninstallRules.isSealed("/System/Applications/Mail.app", resolve: resolve))
        #expect(!UninstallRules.isSealed("/Applications/Keka.app", resolve: resolve))
    }

    func item(_ label: String, _ program: String, for apps: [String] = [], _ domain: LaunchDomain = .globalDaemon) -> LaunchItem {
        LaunchItem(plist: ["Label": label, "ProgramArguments": [program, "x"], "AssociatedBundleIdentifiers": apps], path: "/Library/LaunchDaemons/\(label).plist", domain: domain)
    }
    func short(_ l: [Leftover]) -> [String] { l.map { ($0.match == .exact ? "" : "~") + ($0.path as NSString).lastPathComponent } }

    @Test func anAppWhoseIDContinuesThisOnesKeepsItsPieces() {
        let chrome = app("com.google.Chrome", "Chrome"), canary = app("com.google.Chrome.canary", "Chrome Canary")
        let both = OtherApps(ids: ["com.google.Chrome.canary", "com.google.Chrome"]), byHost = home + "/Library/Preferences/ByHost"
        let entries = ["com.google.Chrome.F0A4.plist", "com.google.Chrome.canary.F0A4.plist"]
        #expect(short(UninstallRules.patternMatches(for: chrome, folder: byHost, entries: entries, home: home, others: both)) == ["com.google.Chrome.F0A4.plist"])
        #expect(short(UninstallRules.patternMatches(for: canary, folder: byHost, entries: entries, home: home, others: both)) == ["com.google.Chrome.canary.F0A4.plist"])
        #expect(short(UninstallRules.patternMatches(for: chrome, folder: byHost, entries: entries, home: home)) == entries, "no Canary here: its leavings are Chrome's")
        let jobs = [item("com.google.Chrome.helper", "/usr/local/a"), item("com.google.Chrome.canary.helper", "/usr/local/b")]
        #expect(short(UninstallRules.launchItems(for: chrome, items: jobs, others: both)) == ["com.google.Chrome.helper.plist"])
        #expect(short(UninstallRules.receipts(for: chrome, pkgs: ["com.google.Chrome", "com.google.Chrome.canary", "com.google.Chrome.x"], others: both))
                == ["com.google.Chrome", "com.google.Chrome.x"])
    }

    @Test func theSignatureSaysWhichGroupsAreTheApps() {
        let folder = home + "/Library/Group Containers"
        func groups(_ a: AppIdentity, _ others: OtherApps, _ entries: [String]) -> [String] {
            short(UninstallRules.patternMatches(for: a, folder: folder, entries: entries, home: home, others: others))
        }
        let whatsApp = app("net.whatsapp.WhatsApp", "WhatsApp", team: "57T9237FN3", groups: ["group.net.whatsapp.WhatsApp.shared", "group.com.facebook.family"])
        let there = ["group.net.whatsapp.WhatsApp.shared", "group.com.facebook.family", "group.com.docker"]
        #expect(groups(whatsApp, OtherApps(), there) == ["group.net.whatsapp.WhatsApp.shared", "group.com.facebook.family"])
        #expect(groups(whatsApp, OtherApps(groups: ["group.com.facebook.family"]), there) == ["group.net.whatsapp.WhatsApp.shared", "~group.com.facebook.family"])
        // One team, other apps' folders: Office's beside VS Code, Steinra's beside Gnomando, Podcasts' beside TestFlight.
        #expect(groups(app("com.microsoft.VSCode", "Code", team: "UBF8T346G9"), OtherApps(groups: ["UBF8T346G9.Office"]), ["UBF8T346G9.Office", "UBF8T346G9.old"]) == ["~UBF8T346G9.old"])
        #expect(groups(app("com.stonefoldstudio.gnomando", "Gnomando", team: "9V3ZFD8DXN"), OtherApps(ids: ["com.dogancanyucel.steinra"]),
                       ["9V3ZFD8DXN.com.dogancanyucel.steinra"]).isEmpty)
        #expect(groups(app("com.apple.TestFlight", "TestFlight", team: "243LU875E5"), OtherApps(), ["243LU875E5.groups.com.apple.podcasts"]).isEmpty)
        let scripts = UninstallRules.patternMatches(for: whatsApp, folder: home + "/Library/Application Scripts", entries: there, home: home)
        #expect(short(scripts) == ["group.net.whatsapp.WhatsApp.shared", "group.com.facebook.family"] && scripts.allSatisfy { $0.kind == .other })
    }

    @Test func rootHelpersComeWithTheAppThatInstalledThem() {
        let tools = "/Library/PrivilegedHelperTools/"
        let jobs = [item("com.docker.socket", tools + "com.docker.socket", for: ["com.docker.docker"]), item("com.docker.vmnetd", tools + "com.docker.vmnetd"),
                    item("com.teamviewer.Helper", tools + "com.teamviewer.Helper", for: ["com.teamviewer.TeamViewer"]),
                    item("com.microsoft.autoupdate.helper", tools + "com.microsoft.autoupdate.helper"),
                    item("com.microsoft.OneDrive.up", "/Applications/OneDrive.app/Contents/x"), item("com.apple.x", "/usr/libexec/x", .appleDaemon)]
        let docker = app("com.docker.docker", "Docker", helpers: ["com.docker.vmnetd"])
        #expect(short(UninstallRules.launchItems(for: docker, items: jobs)) == ["com.docker.socket.plist", "com.docker.socket", "com.docker.vmnetd.plist", "com.docker.vmnetd"])
        #expect(short(UninstallRules.launchItems(for: app("com.teamviewer.TeamViewer", "TeamViewer"), items: jobs)) == ["com.teamviewer.Helper.plist", "com.teamviewer.Helper"])
        // The maker's own that names no app: shown, his to tick; the one inside another app never.
        #expect(short(UninstallRules.launchItems(for: app("com.microsoft.Word", "Word"), items: jobs))
                == ["~com.microsoft.autoupdate.helper.plist", "~com.microsoft.autoupdate.helper"])
        // A job of two apps, and a tool another job runs too.
        let shared = [item("com.x.agent", tools + "x", for: ["com.x.one", "com.x.two"]), item("org.y", tools + "x")]
        #expect(short(UninstallRules.launchItems(for: app("com.x.one", "One"), items: shared, others: OtherApps(ids: ["com.x.two"]))) == ["~com.x.agent.plist"])
        // A helper two of a maker's apps install, whether the job names them or not: the other still needs it (T206).
        let one = AppIdentity(bundleID: "com.x.one", name: "One", path: "/Applications/One.app", teamID: nil, helpers: ["com.x.helper"])
        let helper = [item("com.x.helper", tools + "com.x.helper")]
        #expect(short(UninstallRules.launchItems(for: one, items: helper)) == ["com.x.helper.plist", "com.x.helper"])
        #expect(short(UninstallRules.launchItems(for: one, items: helper, others: OtherApps(ids: ["com.x.two"], helpers: ["com.x.helper"]))) == ["~com.x.helper.plist", "~com.x.helper"])
        #expect(short(UninstallRules.launchItems(for: one, items: [item("com.x.helper", tools + "com.x.helper", for: ["com.x.one", "com.x.two"])], others: OtherApps(ids: ["com.x.two"])))
                == ["~com.x.helper.plist", "~com.x.helper"])
        #expect(UninstallRules.launchItems(for: app("com.electron.ollama", "Ollama"), items: [item("com.electron.other", "/usr/local/o")]).isEmpty, "a framework's name is no maker")
        let updater = [item("com.google.keystone.agent", "/Users/o/Library/Google/x")]
        #expect(short(UninstallRules.launchItems(for: app("com.google.Chrome", "Chrome"), items: updater)) == ["~com.google.keystone.agent.plist"])
        #expect(UninstallRules.launchItems(for: app("com.google.Chrome.app.logkbaal", "MeritoGo"), items: updater, others: OtherApps(ids: ["com.google.Chrome"])).isEmpty)
        #expect(UninstallRules.isRemovable(tools + "com.docker.vmnetd", home: home, resolve: { $0 }))
        #expect(Leftover(kind: .launchItem, path: tools + "x", match: .exact).needsAdmin)
        #expect(!Leftover(kind: .cache, path: "/Volumes/Ext/me/Library/Caches/com.x", match: .exact).needsAdmin, "a home on another disk is his own")
    }

    @Test func theAppsFolderInsideItsMakersIsShownUnticked() {
        let base = home + "/Library/Application Support"
        let there = ["Google": ["Chrome", "Chrome Canary", "AndroidStudio2026.1.3", "GoogleUpdater"], "JetBrains": ["DataGrip2026.2", "PyCharm2026.2", "DataGrip"],
                     "BraveSoftware": ["Brave-Browser"]]
        func found(_ id: String, _ name: String) -> [String] {
            UninstallRules.inMakersFolder(for: app(id, name), base: base, kind: .support, entries: there.keys.sorted() + ["Slack"], children: { there[($0 as NSString).lastPathComponent] ?? [] })
                .map { ($0.match == .name ? "~" : "") + $0.path.dropFirst(base.count + 1) }
        }
        #expect(found("com.google.Chrome", "Chrome") == ["~Google/Chrome"])
        #expect(found("com.google.android.studio", "Android Studio") == ["~Google/AndroidStudio2026.1.3"])
        #expect(found("com.jetbrains.datagrip", "DataGrip") == ["~JetBrains/DataGrip2026.2", "~JetBrains/DataGrip"])
        #expect(found("com.brave.Browser", "Brave Browser") == ["~BraveSoftware/Brave-Browser"])
        #expect(found("com.tinyspeck.slackmacgap", "Slack").isEmpty && found("Google", "Google").isEmpty)
    }

    /// Ids that would name somebody else's folder: every Google app's, every program's settings.
    @Test func anIDThatNamesSomebodyElsesFolderNamesNothing() {
        for id in ["Google", ".GlobalPreferences", "-g", "a..b", "com.x/../y", "", "com.x "] {
            #expect(!UninstallRules.isPlainID(id), "\(id)")
            let odd = app(id, "Odd Name")
            #expect(UninstallRules.candidates(for: odd, home: home).allSatisfy { $0.kind == .app || $0.match == .name })
            #expect(UninstallRules.patternMatches(for: odd, folder: home + "/Library/Preferences/ByHost", entries: ["Google.x.plist", ".GlobalPreferences.F0.plist"], home: home).isEmpty)
            #expect(UninstallRules.launchItems(for: odd, items: [item("Google.up", "/x"), item(".x", "/y")]).isEmpty && UninstallRules.receipts(for: odd, pkgs: ["Google.x"]).isEmpty)
        }
        #expect(UninstallRules.isPlainID("com.netacad.PacketTracer9.0.1") && UninstallRules.isPlainID("cc.arduino.IDE2") && UninstallRules.isPlainID("Slack.app"))
        // A Steam shortcut has no id at all: he can still remove it, and nothing else is ticked.
        #expect(UninstallRules.canUninstall(app("", "Cyberpunk 2077"), resolve: { $0 }))
    }

    /// Xcode closed, its Python running a script of his: the app stays where it is.
    @Test func aProgramRunningFromInsideHoldsTheApp() {
        let xcode = app("com.apple.dt.Xcode", "Xcode"), inside = "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"
        func row(_ pid: Int32, _ path: String, under: Int32 = 1) -> ProcessRow { ProcessRow(pid: pid, path: path, uid: 501, footprint: 0, ppid: under) }
        func holder(_ running: [String], ended: Set<String> = []) -> String? {
            UninstallRules.holder(of: xcode, running: running.enumerated().map { row(Int32($0 + 10), $1) }, endedFirst: ended, resolve: { $0 })
        }
        #expect(holder(["/usr/bin/x", inside]) == "Python")
        #expect(holder(["/Applications/Xcode-beta.app/Contents/MacOS/Xcode"]) == nil)
        #expect(holder(["/Applications/Xcode.app/Contents/PlugIns/Share.appex/Contents/MacOS/Share"]) == nil, "nobody can quit an extension")
        #expect(holder(["/Applications/Xcode.app/Contents/h"], ended: ["/Applications/Xcode.app/Contents/h"]) == nil, "its ticked job is ended first")
        // A job that runs a shell ends no script of his that uses a tool of the app.
        let tool = "/Applications/Xcode.app/Contents/Developer/usr/bin/tool"
        #expect(UninstallRules.holder(of: xcode, running: [row(21, tool, under: 30), row(30, "/bin/bash")], endedFirst: ["/bin/bash"], resolve: { $0 }) == "tool")
        // What that job started ends with it; the same program started by hand does not.
        let job = "/Applications/Xcode.app/Contents/h", worker = "/Applications/Xcode.app/Contents/MacOS/worker"
        for (parent, expected) in [(Int32(20), String?.none), (30, "worker")] {
            #expect(UninstallRules.holder(of: xcode, running: [row(21, worker, under: parent), row(20, job), row(30, "/bin/zsh")], endedFirst: [job], resolve: { $0 }) == expected)
        }
    }

    /// T206: Word was the only Office app at the scan and Excel is there by now: the folder both use went with Word, ticked by itself.
    @Test func whatAnotherAppUsesByNowStays() {
        let group = Leftover(kind: .groupContainer, path: "/g/UBF8T346G9.Office", match: .exact), cache = Leftover(kind: .cache, path: "/c/com.microsoft.Word", match: .exact)
        let receipt = Leftover(kind: .receipt, path: "com.microsoft.package.Word", match: .exact), shared = Leftover(kind: .groupContainer, path: group.path, match: .name)
        func claimed(_ now: [Leftover]?, there: Bool = true) -> [Leftover] { UninstallRules.stillOwn([group, cache, receipt], now: now, exists: { _ in there }).claimed }
        #expect(claimed([shared, cache]) == [group] && claimed([cache]) == [group])
        #expect(claimed([group, cache]) == [] && claimed(nil) == [] && claimed([], there: false) == [], "gone by itself is not claimed")
        let his = UninstallRules.stillOwn([shared, cache], now: [shared, cache], exists: { _ in true })
        #expect(his.own == [shared, cache] && his.claimed == [], "he ticked the shared one himself")
        // The list read after it: the scan's own tick on the shared folder goes, or the next press takes it.
        #expect(UninstallRules.ticks([group.id, cache.id], before: [group, cache], now: [shared, cache]) == [cache.id])
        #expect(UninstallRules.ticks([group.id], before: [shared, cache], now: [shared, cache]) == [group.id], "his own tick stays")
    }

    /// T242: a folder found by the app's name alone may be another program's: what works in one is said on its row, and one that something works in since then stays.
    @Test func aFolderFoundByNameMayBeAnothers() {
        let named = Leftover(kind: .support, path: "/s/Studio", match: .name), own = Leftover(kind: .cache, path: "/c/com.x.studio", match: .exact)
        #expect(UninstallRules.mayBeAnothers(named) && !UninstallRules.mayBeAnothers(own))
        for kind in [Leftover.Kind.app, .preferences, .launchItem, .receipt] { #expect(!UninstallRules.mayBeAnothers(Leftover(kind: kind, path: "/s/Studio", match: .name)), "\(kind)") }
        func used(_ said: Set<String> = [], by user: Orphan.Reason?) -> [Leftover] { UninstallRules.usedSince([named, own], said: said, user: { _ in user }) }
        #expect(used(by: .running("helper")) == [named] && used(by: .startedBy("x")) == [named] && used(by: .unproven) == [named], "not known is no \"nobody\"")
        #expect(used(by: nil).isEmpty && used([named.id], by: .running("helper")).isEmpty, "his tick answered what the row had said")
        // Refused at the first press, the folder went at the second: the tick had stayed on a row that says by now who works in it.
        func ticks(said: Set<String>) -> Set<String> { UninstallRules.ticks([named.id, own.id], before: [named, own], now: [named, own], said: said, says: [named.id]) }
        #expect(ticks(said: []) == [own.id] && ticks(said: [named.id]) == [named.id, own.id])
    }
}

@Suite struct UninstallLaunchInsideTests {
    @Test func aJobRunningFromTheAppsSupportFolderComesWithItsMatch() {
        let folders = [Leftover(kind: .support, path: "/Users/x/Library/Application Support/Steam", match: .name),
                       Leftover(kind: .app, path: "/Applications/Steam.app", match: .exact)]
        let items = [LaunchItem(plist: ["Label": "com.valvesoftware.steamclean",
                                        "Program": "/Users/x/Library/Application Support/Steam/SteamApps/steamclean"],
                                path: "/Users/x/Library/LaunchAgents/com.valvesoftware.steamclean.plist", domain: .userAgent),
                     LaunchItem(plist: ["Label": "com.other", "Program": "/Users/x/Library/Application Support/SteamOther/x"],
                                path: "/L/o.plist", domain: .userAgent)]
        #expect(UninstallRules.launchItemsInside(folders, items: items)
                == [Leftover(kind: .launchItem, path: "/Users/x/Library/LaunchAgents/com.valvesoftware.steamclean.plist", match: .name)])
    }
}

/// An installer's own folder comes with its app, unticked; a folder many apps share never does.
@Suite struct UninstallInstallerFolderTests {
    @Test func theFolderNamedAfterTheAppIsOfferedASharedOneIsNot() {
        let home = "/Users/x"
        let cisco = "/Applications/Cisco Packet Tracer 9.0.1/Cisco Packet Tracer 9.0.1.app"
        #expect(UninstallRules.installerFolder(of: cisco, home: home) == "/Applications/Cisco Packet Tracer 9.0.1")
        #expect(UninstallRules.installerFolder(of: "/Applications/Adobe Photoshop 2024/Adobe Photoshop 2024.app", home: home)
                == "/Applications/Adobe Photoshop 2024")
        #expect(UninstallRules.installerFolder(of: "/Users/x/Applications/Chrome Apps.localized/Tinkercad.app", home: home) == nil)
        #expect(UninstallRules.installerFolder(of: "/Applications/Cisco Packet Tracer 9.0.1/Linguist.app", home: home) == nil)
        #expect(UninstallRules.installerFolder(of: "/Applications/Slack.app", home: home) == nil)
        #expect(UninstallRules.installerFolder(of: "/Applications/A/B/Deep.app", home: home) == nil)
        let app = AppIdentity(bundleID: "com.netacad.PacketTracer9.0.1", name: "Cisco Packet Tracer", path: cisco, teamID: nil)
        #expect(UninstallRules.candidates(for: app, home: home)
                .contains(Leftover(kind: .app, path: "/Applications/Cisco Packet Tracer 9.0.1", match: .name)))
    }

    /// T196: an app that calls itself com.apple.mail had Mail's own containers and settings listed, ticked.
    @Test func anIDAnotherAppCarriesTooIsNotThisAppsAlone() throws {
        let home = "/Users/o", fake = AppIdentity(bundleID: "com.apple.mail", name: "Notes Pro", path: "/Applications/Notes Pro.app", teamID: nil)
        func item(_ label: String, _ program: String) -> LaunchItem {
            LaunchItem(plist: ["Label": label, "Program": program], path: "/Users/o/Library/LaunchAgents/\(label).plist", domain: .userAgent)
        }
        let launch = [item("com.apple.mail.agent", "/usr/local/x"), item("own", "/Applications/Notes Pro.app/Contents/MacOS/h")]
        let all = UninstallRules.candidates(for: fake, home: home) + UninstallRules.launchItems(for: fake, items: launch)
        #expect(UninstallRules.shared(all, app: fake, others: [], launch: launch) == all)
        // The other one is part of macOS: nothing of its is offered.
        let mail = UninstallRules.shared(all, app: fake, others: ["/System/Applications/Mail.app"], launch: launch)
        #expect(!mail.contains { $0.path.contains("com.apple.mail") }, "\(mail.map(\.path))")
        #expect(mail.contains { $0.kind == .app && $0.match == .exact } && mail.contains { $0.path.hasSuffix("/own.plist") && $0.match == .exact })
        // A second copy of the same app: offered, never ticked for him.
        let copy = UninstallRules.shared(all, app: fake, others: ["/Applications/Old/Notes Pro.app"], launch: launch)
        #expect(copy.contains { $0.path == home + "/Library/Containers/com.apple.mail" && $0.match == .name })
        #expect(copy.filter { $0.match == .exact }.allSatisfy { $0.kind == .app || $0.path.hasSuffix("/own.plist") })
    }

    /// T196: an id is part of the paths looked at; "Google/Chrome" named Chrome's own folder, ticked.
    @Test func anIDThatIsAPathNamesNothing() {
        let odd = AppIdentity(bundleID: "Google/Chrome", name: "Odd", path: "/Applications/Odd.app", teamID: nil)
        let found = UninstallRules.candidates(for: odd, home: "/Users/o")
        #expect(!found.contains { $0.path.contains("Google/Chrome") } && !found.contains { $0.kind != .app && $0.match == .exact })
    }
}
