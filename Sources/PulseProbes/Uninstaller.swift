import AppKit
import Foundation
import PulseCore
import Security

/// Finds and removes every piece of an app. Scanning only reads; removing moves to the Trash (or, for root-owned
/// pieces, to the owner's Trash through one macOS password prompt) and forgets package receipts.
public enum Uninstaller {
    public struct Found: Sendable, Identifiable, Hashable {
        public var leftover: Leftover
        public var bytes: UInt64
        public var id: String { leftover.id }
    }

    /// What the ticked pieces take on disk. A piece inside another ticked piece (the app inside its ticked installer
    /// folder) is already counted in it: adding it again showed Cisco Packet Tracer's 1.4 GB as 2.6 GB.
    public static func bytes(of found: [Found], ticked: Set<String>) -> UInt64 {
        let chosen = found.filter { ticked.contains($0.id) && $0.leftover.kind != .receipt }
        let paths = chosen.map(\.leftover.path)
        return chosen.filter { f in !paths.contains { f.leftover.path.hasPrefix($0 + "/") } }.reduce(0) { $0 + $1.bytes }
    }

    public static func identity(of appPath: String) -> AppIdentity? {
        guard let b = Bundle(path: appPath), let id = b.bundleIdentifier else { return nil }
        let name = (b.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        return AppIdentity(bundleID: id, name: name, path: appPath, teamID: teamID(appPath))
    }

    static func teamID(_ path: String) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any] else { return nil }
        return d[kSecCodeInfoTeamIdentifier as String] as? String
    }

    public struct Scan: Sendable {
        public var found: [Found]
        /// `pkgutil --pkgs` could not be read: the receipts are unknown, not "none" (change scan T14).
        public var receiptsUnread: Bool
    }

    public static func scan(_ app: AppIdentity, home: String = NSHomeDirectory()) -> Scan {
        let fm = FileManager.default
        var all = UninstallRules.candidates(for: app, home: home)
        for folder in [home + "/Library/Preferences/ByHost", home + "/Library/Group Containers"] {
            all += UninstallRules.patternMatches(for: app, folder: folder,
                                                 entries: (try? fm.contentsOfDirectory(atPath: folder)) ?? [], home: home)
        }
        let launch = BackgroundProbe.items(home: home)
        all += UninstallRules.launchItems(for: app, items: launch)
        all += UninstallRules.launchItemsInside(all.filter { fm.fileExists(atPath: $0.path) }, items: launch)
        let pkgs = BackgroundProbe.run("/usr/sbin/pkgutil", ["--pkgs"])?.split(separator: "\n").map(String.init)
        all += UninstallRules.receipts(for: app, pkgs: pkgs ?? [])
        var seen = Set<String>()
        let found: [Found] = all.compactMap { l in
            guard seen.insert(l.path).inserted else { return nil }
            if l.kind == .receipt { return Found(leftover: l, bytes: 0) }
            guard fm.fileExists(atPath: l.path), UninstallRules.isRemovable(l.path, home: home) else { return nil }
            return Found(leftover: l, bytes: size(of: l.path))
        }
        return Scan(found: found, receiptsUnread: pkgs == nil)
    }

    /// Allocated size of a file or folder tree.
    static func size(of path: String) -> UInt64 {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        if let v = try? url.resourceValues(forKeys: keys), v.isDirectory != true { return UInt64(v.totalFileAllocatedSize ?? 0) }
        var total: UInt64 = 0
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true })
        while let f = e?.nextObject() as? URL {
            total += UInt64((try? f.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    public struct Result: Sendable { public var moved: Int; public var forgotten: Int; public var failed: [String] }

    /// What `remove` does to the disk, so a test can run it on a throwaway folder without the owner's Trash or a
    /// password prompt.
    public struct Actions: Sendable {
        public var moveToTrash: @Sendable (String) throws -> Void
        public var admin: @Sendable (String) throws -> Void
        public static let mac = Actions(
            moveToTrash: { try FileManager.default.trashItem(at: URL(fileURLWithPath: $0), resultingItemURL: nil) },
            admin: { try LaunchControl.runAdmin($0) })
        public init(moveToTrash: @escaping @Sendable (String) throws -> Void, admin: @escaping @Sendable (String) throws -> Void) {
            self.moveToTrash = moveToTrash; self.admin = admin
        }
    }

    /// Removes the pieces the owner ticked. The app must not be running (its files are in use and it would write
    /// its preferences back).
    public static func remove(_ app: AppIdentity, _ selected: [Leftover], home: String = NSHomeDirectory(),
                              actions: Actions = .mac) throws -> Result {
        guard UninstallRules.canUninstall(app) else {
            throw Refusal.protectedApp(app.name)
        }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty {
            throw Refusal.appRunning(app.name)
        }
        var moved = 0, forgotten = 0, failed: [String] = []
        var admin: [String] = []
        /// Root-owned pieces the admin step moves; checked afterwards, because a `mv` that did nothing still exits 0.
        var rootOwned: [String] = []
        let launchByPath = Dictionary(BackgroundProbe.items(home: home).map { ($0.plistPath, $0) }, uniquingKeysWith: { a, _ in a })
        // The preferences domain lives in cfprefsd's memory too; deleting the domain first stops it writing the file back.
        if UninstallRules.clearsPreferencesDomain(app, selected: selected, home: home), BackgroundPolicy.isSafeLabel(app.bundleID) {
            // Fails harmlessly when the domain was never written; the file itself is checked by the Trash step.
            BackgroundProbe.run("/usr/bin/defaults", ["delete", app.bundleID])
        }
        for l in selected {
            switch l.kind {
            case .receipt:
                guard BackgroundPolicy.isSafeLabel(l.path) else { failed.append(l.path); continue }
                admin.append("/usr/sbin/pkgutil --forget " + LaunchCommand.shellQuote(l.path) + " >/dev/null")
                forgotten += 1
            default:
                guard UninstallRules.isRemovable(l.path, home: home) else { failed.append(l.path); continue }
                // Gone since the scan (an earlier try moved it, or the app cleaned it up): nothing to move. Sent on, a
                // failed Trash move took it for root-owned, asked for the password, and the disk check counted it moved.
                // `attributesOfItem` does not follow a final link, so a link whose target is gone is still moved.
                guard (try? FileManager.default.attributesOfItem(atPath: l.path)) != nil else { continue }
                if l.kind == .launchItem, let item = launchByPath[l.path],
                   let args = LaunchCommand.arguments(.remove, item: item, uid: getuid()) {
                    if item.domain.isDaemon { admin.append((["/bin/launchctl"] + args).map(LaunchCommand.shellQuote).joined(separator: " ") + " 2>/dev/null") }
                    // bootout fails for a job that is not loaded; the file still goes to the Trash below.
                    else { BackgroundProbe.run("/bin/launchctl", args) }
                }
                do {
                    try actions.moveToTrash(l.path)
                    moved += 1
                } catch {
                    rootOwned.append(l.path)   // root-owned: moved by the admin step below
                }
            }
        }
        let destinations = UninstallRules.trashDestinations(for: rootOwned, home: home, stamp: Int(Date().timeIntervalSince1970))
        for (path, dest) in zip(rootOwned, destinations) {
            admin.append("/bin/mv -n " + LaunchCommand.shellQuote(path) + " " + LaunchCommand.shellQuote(dest))
        }
        if !admin.isEmpty {
            do { try actions.admin(admin.joined(separator: " ; ")) } catch {
                throw Refusal.adminPartNotDone(Refusal(error))
            }
        }
        // Counted from the disk, not from the commands: a piece still in place was not moved, whatever `mv` returned.
        let stayed = rootOwned.filter { FileManager.default.fileExists(atPath: $0) }
        moved += rootOwned.count - stayed.count
        failed += stayed
        return Result(moved: moved, forgotten: forgotten, failed: failed)
    }

    /// macOS's own apps (/System/Applications) — listed so the owner sees why they cannot be removed.
    public static func systemApps() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/System/Applications")) ?? []).filter { $0.hasSuffix(".app") }
            .map { "/System/Applications/" + $0 }.sorted()
    }

    /// Apps the owner can pick: bundles in /Applications and ~/Applications, and one folder down — an installer's
    /// own folder (`/Applications/Cisco Packet Tracer 9.0.1/`, Adobe's) and Chrome's web apps
    /// (`~/Applications/Chrome Apps.localized/`). Listing only the top level hid them (measured on this Mac, 2026-11-19).
    public static func installedApps(home: String = NSHomeDirectory()) -> [String] {
        appBundles(in: UninstallRules.applicationRoots(home: home))
    }

    static func appBundles(in roots: [String]) -> [String] {
        let fm = FileManager.default
        func list(_ dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }.map { dir + "/" + $0 }
        }
        func isFolder(_ p: String) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
        return roots.flatMap { root in
            list(root).flatMap { entry -> [String] in
                if entry.hasSuffix(".app") { return [entry] }
                // Never into a bundle: a top-level .app's helpers are the app's own, not apps to pick.
                return isFolder(entry) ? list(entry).filter { $0.hasSuffix(".app") } : []
            }
        }
        .sorted { ($0 as NSString).lastPathComponent.lowercased() < ($1 as NSString).lastPathComponent.lowercased() }
    }
}
