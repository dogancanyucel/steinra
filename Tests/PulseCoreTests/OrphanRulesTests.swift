import Foundation
import Testing
@testable import PulseCore

/// Which ~/Library names are a deleted app's, and how sure the guess is (T49). The names are the ones measured on the
/// owner's Mac on 2026-11-20.
@Suite struct OrphanRulesTests {
    @Test func anEntryNamesItsBundleIDWhateverItsSuffixOrPrefix() {
        #expect(OrphanRules.bundleID(entry: "org.localsend.localsendApp", kind: .container) == "org.localsend.localsendApp")
        #expect(OrphanRules.bundleID(entry: "net.librewolf.librewolf.plist", kind: .preferences) == "net.librewolf.librewolf")
        #expect(OrphanRules.bundleID(entry: "com.x.app.savedState", kind: .state) == "com.x.app")
        #expect(OrphanRules.bundleID(entry: "com.x.app.binarycookies", kind: .webData) == "com.x.app")
        #expect(OrphanRules.bundleID(entry: "group.com.facebook.family", kind: .other) == "com.facebook.family")
        #expect(OrphanRules.bundleID(entry: "UBF8T346G9.com.microsoft.oneauth", kind: .other) == "com.microsoft.oneauth")
        #expect(OrphanRules.bundleID(entry: "4FG648TM2A.group.com.aone.keka", kind: .groupContainer) == "com.aone.keka")
    }

    @Test func aNameThatIsNotAnIDIsNotOne() {
        #expect(OrphanRules.bundleID(entry: "github-copilot-git-2.53.0-4", kind: .cache) == nil)   // a version
        #expect(OrphanRules.bundleID(entry: "Google", kind: .support) == nil)
        #expect(OrphanRules.bundleID(entry: "com.docker", kind: .support) == nil)                  // two parts
        #expect(OrphanRules.bundleID(entry: ".DS_Store", kind: .cache) == nil)
        #expect(OrphanRules.bundleID(entry: "ByHost", kind: .preferences) == nil)
        #expect(OrphanRules.bundleID(entry: "com.x.app", kind: .preferences) == nil)              // not a .plist
        #expect(OrphanRules.bundleID(entry: "com.x..app", kind: .cache) == nil)
        #expect(OrphanRules.bundleID(entry: "com.x.My App", kind: .support) == nil)
    }

    @Test func applesOwnNamesAreNeverOffered() {
        #expect(OrphanRules.isApple("com.apple.Safari"))
        #expect(OrphanRules.isApple(OrphanRules.bundleID(entry: "group.com.apple.notes", kind: .other)!))
        #expect(OrphanRules.isApple("developer.apple.wwdc-Release.Developer-Widget"))
        #expect(OrphanRules.isApple(OrphanRules.bundleID(entry: "groups.com.apple.podcasts", kind: .groupContainer)!))
        #expect(!OrphanRules.isApple("com.docker.install"))
        #expect(!OrphanRules.isApple("com.pineapple.app"))
    }

    @Test func anExtensionIsOwnedByItsAppsShorterID() {
        #expect(OrphanRules.ownerCandidates("com.microsoft.VSCode.ShipIt") == ["com.microsoft.VSCode.ShipIt", "com.microsoft.VSCode"])
        #expect(OrphanRules.ownerCandidates("com.x.app") == ["com.x.app"])
    }

    @Test func groupingDropsOwnedAppleAndSteinraAndJoinsPiecesByID() {
        let lib = "/Users/o/Library"
        let entries: [(path: String, kind: Leftover.Kind)] = [
            (lib + "/Caches/com.gone.app", .cache),
            (lib + "/Preferences/com.gone.app.plist", .preferences),
            (lib + "/Containers/net.whatsapp.WhatsApp.ServiceExtension", .container),
            (lib + "/Application Scripts/group.com.apple.notes", .other),
            (lib + "/Preferences/" + ThisApp.bundleID + ".plist", .preferences),
            (lib + "/Caches/Google", .cache),
        ]
        let g = OrphanRules.group(entries) { $0 == "net.whatsapp.WhatsApp" }
        #expect(g.map(\.id) == ["com.gone.app"])
        #expect(g.first?.pieces.map(\.path) == [lib + "/Caches/com.gone.app", lib + "/Preferences/com.gone.app.plist"])
    }

    @Test func onlyAQuietNameNoInstalledVendorHasIsLikely() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let old = now.addingTimeInterval(-56 * 86_400), fresh = now.addingTimeInterval(-2 * 86_400)
        let vendors = ["com.docker": "Docker"]
        #expect(OrphanRules.reason(for: "org.localsend.localsendApp", lastWritten: old, now: now, vendorApps: vendors) == .likely)
        #expect(OrphanRules.reason(for: "com.docker.install", lastWritten: old, now: now, vendorApps: vendors)
                == .vendorInstalled(app: "Docker"))
        // Written two days ago: still in use, even with its vendor installed (SwiftPM's cache was written that day).
        #expect(OrphanRules.reason(for: "com.docker.install", lastWritten: fresh, now: now, vendorApps: vendors)
                == .recentlyWritten(days: 2))
        #expect(OrphanRules.reason(for: "com.x.app", lastWritten: now.addingTimeInterval(60), now: now, vendorApps: [:])
                == .recentlyWritten(days: 0))
        #expect(Orphan(bundleID: "a.b.c", pieces: [], reason: .likely, lastWritten: old).tickedByDefault)
        #expect(!Orphan(bundleID: "a.b.c", pieces: [], reason: .vendorInstalled(app: "X"), lastWritten: old).tickedByDefault)
    }

    /// WhatsApp's signature claims `group.com.facebook.family`, Shortcuts' `group.is.workflow.shortcuts`: neither name
    /// says whose it is, so the signatures decide.
    @Test func anAppGroupAnInstalledAppClaimsIsNotALeftover() {
        let lib = "/Users/o/Library"
        let entries: [(path: String, kind: Leftover.Kind)] = [
            (lib + "/Application Scripts/group.com.facebook.family", .other),
            (lib + "/Group Containers/UBF8T346G9.com.microsoft.oneauth", .groupContainer),
            (lib + "/Application Scripts/group.is.workflow.shortcuts", .other),
            (lib + "/Group Containers/group.org.gone.app", .groupContainer),
        ]
        let g = OrphanRules.group(entries, isOwned: { _ in false },
                                  ownedGroups: ["group.com.facebook.family", "UBF8T346G9.com.microsoft.oneauth", "group.is.workflow.shortcuts"])
        #expect(g.map(\.id) == ["org.gone.app"])
        #expect(OrphanRules.rawName(entry: "com.x.app.plist") == "com.x.app")
    }

    @Test func eachReasonHasItsSectionAndOnlyInUseIsLocked() {
        func o(_ r: Orphan.Reason) -> Orphan { Orphan(bundleID: "a.b.c", pieces: [], reason: r, lastWritten: .distantPast) }
        #expect(o(.likely).section == .unused && o(.likely).canTick)
        #expect(o(.vendorInstalled(app: "Docker")).section == .check && o(.vendorInstalled(app: "Docker")).canTick)
        #expect(o(.recentlyWritten(days: 0)).section == .inUse && !o(.recentlyWritten(days: 0)).canTick)
    }
}
