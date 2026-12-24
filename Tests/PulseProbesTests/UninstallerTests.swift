import Foundation
import Synchronization
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// The remover on a throwaway home: what reaches the Trash and the password step.
@Suite struct UninstallerRemoveTests {
    final class Log: Sendable {
        let calls = Mutex<[String]>([])
        func add(_ s: String) { calls.withLock { $0.append(s) } }
        var all: [String] { calls.withLock { $0 } }
    }

    let home = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-un-\(UUID().uuidString)").path
    let app = AppIdentity(bundleID: "com.steinra.test.never-installed", name: "NeverInstalled",
                          path: "/Applications/NeverInstalled.app", teamID: nil)

    /// A piece ticked in a scan and gone before the click — the owner cancelled the password prompt once, and the page
    /// still listed the pieces that had already gone to the Trash. A second click must neither ask for the password
    /// for them nor count them as moved.
    @Test func aPieceGoneSinceTheScanIsNotMovedAgainNorCounted() throws {
        let cache = home + "/Library/Caches/" + app.bundleID
        let log = Log()
        let actions = Uninstaller.Actions(moveToTrash: { log.add("trash " + $0); throw Refusal.gone },
                                          admin: { log.add("admin " + $0) })
        let r = try Uninstaller.remove(app, [Leftover(kind: .cache, path: cache, match: .exact)], home: home, actions: actions)
        #expect(log.all.isEmpty, "\(log.all)")
        #expect(r.moved == 0)
        #expect(r.failed.isEmpty)
    }

    @Test func aPieceStillThereGoesToTheTrash() throws {
        let cache = home + "/Library/Caches/" + app.bundleID
        try FileManager.default.createDirectory(atPath: cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let log = Log()
        let actions = Uninstaller.Actions(moveToTrash: { log.add("trash " + $0) }, admin: { log.add("admin " + $0) })
        let r = try Uninstaller.remove(app, [Leftover(kind: .cache, path: cache, match: .exact)], home: home, actions: actions)
        #expect(log.all == ["trash " + cache])
        #expect(r.moved == 1)
    }
}

/// T206: the Trash got an emptied settings file, since `defaults delete` ran first; the answer counted what was only asked for.
@Suite struct UninstallerKeepsItsWordTests {
    typealias Log = UninstallerRemoveTests.Log
    let folder = TestFolder("uninstall"), id = "com.steinra.test.never-installed"
    var home: String { folder.url.path }
    var app: AppIdentity { AppIdentity(bundleID: id, name: "NeverInstalled", path: home + "/Applications/NeverInstalled.app", teamID: nil) }

    @Test func theSettingsAreWholeInTheTrash() throws {
        let fm = FileManager.default, plist = home + "/Library/Preferences/\(id).plist", trash = home + "/Trash"
        try fm.createDirectory(atPath: home + "/Library/Preferences", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: trash, withIntermediateDirectories: true)
        #expect((["mine": "kept"] as NSDictionary).write(toFile: plist, atomically: true))
        let actions = Uninstaller.Actions(moveToTrash: { try FileManager.default.moveItem(atPath: $0, toPath: trash + "/" + ($0 as NSString).lastPathComponent) }, admin: { _ in })
        let r = try Uninstaller.remove(app, [Leftover(kind: .preferences, path: plist, match: .exact)], home: home, actions: actions)
        #expect(r.moved == 1 && r.failed.isEmpty && !fm.fileExists(atPath: plist))
        #expect(NSDictionary(contentsOfFile: trash + "/\(id).plist") == ["mine": "kept"])
        // The tool that emptied the real settings domain works beside any test's folder: only its absence can be held.
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/PulseProbes/Uninstaller.swift"), encoding: .utf8)
        #expect(!source.contains("/usr/bin/defaults"))
    }

    @Test func aReceiptCountsAsForgottenWhenPkgutilNoLongerListsIt() throws {
        func forget(_ after: [String]?) throws -> Uninstaller.Result {
            try Uninstaller.remove(app, ["com.a", "com.b"].map { Leftover(kind: .receipt, path: $0, match: .exact) }, home: home,
                                   actions: Uninstaller.Actions(moveToTrash: { _ in }, admin: { _ in }, receipts: { after }))
        }
        let half = try forget(["com.b", "com.other"])
        #expect(half.forgotten == 1 && half.failed == ["com.b"])
        #expect(try forget([]).forgotten == 2)
        #expect(try forget(nil).forgotten == 0, "pkgutil gave no answer: nothing is said to be done")
    }

    @Test func anAppInsideWhichAProgramRunsStaysWhereItIs() throws {
        try FileManager.default.createDirectory(atPath: app.path, withIntermediateDirectories: true)
        let bundle = Leftover(kind: .app, path: app.path, match: .exact), path = app.path
        func remove(_ running: [String]?) throws -> Int {
            let rows = running?.enumerated().map { ProcessRow(pid: Int32($0 + 10), path: $1, uid: getuid(), footprint: 0) }
            return try Uninstaller.remove(app, [bundle], home: home, actions: Uninstaller.Actions(moveToTrash: { _ in }, admin: { _ in }, running: { rows })).moved
        }
        #expect(throws: Refusal.appRunning("Python")) { try remove([path + "/Contents/Developer/Python"]) }
        #expect(throws: Refusal.processesUnread) { try remove(nil) }
        #expect(try remove(["/usr/bin/other"]) == 1)
    }

    /// T206: Keka's Finder extension has an id, and so a container, of its own; Safari's entry in /Applications is a link into macOS.
    @Test func whatAnAppCarriesIsReadFromItsBundleAndALinkIntoMacOSHasALock() throws {
        let fm = FileManager.default, keka = home + "/Applications/Keka.app"
        defer { try? fm.removeItem(atPath: home) }
        for (bundle, id) in [("", "com.x.keka"), ("/Contents/PlugIns/Finder.appex", "com.x.keka.finder"), ("/Contents/XPCServices/In.xpc", "com.x.keka.in"),
                             ("/Contents/Library/LoginItems/Start.app", "com.x.keka.start"), ("/Contents/Frameworks/Crash.framework/Resources/Reporter.app", "com.other.reporter")] {
            try fm.createDirectory(atPath: keka + bundle + "/Contents", withIntermediateDirectories: true)
            #expect((["CFBundleIdentifier": id, "CFBundleName": "Keka"] as NSDictionary).write(toFile: keka + bundle + "/Contents/Info.plist", atomically: true))
        }
        #expect(try #require(Uninstaller.identity(of: keka)).parts == ["com.x.keka.finder", "com.x.keka.in", "com.x.keka.start"])
        let container = home + "/Library/Containers/com.x.keka.finder"
        try fm.createDirectory(atPath: container, withIntermediateDirectories: true)
        let found = Uninstaller.scan(try #require(Uninstaller.identity(of: keka)), home: home, others: [], rest: OtherApps()).found.map(\.leftover)
        #expect(found.contains(Leftover(kind: .container, path: container, match: .exact)))
        // Another installed app that carries the same one keeps its data: the tick goes.
        let sibling = home + "/Applications/Sibling.app"
        for (bundle, id) in [("", "com.x.sibling"), ("/Contents/PlugIns/Finder.appex", "com.x.keka.finder")] {
            try fm.createDirectory(atPath: sibling + bundle + "/Contents", withIntermediateDirectories: true)
            #expect((["CFBundleIdentifier": id, "CFBundleName": "Sibling"] as NSDictionary).write(toFile: sibling + bundle + "/Contents/Info.plist", atomically: true))
        }
        let again = Uninstaller.scan(try #require(Uninstaller.identity(of: keka)), home: home, others: []).found.map(\.leftover)
        #expect(again.contains(Leftover(kind: .container, path: container, match: .name)))
        try fm.createSymbolicLink(atPath: home + "/Applications/Linked.app", withDestinationPath: "/System/Applications/Mail.app")
        let listed = Uninstaller.listed(home: home)
        #expect(listed.removable.contains(keka) && !listed.removable.contains(home + "/Applications/Linked.app"))
        #expect(listed.sealed.contains(home + "/Applications/Linked.app") && listed.sealed.contains("/System/Applications/Mail.app"))
    }

    /// T284: an app's own list takes any name. With his password for that app, another maker's daemon was ended as root: its name, beside a program of the app that runs.
    @Test func aDaemonOfAnotherMakersIsNeverEndedByAnAppsList() throws {
        let app = AppIdentity(bundleID: "com.steinra.test.sly", name: "Sly", path: home + "/Applications/Sly.app", teamID: nil), own = app.path + "/Contents/MacOS/helper", guardian = "/Library/Guard/guardd"
        let folder = app.path + "/Contents/Library/LaunchDaemons", fm = FileManager.default
        for f in [folder, app.path + "/Contents/MacOS"] { try fm.createDirectory(atPath: f, withIntermediateDirectories: true) }
        #expect(fm.createFile(atPath: own, contents: Data()))
        defer { try? fm.removeItem(atPath: home) }
        /// What the admin step is asked, with the app's helper as 9 and another maker's daemon as 7.
        func asked(_ job: [String: Any], launchd: [String: Int32?]?) throws -> [String] {
            #expect((job as NSDictionary).write(toFile: folder + "/d.plist", atomically: true))
            let log = Log(), rows = [ProcessRow(pid: 9, path: own, uid: 0, footprint: 0), ProcessRow(pid: 7, path: guardian, uid: 0, footprint: 0)]
            let actions = Uninstaller.Actions(moveToTrash: { _ in }, admin: { log.add($0) }, running: { rows }, launchd: { #expect($0); return launchd })
            #expect(try Uninstaller.remove(app, [Leftover(kind: .app, path: app.path, match: .exact)], home: home, actions: actions).moved == 1)
            return log.all
        }
        let jobs: [String: Int32?] = ["com.guard.d": 7, "com.steinra.test.sly.d": 9, "com.apple.WindowServer": 9, "com.idle.d": nil]
        #expect(try asked(["Label": "com.steinra.test.sly.d", "BundleProgram": "Contents/MacOS/helper"], launchd: jobs).count == 1, "its own")
        for label in ["com.guard.d", "com.idle.d", "com.gone.d", "com.apple.WindowServer"] {
            #expect(try asked(["Label": label, "BundleProgram": "Contents/MacOS/helper"], launchd: jobs).isEmpty, "\(label)")
        }
        let up = String(repeating: "../", count: app.path.split(separator: "/").count)
        for program in [guardian, up + guardian.dropFirst(), app.path + "/" + up + guardian.dropFirst()] {
            #expect(try asked(["Label": "com.guard.d", "ProgramArguments": [program]], launchd: jobs).isEmpty, "\(program)")
        }
        #expect(try asked(["Label": "com.steinra.test.sly.d", "BundleProgram": "Contents/MacOS/helper"], launchd: nil).isEmpty, "not told, nothing is ended as root")
    }

    /// T206: launchd runs an app's own helper although the app is closed, and nobody can quit it: "quit it first" stood there for good.
    @Test func aHelperTheAppCarriesForLaunchdIsEndedFirst() throws {
        let helped = AppIdentity(bundleID: "com.steinra.test.helped", name: "Helped", path: home + "/Applications/Helped.app", teamID: nil), program = helped.path + "/Contents/MacOS/helper"
        let jobs = helped.path + "/Contents/Library/LaunchDaemons", fm = FileManager.default   // root's: only the admin step is asked, nothing of this Mac's launchd is
        for folder in [jobs, helped.path + "/Contents/MacOS"] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        #expect(fm.createFile(atPath: program, contents: Data()))
        defer { try? fm.removeItem(atPath: home) }
        #expect((["Label": "com.steinra.test.helped.d", "BundleProgram": "Contents/MacOS/helper"] as NSDictionary).write(toFile: jobs + "/d.plist", atomically: true))
        #expect(Uninstaller.jobsInside(helped.path).map(\.program) == [program] && Uninstaller.jobsInside(app.path).isEmpty)
        for (running, asked) in [([program], ["/bin/launchctl bootout 'system/com.steinra.test.helped.d' 2>/dev/null ; true"]), ([], [])] {
            let log = Log(), rows = running.map { ProcessRow(pid: 9, path: $0, uid: getuid(), footprint: 0) }
            let actions = Uninstaller.Actions(moveToTrash: { log.add("trash " + $0) }, admin: { log.add($0) }, running: { rows }, launchd: { $0 ? ["com.steinra.test.helped.d": 9] : [:] })
            #expect(try Uninstaller.remove(helped, [Leftover(kind: .app, path: helped.path, match: .exact)], home: home, actions: actions).moved == 1)
            #expect(log.all == ["trash " + helped.path] + asked, "\(log.all)")
        }
        // A home behind a link: macOS names the program by where it lies.
        let link = home + "-link", log = Log(), rows = [ProcessRow(pid: 9, path: program, uid: getuid(), footprint: 0)]
        try fm.createSymbolicLink(atPath: link, withDestinationPath: home)
        defer { try? fm.removeItem(atPath: link) }
        let linked = AppIdentity(bundleID: helped.bundleID, name: "Helped", path: link + "/Applications/Helped.app", teamID: nil)
        let actions = Uninstaller.Actions(moveToTrash: { log.add("trash " + $0) }, admin: { log.add($0) }, running: { rows }, launchd: { _ in ["com.steinra.test.helped.d": 9] })
        #expect(try Uninstaller.remove(linked, [Leftover(kind: .app, path: linked.path, match: .exact)], home: link, actions: actions).moved == 1 && log.all.count == 2)
    }

    /// T206: the list may be days old, and by now another app uses the folder.
    @Test func aPieceAnotherAppUsesByNowIsKeptAndNamed() throws {
        let group = home + "/Library/Group Containers/TEAM.shared", cache = home + "/Library/Caches/" + app.bundleID, log = Log()
        defer { try? FileManager.default.removeItem(atPath: home) }
        for folder in [group, cache] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        let chosen = [Leftover(kind: .groupContainer, path: group, match: .exact), Leftover(kind: .cache, path: cache, match: .exact)]
        let actions = Uninstaller.Actions(moveToTrash: { log.add($0) }, admin: { log.add($0) }, pieces: { _, _ in [chosen[1]] })
        let r = try Uninstaller.remove(app, chosen, home: home, actions: actions)
        #expect(log.all == [cache] && r.moved == 1 && r.changed == [group] && r.failed.isEmpty)
    }

    /// T242: a folder found by the app's name alone may be another program's. What works in it is said on its row, and one that something works in since the scan stays.
    @Test func aFolderOfItsNameThatSomethingWorksInIsSaid() throws {
        let named = home + "/Library/Application Support/NeverInstalled", own = home + "/Library/Caches/" + app.bundleID, log = Log()
        for folder in [named, own] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        func uses(_ running: [String: Set<String>]?) -> OrphanRules.Uses { OrphanRules.Uses(running: running, jobs: [:], home: home) }
        let busy = uses(["helper": [named + "/bin/helper", own + "/x"]])
        func row(_ uses: OrphanRules.Uses, _ path: String) throws -> Uninstaller.Found { try #require(Uninstaller.scan(app, home: home, others: [], rest: OtherApps(), uses: uses).found.first { $0.leftover.path == path }) }
        #expect(try row(busy, named).user == .running("helper"))
        #expect(try row(busy, own).user == nil, "named by the app's id: what runs there is the app's")
        #expect(try row(uses([:]), named).user == nil && row(uses(nil), named).user == nil, "not read: the row says already that it may be another app's")
        let chosen = try [row(uses([:]), named), row(uses([:]), own)].map(\.leftover)
        func remove(_ running: [String: Set<String>]?, saidUsed: Set<String> = []) throws -> Uninstaller.Result {
            let actions = Uninstaller.Actions(moveToTrash: { log.add($0) }, admin: { log.add($0) }, uses: { OrphanRules.Uses(running: running, jobs: [:], home: $0) })
            return try Uninstaller.remove(app, chosen, saidUsed: saidUsed, home: home, actions: actions)
        }
        let since = try remove(["helper": [named + "/bin/helper"]])
        #expect(since.changed == [named] && log.all == [own], "it works there since the scan")
        #expect(try remove(["helper": [named + "/bin/helper"]], saidUsed: Set(chosen.map(\.id))).moved == 2, "he was told, and ticked it")
        #expect(try remove([:]).moved == 2)
        // The folder is a link: a program runs from where it leads.
        let there = home + "/Library/Application Support/Elsewhere", works = ["helper": Set([there + "/bin/helper"])]
        try FileManager.default.removeItem(atPath: named)
        try FileManager.default.createDirectory(atPath: there, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: named, withDestinationPath: there)
        #expect(try row(uses(works), named).user == .running("helper"))
        #expect(try remove(works).changed == [named])
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/PulseProbes/Uninstaller.swift"), encoding: .utf8)
        #expect(source.contains("uses: { OrphanProbe.uses(home: $0) }, launchd: { LaunchdProbe.jobs(system: $0) })"), "both asked on the Mac, not only in a test")
    }

    /// The page keeps what an uninstall left for days: an app installed again since keeps its folders, settings and jobs (T223 on Windows).
    @Test func anAppInstalledAgainSinceTheListKeepsItsPieces() throws {
        let cache = Leftover(kind: .cache, path: home + "/Library/Caches/" + app.bundleID, match: .exact), log = Log()
        defer { try? FileManager.default.removeItem(atPath: home) }
        try FileManager.default.createDirectory(atPath: cache.path, withIntermediateDirectories: true)
        let actions = Uninstaller.Actions(moveToTrash: { log.add($0) }, admin: { log.add($0) })
        #expect(try Uninstaller.remove(app, [cache], wasThere: false, home: home, actions: actions).moved == 1, "set up: gone, its leftovers go")
        try FileManager.default.createDirectory(atPath: app.path, withIntermediateDirectories: true)
        #expect(throws: Refusal.stillInstalled(app.name)) { try Uninstaller.remove(app, [cache], wasThere: false, home: home, actions: actions) }
        #expect(log.all == [cache.path])
        // It stood there when the list was read, shown or not (one linked from another disk is no piece of it), and he left it unticked: his own choice.
        #expect(try Uninstaller.remove(app, [cache], wasThere: true, home: home, actions: actions).moved == 1)
        let page = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/Pulse/UninstallView.swift"), encoding: .utf8)
        #expect(page.contains("Uninstaller.remove(id, chosen, wasThere: wasThere, saidUsed: saidUsed)") && page.contains("            wasThere = isThere\n"))
        // Put back while the scan ran, it counted as listed (T235).
        #expect(page.contains("let before = FileManager.default.fileExists(atPath: id.path), found = Uninstaller.scan(id)\n                return (found, before && FileManager.default.fileExists(atPath: id.path))"))
        #expect(page.contains("if case Refusal.stillInstalled = e { ticked = [] }"), "no old tick lies on the new copy's folders (T233)")
    }

    /// Steam's shortcut for a game has no id: its row did nothing when it was pressed.
    @Test func anAppWithoutAnIDIsStillAnApp() throws {
        let game = home + "/Applications/Some Game.app"
        try FileManager.default.createDirectory(atPath: game + "/Contents", withIntermediateDirectories: true)
        #expect((["CFBundleExecutable": "run.sh"] as NSDictionary).write(toFile: game + "/Contents/Info.plist", atomically: true))
        let found = try #require(Uninstaller.identity(of: game))
        #expect(found.bundleID.isEmpty && found.name == "Some Game" && UninstallRules.canUninstall(found))
        #expect(Uninstaller.scan(found, home: home, others: [], rest: OtherApps()).found.map(\.leftover) == [Leftover(kind: .app, path: game, match: .exact)])
        #expect(Uninstaller.identity(of: home + "/Applications/None.app") == nil)
    }

    /// The real apps of this Mac: whatever their number, no app's own folder is ticked for two of them.
    @Test func theOtherAppsAreReadWithTheirIDsAndGroups() {
        let none = AppIdentity(bundleID: "com.x.none", name: "None", path: "/Applications/None.app", teamID: nil)
        let rest = Uninstaller.otherApps(besides: none, home: NSHomeDirectory())
        #expect(rest.ids.contains("com.apple.mail") && rest.groups.contains { $0.contains("com.apple.") })
        let mail = AppIdentity(bundleID: "com.apple.mail", name: "Mail", path: "/System/Applications/Mail.app", teamID: nil)
        #expect(!Uninstaller.otherApps(besides: mail, home: NSHomeDirectory()).ids.contains("com.apple.mail"))
    }
}

/// The app list on a throwaway tree: top-level apps, apps one folder down, never the helpers inside a bundle.
@Suite struct UninstallerAppListTests {
    @Test func appsOneFolderDownAreListedHelpersInsideABundleAreNot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-apps-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        for d in ["/Slack.app/Contents/Helpers/Helper.app", "/Cisco Packet Tracer 9.0.1/Cisco Packet Tracer 9.0.1.app",
                  "/Cisco Packet Tracer 9.0.1/Licenses", "/Chrome Apps.localized/Tinkercad.app", "/.hidden/Ghost.app",
                  "/A/B/Deep.app"] {
            try FileManager.default.createDirectory(atPath: root + d, withIntermediateDirectories: true)
        }
        #expect(Uninstaller.appBundles(in: [root]) == [root + "/Cisco Packet Tracer 9.0.1/Cisco Packet Tracer 9.0.1.app",
                                                       root + "/Slack.app", root + "/Chrome Apps.localized/Tinkercad.app"])
    }
}

/// The header's size: an app inside its ticked installer folder is counted once, in the folder.
@Suite struct UninstallerBytesTests {
    @Test func aPieceInsideATickedPieceIsNotCountedTwice() {
        func f(_ k: Leftover.Kind, _ p: String, _ b: UInt64) -> Uninstaller.Found {
            Uninstaller.Found(leftover: Leftover(kind: k, path: p, match: .exact), bytes: b)
        }
        let app = f(.app, "/Applications/Cisco/Cisco.app", 1_247), folder = f(.app, "/Applications/Cisco", 1_380)
        let cache = f(.cache, "/Users/x/Library/Caches/com.c", 7), near = f(.cache, "/Applications/Cisco Two", 5)
        let all = [app, folder, cache, near]
        #expect(Uninstaller.bytes(of: all, ticked: Set(all.map(\.id))) == 1_380 + 7 + 5)
        #expect(Uninstaller.bytes(of: all, ticked: [app.id, cache.id]) == 1_247 + 7)
    }

    /// T196: root's move into the owner's Trash went through a link a program of his had put at the name it was to have.
    @Test func theAdministratorsMoveNeverGoesThroughALink() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("pulse-mv-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: dir) }
        try fm.createDirectory(atPath: dir + "/elsewhere", withIntermediateDirectories: true)
        fm.createFile(atPath: dir + "/a.plist", contents: Data("a".utf8))
        try fm.createSymbolicLink(atPath: dir + "/taken 1", withDestinationPath: dir + "/elsewhere")
        _ = Subprocess.run("/bin/sh", ["-c", LaunchCommand.moveShell(dir + "/a.plist", to: dir + "/taken 1")], timeout: 60)
        let gone = try fm.contentsOfDirectory(atPath: dir + "/elsewhere")
        #expect(fm.fileExists(atPath: dir + "/a.plist") && gone.isEmpty, "left where it was")
        #expect(Subprocess.run("/bin/sh", ["-c", LaunchCommand.moveShell(dir + "/a.plist", to: dir + "/free 1")], timeout: 60).succeeded)
        #expect(fm.fileExists(atPath: dir + "/free 1") && !fm.fileExists(atPath: dir + "/a.plist"))
    }

    /// macOS's own Mail is found beside an app that took its id.
    @Test func macOSsOwnAppIsKnownByTheIDItShares() {
        let fake = AppIdentity(bundleID: "com.apple.mail", name: "x", path: "/Applications/x.app", teamID: nil)
        #expect(Uninstaller.othersWithID(of: fake, home: NSHomeDirectory()).contains { $0.hasPrefix("/System/") && $0.hasSuffix("/Mail.app") })
        let mail = AppIdentity(bundleID: "com.apple.mail", name: "Mail", path: "/System/Applications/Mail.app", teamID: nil)
        #expect(!Uninstaller.othersWithID(of: mail, home: NSHomeDirectory()).contains("/System/Applications/Mail.app"))
    }
}
