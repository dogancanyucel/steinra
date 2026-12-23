import AppKit
import Foundation
import OSLog
import PulseCore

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
                            vendorApps: [String: String]? = nil, ownedGroups: Set<String>? = nil, uses: OrphanRules.Uses? = nil) -> [Found] {
        let started = Date(), uses = uses ?? self.uses(home: home)
        let fm = FileManager.default
        let entries = OrphanRules.folders(home: home).flatMap { folder in
            ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).map { (path: folder.path + "/" + $0, kind: folder.kind) }
        }
        let vendors = vendorApps ?? installedVendors(home: home)
        let groups = ownedGroups ?? appGroups(home: home)
        let found = OrphanRules.group(entries, isOwned: isOwned, ownedGroups: groups).compactMap { g -> Found? in
            let pieces = g.pieces.filter { UninstallRules.isRemovable($0.path, home: home) }
            guard !pieces.isEmpty else { return nil }
            let (reason, written) = judge(g.id, pieces, now: now, vendorApps: vendors, user: uses.user(of: places(pieces)))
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

    /// How sure it is that a group is nobody's, as things stand now: the scan and the move ask the same.
    private static func judge(_ id: String, _ pieces: [Leftover], now: Date, vendorApps: [String: String], user: Orphan.Reason?) -> (reason: Orphan.Reason, written: Date) {
        let looks = pieces.map { lastWritten($0.path) }, written = looks.map(\.date).max() ?? .distantPast
        return (OrphanRules.reason(for: id, lastWritten: written, isWhole: looks.allSatisfy(\.isWhole), now: now, vendorApps: vendorApps, kinds: Set(pieces.map(\.kind)), user: user), written)
    }

    /// A group's folders, each also by where its links lead: a program runs from there.
    private static func places(_ pieces: [Leftover]) -> [String] { places(pieces.map(\.path)) }
    static func places(_ paths: [String]) -> [String] { paths.flatMap { [$0, URL(fileURLWithPath: $0).resolvingSymlinksInPath().path] } }

    /// What works on this Mac by now: every process, and the jobs launchd starts, but macOS's own.
    static func uses(home: String, rows: [ProcessRow]? = ProcessProbe.shared.read(includeUnreadable: true)) -> OrphanRules.Uses {
        var running: [String: Set<String>] = [:], jobs: [String: Set<String>] = [:]
        for r in rows ?? [] {
            // Its words and its working folder too, of his own processes (macOS shows no others): `cd` there and `./run.sh`, `java -jar`, a server given `--home=` (T239).
            let words = r.uid == getuid() ? (ProcessProbe.arguments(r.pid) ?? []) + [ProcessProbe.cwd(r.pid)].compactMap { $0 } : []
            running[(r.path as NSString).lastPathComponent, default: []].formUnion([r.path] + words)
        }
        for (domain, folder) in LaunchDomain.folders(home: home) where !domain.isApple {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".plist") {
                guard let plist = NSDictionary(contentsOfFile: folder + "/" + file) as? [String: Any] else { continue }
                let item = LaunchItem(plist: plist, path: folder + "/" + file, domain: domain)
                // One whose program went with its app starts nothing, and names exactly the folders that app left behind.
                if !BackgroundProbe.isGone(item.program) { jobs[item.label, default: []].formUnion(texts(plist)) }
            }
        }
        return OrphanRules.Uses(running: rows == nil ? nil : running, jobs: jobs, home: home)
    }
    private static func texts(_ value: Any) -> [String] {
        switch value {
        case let text as String: [text]
        case let list as [Any]: list.flatMap(texts)
        case let pairs as [String: Any]: pairs.keys + pairs.values.flatMap(texts)
        default: []
        }
    }

    /// Installed apps' names by their vendor (`com.docker` → "Docker"), at most two: `com.google.Keystone` named only
    /// Android Studio, while the updater is Chrome's too.
    static func installedVendors(home: String) -> [String: String] {
        var names: [String: [String]] = [:]
        for path in Uninstaller.installedApps(home: home) {
            guard let id = Uninstaller.info(path)?["CFBundleIdentifier"] as? String else { continue }
            names[OrphanRules.vendor(id), default: []].append(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        }
        return names.mapValues { $0.prefix(2).joined(separator: ", ") }
    }

    /// Every app group the installed apps' signatures claim (`com.apple.security.application-groups`), macOS's own
    /// apps included. 129 apps in 258 ms on the owner's Mac (2026-11-20).
    static func appGroups(home: String) -> Set<String> {
        (Uninstaller.installedApps(home: home) + Uninstaller.appBundles(in: Uninstaller.systemRoots))
            .reduce(into: Set()) { $0.formUnion(Uninstaller.signature($1).groups) }
    }

    /// The newest change to the entry or anything directly inside it. A file written deep in a cache leaves the
    /// top folders' dates alone, so this can read a busy cache as quiet; the cost of a deep walk on every name was
    /// not worth it for a list the owner reads before anything moves. Read with `stat` (resource values), never
    /// `attributesOfItem`: that one also reads extended attributes, and inside another app's container macOS held
    /// each such read for a privacy check — the first installed build's scan sat 40 s and more in `getxattr`.
    /// - Returns: `isWhole` false when it is a folder that could not be listed: what was written in it nobody knows.
    static func lastWritten(_ path: String) -> (date: Date, isWhole: Bool) {
        func date(_ u: URL) -> Date? { try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        let url = URL(fileURLWithPath: path)
        var newest = date(url) ?? .distantPast
        guard DiskProbe.isFolder(path) else { return (newest, true) }
        do {
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey]) {
                if let d = date(child), d > newest { newest = d }
            }
        } catch { return (newest, false) }
        return (newest, true)
    }

    public struct Result: Sendable, Equatable {
        public var moved: Int
        /// Ids whose app was installed between the scan and the click, or that are in use: none of their pieces moved.
        public var kept: [String]
        /// Ids something has written to since the scan: they would be in use now, and none of their pieces moved.
        public var changed: [String] = []
        public var failed: [String]
    }

    /// Moves every piece of the ticked groups to the Trash. Each id is asked about its owner again first: an app
    /// installed since the scan gets its folders back, not taken away. What the scan had ticked goes only while it would tick it still: an app of the same maker's installed
    /// since may use it, and nobody had asked him (the laptop's d474bdf2, T242). His own tick stands.
    public static func remove(_ orphans: [Orphan], home: String = NSHomeDirectory(), now: Date = Date(),
                              isOwned: (String) -> Bool = launchServicesOwns, vendorApps: [String: String]? = nil, ownedGroups: Set<String>? = nil, uses: OrphanRules.Uses? = nil,
                              moveToTrash: (String) throws -> Void = {
                                  try FileManager.default.trashItem(at: URL(fileURLWithPath: $0), resultingItemURL: nil)
                              }) -> Result {
        var r = Result(moved: 0, kept: [], failed: [])
        guard !orphans.isEmpty else { return r }
        let groups = ownedGroups ?? appGroups(home: home), uses = uses ?? self.uses(home: home)
        let vendors = orphans.contains(where: \.tickedByDefault) ? vendorApps ?? installedVendors(home: home) : [:]
        for o in orphans {
            // In use is locked on the page; the remover holds the same line, whatever a caller passes.
            if !o.canTick || OrphanRules.ownerCandidates(o.bundleID).contains(where: isOwned) || OrphanRules.isApple(o.bundleID)
                || o.pieces.contains(where: { groups.contains(OrphanRules.rawName(entry: ($0.path as NSString).lastPathComponent)) }) {
                r.kept.append(o.bundleID); continue
            }
            // The list may be days old: Steinra keeps it while it runs.
            let user = uses.user(of: places(o.pieces)), (reason, written) = judge(o.bundleID, o.pieces, now: now, vendorApps: vendors, user: user)
            if written > o.lastWritten.addingTimeInterval(1) { r.changed.append(o.bundleID); continue }
            // A program that works in it by now, unless its row had said so.
            if let user, !o.saysItIsUsed(user) { r.changed.append(o.bundleID); continue }
            if o.tickedByDefault, reason != o.reason { r.changed.append(o.bundleID); continue }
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
