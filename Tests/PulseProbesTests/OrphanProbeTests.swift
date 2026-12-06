import Foundation
import Synchronization
import Testing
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
        try make("Containers/com.alive.app.ShareExtension")
        try make("Application Support/com.vendor.install")
        try make("Caches/org.busy.tool", age: 1)
        let found = OrphanProbe.scan(home: home, isOwned: { $0 == "com.alive.app" }, vendorApps: ["com.vendor": "Vendor"], ownedGroups: [])
        let byID = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        #expect(Set(byID.keys) == ["org.gone.app", "com.vendor.install", "org.busy.tool"])
        #expect(byID["org.gone.app"]?.orphan.pieces.count == 2)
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
        let r = OrphanProbe.remove(found, home: home, isOwned: { $0 == "org.back.app" }, moveToTrash: { moved.add($0) })
        #expect(Set(moved.all) == [home + "/Library/Caches/org.gone.app", home + "/Library/Preferences/org.gone.app.plist"])
        #expect(r.moved == 2)
        #expect(r.kept == ["org.back.app"])
        #expect(r.failed.isEmpty)
    }

    @Test func aPieceNotNamedAfterItsGroupOrOutsideTheSafeFoldersNeverMoves() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Caches/org.gone.app")
        let forged = Orphan(bundleID: "org.gone.app", pieces: [
            Leftover(kind: .cache, path: home + "/Library/Caches/org.other.app", match: .name),
            Leftover(kind: .cache, path: home + "/Documents/org.gone.app", match: .name),
            Leftover(kind: .cache, path: home + "/Library/Caches", match: .name),
        ], reason: .likely, lastWritten: .distantPast)
        let moved = Moved()
        let r = OrphanProbe.remove([forged], home: home, isOwned: { _ in false }, moveToTrash: { moved.add($0) })
        #expect(moved.all.isEmpty)
        #expect(r.failed.count == 3)
    }

    @Test func aGroupInUseIsNeverMovedEvenWhenPassedIn() throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try make("Caches/org.busy.tool", age: 1)
        let found = OrphanProbe.scan(home: home, isOwned: { _ in false }, vendorApps: [:], ownedGroups: []).map(\.orphan)
        #expect(found.first?.section == .inUse)
        let moved = Moved()
        let r = OrphanProbe.remove(found, home: home, isOwned: { _ in false }, moveToTrash: { moved.add($0) })
        #expect(moved.all.isEmpty)
        #expect(r.kept == ["org.busy.tool"])
    }
}
