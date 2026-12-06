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

/// The settings domain is wiped only when its own file was ticked: an unticked main plist is the owner keeping it.
@Suite struct UninstallPreferencesDomainTests {
    let app = AppIdentity(bundleID: "com.x.app", name: "X", path: "/Applications/X.app", teamID: nil)
    func prefs(_ p: String) -> Leftover { Leftover(kind: .preferences, path: p, match: .exact) }

    @Test func onlyTheMainPlistClearsTheDomain() {
        let main = prefs("/Users/x/Library/Preferences/com.x.app.plist")
        let byHost = prefs("/Users/x/Library/Preferences/ByHost/com.x.app.A1B2.plist")
        let system = prefs("/Library/Preferences/com.x.app.plist")
        #expect(UninstallRules.clearsPreferencesDomain(app, selected: [main, byHost], home: "/Users/x"))
        #expect(!UninstallRules.clearsPreferencesDomain(app, selected: [byHost, system], home: "/Users/x"))
        #expect(!UninstallRules.clearsPreferencesDomain(app, selected: [Leftover(kind: .cache, path: "/Users/x/Library/Caches/com.x.app", match: .exact)], home: "/Users/x"))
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
}
