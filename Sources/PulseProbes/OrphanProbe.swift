import AppKit
import Foundation
import OSLog
import PulseCore
import Security

/// Finds the leftovers of deleted apps in the owner's ~/Library (T49) and moves the ticked ones to the Trash. Reading
/// only lists folders and adds up sizes; the rules are `OrphanRules`.
public enum OrphanProbe {
    public struct Found: Sendable, Identifiable, Hashable {
        public var orphan: Orphan
        public var bytes: UInt64
        public var id: String { orphan.id }
    }

    /// Who owns an id: LaunchServices knows every app this Mac has seen, wherever it lives (Unreal in /Users/Shared,
    /// an Xcode build in DerivedData), so an app outside /Applications still counts as installed.
    public static let launchServicesOwns: @Sendable (String) -> Bool = {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
    }

    /// Every leftover group, biggest first. `vendorApps` defaults to the apps in /Applications and ~/Applications by
    /// their vendor; a test passes its own, with its own `isOwned`.
    public static func scan(home: String = NSHomeDirectory(), now: Date = Date(),
                            isOwned: (String) -> Bool = launchServicesOwns,
                            vendorApps: [String: String]? = nil, ownedGroups: Set<String>? = nil) -> [Found] {
        let started = Date()
        let fm = FileManager.default
        let entries = OrphanRules.folders(home: home).flatMap { folder in
            ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).map { (path: folder.path + "/" + $0, kind: folder.kind) }
        }
        let vendors = vendorApps ?? installedVendors(home: home)
        let groups = ownedGroups ?? appGroups(home: home)
        let found = OrphanRules.group(entries, isOwned: isOwned, ownedGroups: groups).compactMap { g -> Found? in
            let pieces = g.pieces.filter { UninstallRules.isRemovable($0.path, home: home) }
            guard !pieces.isEmpty else { return nil }
            let written = pieces.map { lastWritten($0.path) }.max() ?? .distantPast
            let reason = OrphanRules.reason(for: g.id, lastWritten: written, now: now, vendorApps: vendors)
            return Found(orphan: Orphan(bundleID: g.id, pieces: pieces, reason: reason, lastWritten: written),
                         bytes: pieces.reduce(0) { $0 + Uninstaller.size(of: $1.path) })
        }
        .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id.lowercased() < $1.id.lowercased() }
        // Counts and time, never ids or paths (CLAUDE.md, seeing production).
        let bytes = found.reduce(0) { $0 + $1.bytes }, ms = Int(Date().timeIntervalSince(started) * 1000)
        log.notice("leftovers scan: \(found.count) groups, \(bytes) bytes, \(ms) ms")
        return found
    }

    static var log: Logger { Logger(subsystem: ThisApp.bundleID, category: "disk") }

    /// Installed apps' names by their vendor (`com.docker` → "Docker"), at most two: `com.google.Keystone` named only
    /// Android Studio, while the updater is Chrome's too.
    static func installedVendors(home: String) -> [String: String] {
        var names: [String: [String]] = [:]
        for path in Uninstaller.installedApps(home: home) {
            guard let id = Bundle(path: path)?.bundleIdentifier else { continue }
            names[OrphanRules.vendor(id), default: []].append(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        }
        return names.mapValues { $0.prefix(2).joined(separator: ", ") }
    }

    /// Every app group the installed apps' signatures claim (`com.apple.security.application-groups`), macOS's own
    /// apps included. 129 apps in 258 ms on the owner's Mac (2026-11-20).
    static func appGroups(home: String) -> Set<String> {
        let system = ["/System/Applications", "/System/Applications/Utilities"]
        var out = Set<String>()
        for path in Uninstaller.installedApps(home: home) + Uninstaller.appBundles(in: system) {
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { continue }
            var info: CFDictionary?
            guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
                  let d = info as? [String: Any],
                  let ent = d[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { continue }
            out.formUnion((ent["com.apple.security.application-groups"] as? [String]) ?? [])
        }
        return out
    }

    /// The newest change to the entry or anything directly inside it. A file written deep in a cache leaves the
    /// top folders' dates alone, so this can read a busy cache as quiet; the cost of a deep walk on every name was
    /// not worth it for a list the owner reads before anything moves. Read with `stat` (resource values), never
    /// `attributesOfItem`: that one also reads extended attributes, and inside another app's container macOS held
    /// each such read for a privacy check — the first installed build's scan sat 40 s and more in `getxattr`.
    static func lastWritten(_ path: String) -> Date {
        func date(_ u: URL) -> Date? { try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        let url = URL(fileURLWithPath: path)
        var newest = date(url) ?? .distantPast
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for child in children { if let d = date(child), d > newest { newest = d } }
        return newest
    }

    public struct Result: Sendable, Equatable {
        public var moved: Int
        /// Ids whose app was installed between the scan and the click, or that are in use: none of their pieces moved.
        public var kept: [String]
        public var failed: [String]
    }

    /// Moves every piece of the ticked groups to the Trash. Each id is asked about its owner again first: an app
    /// installed since the scan gets its folders back, not taken away.
    public static func remove(_ orphans: [Orphan], home: String = NSHomeDirectory(),
                              isOwned: (String) -> Bool = launchServicesOwns,
                              moveToTrash: (String) throws -> Void = {
                                  try FileManager.default.trashItem(at: URL(fileURLWithPath: $0), resultingItemURL: nil)
                              }) -> Result {
        var r = Result(moved: 0, kept: [], failed: [])
        for o in orphans {
            // In use is locked on the page; the remover holds the same line, whatever a caller passes.
            if !o.canTick || OrphanRules.ownerCandidates(o.bundleID).contains(where: isOwned) || OrphanRules.isApple(o.bundleID) {
                r.kept.append(o.bundleID); continue
            }
            for p in o.pieces {
                // The piece must still be named after this id and sit in a safe folder: the list came from an earlier
                // scan, and the path is the only thing a move trusts.
                guard OrphanRules.bundleID(entry: (p.path as NSString).lastPathComponent, kind: p.kind) == o.bundleID,
                      UninstallRules.isRemovable(p.path, home: home) else { r.failed.append(p.path); continue }
                // Gone since the scan: nothing to move, nothing to count. `attributesOfItem` keeps a dangling link.
                guard (try? FileManager.default.attributesOfItem(atPath: p.path)) != nil else { continue }
                do { try moveToTrash(p.path); r.moved += 1 } catch { r.failed.append(p.path) }
            }
        }
        return r
    }
}
