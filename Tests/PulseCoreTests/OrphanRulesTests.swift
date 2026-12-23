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

    /// T206: a tick the scan had set stayed on a group that was "Check first" by the next one.
    @Test func afterARemovalOnlyHisOwnTicksStayWhereTheScanSetsNone() {
        func orphan(_ id: String, _ reason: Orphan.Reason) -> Orphan { Orphan(bundleID: id, pieces: [], reason: reason, lastWritten: .distantPast) }
        let before = [orphan("a", .likely), orphan("b", .likely), orphan("c", .unproven), orphan("d", .likely)]
        let now = [orphan("a", .likely), orphan("b", .unproven), orphan("c", .unproven), orphan("d", .recentlyWritten(days: 1)), orphan("e", .likely)]
        #expect(OrphanRules.ticks(["a", "b", "c", "d"], before: before, now: now) == ["a", "c"])
        #expect(OrphanRules.ticks([], before: before, now: now) == [], "a removal ticks nothing new")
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
        #expect(OrphanRules.reason(for: "org.localsend.localsendApp", lastWritten: old, now: now, vendorApps: vendors, kinds: [.container, .preferences]) == .likely)
        #expect(OrphanRules.reason(for: "com.docker.install", lastWritten: old, now: now, vendorApps: vendors, kinds: [.container, .preferences])
                == .vendorInstalled(app: "Docker"))
        // Written two days ago: still in use, even with its vendor installed (SwiftPM's cache was written that day).
        #expect(OrphanRules.reason(for: "com.docker.install", lastWritten: fresh, now: now, vendorApps: vendors, kinds: [.container, .preferences])
                == .recentlyWritten(days: 2))
        #expect(OrphanRules.reason(for: "com.x.app", lastWritten: now.addingTimeInterval(60), now: now, vendorApps: [:], kinds: [.container])
                == .recentlyWritten(days: 0))
        #expect(Orphan(bundleID: "a.b.c", pieces: [], reason: .likely, lastWritten: old).tickedByDefault)
        #expect(!Orphan(bundleID: "a.b.c", pieces: [], reason: .vendorInstalled(app: "X"), lastWritten: old).tickedByDefault)
    }

    /// T206: settings alone prove no app. The Android Emulator's, 104 days old, and DataGrip's survey note were ticked while both
    /// programs were in use; so were a cache and a support folder a command-line tool had left.
    @Test func whatNoAppMustHaveLeftIsNotTicked() {
        let now = Date(timeIntervalSince1970: 2_000_000_000), old = now.addingTimeInterval(-104 * 86_400)
        func reason(_ id: String, _ kinds: Set<Leftover.Kind>) -> Orphan.Reason {
            OrphanRules.reason(for: id, lastWritten: old, now: now, vendorApps: ["com.google": "Android Studio", "com.jetbrains": "DataGrip"], kinds: kinds)
        }
        #expect(reason("com.android.Emulator", [.preferences]) == .unproven)
        #expect(reason("jetbrains.db.csat", [.preferences]) == .unproven)
        #expect(reason("com.vercel.cli", [.cache, .support, .webData, .logs]) == .unproven)
        for proof in [Leftover.Kind.container, .groupContainer, .state, .other] { #expect(reason("org.localsend.localsendApp", [.preferences, proof]) == .likely) }
        #expect(OrphanRules.reason(for: "org.gone.app", lastWritten: .distantPast, now: now, vendorApps: [:], kinds: [.container]) == .unproven, "unread dates are not old ones")
        #expect(OrphanRules.reason(for: "org.gone.app", lastWritten: old, isWhole: false, now: now, vendorApps: [:], kinds: [.container]) == .unproven, "a folder that could not be listed (T242)")
        #expect(OrphanRules.reason(for: "org.gone.app", lastWritten: now, isWhole: false, now: now, vendorApps: [:], kinds: [.container]) == .recentlyWritten(days: 0))
        let row = Orphan(bundleID: "com.android.Emulator", pieces: [], reason: .unproven, lastWritten: old)
        #expect(!row.tickedByDefault && row.canTick && row.section == .check)
    }

    /// T237: who works in a folder, by every text that names a file; a longer name beside it is another folder.
    @Test func whoWorksInAFolderIsToldByWhatNamesIt() {
        let lib = "/Users/o/Library", mine = [lib + "/Containers/org.gone.app", lib + "/Application Support/org.gone.app"]
        func user(_ running: [String: Set<String>]?, _ jobs: [String: Set<String>] = [:]) -> Orphan.Reason? { OrphanRules.Uses(running: running, jobs: jobs, home: "/Users/o").user(of: mine) }
        #expect(user(["helper": [mine[1] + "/bin/helper"], "zsh": ["/bin/zsh"]]) == .running("helper") && user(["python3": ["/usr/bin/python3", mine[1] + "/sync.py"]]) == .running("python3"))
        #expect(user([:], ["org.gone.helper": ["/bin/sh", "-c", "cd ~/Library/Application\\ Support/org.gone.app && ./run"]]) == .startedBy("org.gone.helper"))
        #expect(user([:], ["x": ["$HOME/Library/Containers/org.gone.app/Data/run"]]) == .startedBy("x") && user([:], ["x": [mine[0]]]) == .startedBy("x"))
        // As they really stand there: quoted, in another letter case, as a flag's value, and by the folder a program works in (T239).
        for text in ["cd \"$HOME\"/Library/'Application Support'/org.gone.app; ./run", "/users/o/library/containers/ORG.gone.app/data/run", "--home=" + mine[1], "${HOME}/Library/Containers/org.gone.app", mine[0]] {
            #expect(user(["java": [text]]) == .running("java") && user([:], ["x": [text]]) == .startedBy("x"), "\\(text)")
        }
        // A home whose own path has a quote in it, written out, by its short names and as a shell has it (T240).
        let anna = "/Volumes/Anna's SSD/o", there = anna + "/Library/Containers/org.gone.app"
        for text in [there + "/Data/run", "cd ~/Library/Containers/org.gone.app", "\"$HOME\"/Library/Containers/org.gone.app", "\"" + there + "\"", "/Volumes/Anna\\'s\\ SSD/o/Library/Containers/org.gone.app/run"] {
            #expect(OrphanRules.Uses(running: ["helper": [text]], jobs: [:], home: anna).user(of: [there]) == .running("helper"), "\(text)")
        }
        #expect(OrphanRules.Uses(running: ["helper": [there + ".beta/run"]], jobs: [:], home: anna).user(of: [there]) == nil)
        #expect(user(["a": [lib + "/Containers/org.gone.app.beta/x", lib + "/Containers/org.gone.app2"]], ["b": ["/Library/org.gone.app"]]) == nil)
        #expect(user(nil) == .unproven, "a list that was not read is not \"nobody\"")
        let old = Date(timeIntervalSince1970: 1_900_000_000), now = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(OrphanRules.reason(for: "org.gone.app", lastWritten: old, now: now, vendorApps: [:], kinds: [.container], user: .running("helper")) == .running("helper"))
        #expect(OrphanRules.reason(for: "org.gone.app", lastWritten: now, now: now, vendorApps: [:], kinds: [.container], user: .running("helper")) == .recentlyWritten(days: 0))
        let row = Orphan(bundleID: "org.gone.app", pieces: [], reason: .startedBy("x"), lastWritten: old)
        #expect(!row.tickedByDefault && row.canTick && row.section == .check)
    }

    /// T239: he ticked it as "check first", a helper began to run there, the press was refused, and the next one moved the folder: the tick had stayed.
    @Test func aTickGoesOnceSomethingWorksInTheFolder() {
        func row(_ reason: Orphan.Reason) -> [Orphan] { [Orphan(bundleID: "org.gone.app", pieces: [], reason: reason, lastWritten: .distantPast)] }
        for since in [Orphan.Reason.running("helper"), .startedBy("x")] {
            #expect(OrphanRules.ticks(["org.gone.app"], before: row(.unproven), now: row(since)).isEmpty && OrphanRules.ticks(["org.gone.app"], before: row(.vendorInstalled(app: "X")), now: row(since)).isEmpty)
            #expect(OrphanRules.ticks(["org.gone.app"], before: row(.running("helper")), now: row(since)) == ["org.gone.app"], "he was told, and ticked it")
        }
        #expect(OrphanRules.ticks(["org.gone.app"], before: row(.unproven), now: row(.unproven)) == ["org.gone.app"])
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
