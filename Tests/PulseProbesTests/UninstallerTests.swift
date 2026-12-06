import Foundation
import Synchronization
import Testing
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
}
