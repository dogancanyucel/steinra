import Foundation
import Synchronization
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// The leftovers scan and removal on a throwaway home (T49): what is listed, what moves, what is kept.
@Suite struct OrphanProbeTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-orphan-\(UUID().uuidString)").path

    func make(_ rel: String, file: Bool = false, age days: Double = 90) throws {
        let p = home + "/Library/" + rel
        let fm = FileManager.default
        if file {
            try fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 5000).write(to: URL(fileURLWithPath: p))
        } else {
            try fm.createDirectory(atPath: p, withIntermediateDirectories: true)
        }
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: p)
    }

    @Test func aDeadAppsPiecesAreOneGroupAndALivingAppsAreNotListed() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Caches/org.gone.app")
        try make("Preferences/org.gone.app.plist", file: true)
        try make("Containers/org.gone.app")
        try make("Preferences/com.android.Emulator.plist", file: true, age: 104)
        try make("Containers/com.alive.app.ShareExtension")
        try make("Application Support/com.vendor.install")
        try make("Caches/org.busy.tool", age: 1)
        let found = OrphanProbe.scan(home: home, isOwned: { $0 == "com.alive.app" }, vendorApps: ["com.vendor": "Vendor"], ownedGroups: [])
        let byID = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        #expect(Set(byID.keys) == ["org.gone.app", "com.vendor.install", "org.busy.tool", "com.android.Emulator"])
        #expect(byID["org.gone.app"]?.orphan.pieces.count == 3)
        #expect(byID["com.android.Emulator"]?.orphan.reason == .unproven, "settings alone: no app is proven gone")
        #expect(byID["org.gone.app"]?.orphan.reason == .likely)
        #expect((byID["org.gone.app"]?.bytes ?? 0) >= 5000)
        #expect(byID["com.vendor.install"]?.orphan.reason == .vendorInstalled(app: "Vendor"))
        #expect(byID["org.busy.tool"]?.orphan.reason == .recentlyWritten(days: 1))
    }

    final class Moved: Sendable {
        let paths = Mutex<[String]>([])
        func add(_ p: String) { paths.withLock { $0.append(p) } }
        var all: [String] { paths.withLock { $0 } }
    }

    @Test func removalMovesTheTickedPiecesAndKeepsAnAppInstalledSinceTheScan() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Caches/org.gone.app")
        try make("Preferences/org.gone.app.plist", file: true)
        try make("Caches/org.back.app")
        let found = OrphanProbe.scan(home: home, isOwned: { _ in false }, vendorApps: [:], ownedGroups: []).map(\.orphan)
        let moved = Moved()
        // org.back.app was installed again after the scan: its folder must stay.
        let r = OrphanProbe.remove(found, home: home, isOwned: { $0 == "org.back.app" }, ownedGroups: [], moveToTrash: { moved.add($0) })
        #expect(Set(moved.all) == [home + "/Library/Caches/org.gone.app", home + "/Library/Preferences/org.gone.app.plist"])
        #expect(r.moved == 2)
        #expect(r.kept == ["org.back.app"])
        #expect(r.failed.isEmpty)
    }

    @Test func aPieceNotNamedAfterItsGroupOrOutsideTheSafeFoldersNeverMoves() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Caches/org.gone.app")
        var forged = Orphan(bundleID: "org.gone.app", pieces: [
            Leftover(kind: .cache, path: home + "/Library/Caches/org.other.app", match: .name),
            Leftover(kind: .cache, path: home + "/Documents/org.gone.app", match: .name),
            Leftover(kind: .cache, path: home + "/Library/Caches", match: .name),
        ], reason: .unproven, lastWritten: Date())
        let moved = Moved()
        // Nobody works there: the Mac's own list held a command with "$HOME/Library/Caches/…" in it, which reads as this home's (2026-12-24).
        let nobody = OrphanRules.Uses(running: [:], jobs: [:], home: home)
        func remove() -> OrphanProbe.Result { OrphanProbe.remove([forged], home: home, isOwned: { _ in false }, ownedGroups: [], uses: nobody, moveToTrash: { moved.add($0) }) }
        let first = remove()
        #expect(first.failed.count == 3, "\(first)")
        forged.reason = .likely
        #expect(remove().changed == ["org.gone.app"], "one the scan would not tick")
        #expect(moved.all.isEmpty)
    }

    @Test func aGroupInUseIsNeverMovedEvenWhenPassedIn() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Caches/org.busy.tool", age: 1)
        let found = OrphanProbe.scan(home: home, isOwned: { _ in false }, vendorApps: [:], ownedGroups: []).map(\.orphan)
        #expect(found.first?.section == .inUse)
        let moved = Moved()
        let r = OrphanProbe.remove(found, home: home, isOwned: { _ in false }, ownedGroups: [], moveToTrash: { moved.add($0) })
        #expect(moved.all.isEmpty)
        #expect(r.kept == ["org.busy.tool"])
    }

    /// T237: an app dragged to the Trash leaves its helper running and its startup job behind. Quiet for months, their folders were "not used", and ticked.
    @Test func whatStillWorksInAFolderIsToldAndNotTickedByItself() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        let script = home + "/Library/Application Support/org.gone.app/helper.sh"
        try make("Containers/org.gone.app")
        try make("Application Support/org.gone.app/helper.sh", file: true)
        try Data("sleep 300; true\n".utf8).write(to: URL(fileURLWithPath: script))
        for old in [script, (script as NSString).deletingLastPathComponent] { try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-90 * 86_400)], ofItemAtPath: old) }
        func look() throws -> Orphan { try #require(OrphanProbe.scan(home: home, isOwned: { _ in false }, vendorApps: [:], ownedGroups: []).first).orphan }
        let free = try look(), moved = Moved()
        #expect(free.reason == .likely && free.pieces.count == 2, "set up")
        func remove(_ row: Orphan) -> OrphanProbe.Result { OrphanProbe.remove([row], home: home, isOwned: { _ in false }, ownedGroups: [], moveToTrash: { moved.add($0) }) }
        let helper = Process()
        (helper.executableURL, helper.arguments) = (URL(fileURLWithPath: "/bin/sh"), [script])
        try helper.run()
        var asleep: Int32?
        defer { helper.terminate(); if let asleep { kill(asleep, SIGKILL) } }
        // macOS's sh starts another shell in its place, and in that moment nobody can read its words. They could be read before it as well: only the script's own `sleep` says
        // that it is over (T307).
        try #require(soon {
            asleep = ProcessProbe.shared.read()?.first { $0.ppid == helper.processIdentifier && $0.path == "/bin/sleep" }?.pid
            return asleep != nil
        })
        let told = try look()
        guard case .running(let program) = told.reason else { Issue.record("\(told.reason)"); return }
        #expect(program.hasSuffix("sh"))
        #expect(remove(free).changed == ["org.gone.app"] && moved.all.isEmpty, "it runs since the scan")
        #expect(remove(told).moved == 2, "he was told, and ticked it")
        helper.terminate()
        Subprocess.waitForExit(helper, seconds: 60)
        // `cd` there and `./x`: only the working folder names it. And a folder that is a link to another one.
        func working(in folder: String) throws -> Orphan.Reason {
            let here = Process()
            (here.executableURL, here.arguments, here.currentDirectoryURL) = (URL(fileURLWithPath: "/bin/sleep"), ["300"], URL(fileURLWithPath: folder))
            try here.run()
            defer { here.terminate(); Subprocess.waitForExit(here, seconds: 60) }
            return try look().reason
        }
        #expect(try working(in: (script as NSString).deletingLastPathComponent) == .running("sleep"))
        // Inside the same folder of Library: one that leads out of it is never offered.
        let away = home + "/Library/Caches/elsewhere"
        try make("Caches/elsewhere")
        try FileManager.default.createSymbolicLink(atPath: home + "/Library/Caches/org.gone.app", withDestinationPath: away)
        let quiet = timeval(tv_sec: Int(Date().timeIntervalSince1970) - 90 * 86_400, tv_usec: 0)
        try #require(lutimes(home + "/Library/Caches/org.gone.app", [quiet, quiet]) == 0, "the link is as old as the rest")
        #expect(try working(in: away) == .running("sleep"))
        try FileManager.default.removeItem(atPath: home + "/Library/Caches/org.gone.app")
        try make("LaunchAgents")
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Label": "org.gone.helper", "ProgramArguments": [script]], format: .xml, options: 0)
        try plist.write(to: URL(fileURLWithPath: home + "/Library/LaunchAgents/org.gone.helper.plist"))
        #expect(try look().reason == .startedBy("org.gone.helper"))
        let dead = try PropertyListSerialization.data(fromPropertyList: ["Label": "org.gone.helper", "ProgramArguments": [home + "/Gone.app/Contents/MacOS/helper", script]], format: .xml, options: 0)
        try dead.write(to: URL(fileURLWithPath: home + "/Library/LaunchAgents/org.gone.helper.plist"))
        #expect(try look().reason == .likely, "its program went with the app: it starts nothing")
    }

    /// T242: macOS keeps another app's container shut until he allows it ("access data from other apps"). Of a folder nobody can list only its own date is known, and every old
    /// one was "not used", and ticked.
    @Test func aFolderThatCannotBeListedIsNotCalledUnused() throws {
        let shut = home + "/Library/Containers/org.gone.app", fm = FileManager.default
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shut); try? fm.removeItem(atPath: home) }
        try make("Containers/org.gone.app")
        try make("Preferences/org.gone.app.plist", file: true)
        func look() throws -> Orphan { try #require(OrphanProbe.scan(home: home, isOwned: { _ in false }, vendorApps: [:], ownedGroups: []).first).orphan }
        let free = try look(), moved = Moved()
        #expect(free.tickedByDefault, "set up")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: shut)
        #expect(try look().reason == .unproven)
        #expect(OrphanProbe.remove([free], home: home, isOwned: { _ in false }, vendorApps: [:], ownedGroups: [], moveToTrash: { moved.add($0) }).changed == ["org.gone.app"] && moved.all.isEmpty)
    }

    /// T242: what the scan had ticked goes only while it would tick it still. An app of the same maker's installed since may use the folder, and nobody had asked him.
    @Test func whatTheScanTickedStaysOnceItsMakerHasAnApp() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Containers/org.gone.app")
        let maker = ["org.gone": "Gone Two"], moved = Moved()
        func look(_ vendors: [String: String]) throws -> Orphan { try #require(OrphanProbe.scan(home: home, isOwned: { _ in false }, vendorApps: vendors, ownedGroups: []).first).orphan }
        func remove(_ row: Orphan, _ vendors: [String: String]) -> OrphanProbe.Result {
            OrphanProbe.remove([row], home: home, isOwned: { _ in false }, vendorApps: vendors, ownedGroups: [], moveToTrash: { moved.add($0) })
        }
        let ticked = try look([:]), his = try look(maker)
        #expect(ticked.tickedByDefault && his.reason == .vendorInstalled(app: "Gone Two"), "set up")
        #expect(remove(ticked, maker).changed == ["org.gone.app"] && moved.all.isEmpty)
        #expect(remove(ticked, [:]).moved == 1 && remove(his, maker).moved == 1 && remove(his, [:]).moved == 1, "what he ticked himself, told of the maker's app, is his choice")
    }

    /// T206: the list may be days old. A folder a tool has written to since, or a group an app claims by now, stays.
    @Test func whatChangedSinceTheScanStays() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Containers/org.gone.app")
        try make("Caches/org.woken.tool")
        try make("Group Containers/group.org.claimed.app")
        let found = OrphanProbe.scan(home: home, isOwned: { _ in false }, vendorApps: [:], ownedGroups: []).map(\.orphan)
        try Data("x".utf8).write(to: URL(fileURLWithPath: home + "/Library/Caches/org.woken.tool/new"))
        let moved = Moved()
        let r = OrphanProbe.remove(found, home: home, isOwned: { _ in false }, ownedGroups: ["group.org.claimed.app"], moveToTrash: { moved.add($0) })
        #expect(moved.all == [home + "/Library/Containers/org.gone.app"])
        #expect(r.changed == ["org.woken.tool"] && r.kept == ["org.claimed.app"])
    }
}
