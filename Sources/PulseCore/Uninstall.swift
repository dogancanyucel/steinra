import Foundation

/// Full uninstall (owner, 2026-11-12: "delete everything, every piece like IObit does, the ones in the ledger included").
/// macOS has no registry; its pieces are the preferences domain (cfprefsd), containers, caches, launchd jobs and the
/// installer's package receipts. This file decides WHAT belongs to an app; nothing here touches the disk.
public struct AppIdentity: Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public var path: String
    public var teamID: String?
    public init(bundleID: String, name: String, path: String, teamID: String?) {
        self.bundleID = bundleID; self.name = name; self.path = path; self.teamID = teamID
    }
}

public struct Leftover: Sendable, Equatable, Identifiable, Hashable {
    public enum Kind: String, Sendable, CaseIterable {
        case app, support, cache, preferences, container, groupContainer, state, webData, logs, launchItem, receipt, other
    }
    /// `exact`: named by the app's bundle id (or inside the app) — ticked by default. `name`: matched by the app's display
    /// name or team only — may belong to a sibling app (Office apps share one group container), so it starts unticked.
    public enum Match: String, Sendable { case exact, name }

    public var kind: Kind
    public var path: String       // a file path, or for `.receipt` the package id
    public var match: Match
    public var id: String { kind.rawValue + ":" + path }
    public init(kind: Kind, path: String, match: Match) { self.kind = kind; self.path = path; self.match = match }

    public var needsAdmin: Bool { kind == .receipt || (!path.hasPrefix("/Users/") && kind != .app) }
}

public enum UninstallRules {
    /// Where apps are installed: the owner picks from these and one folder below them.
    public static func applicationRoots(home: String) -> [String] { ["/Applications", home + "/Applications"] }

    /// Folders an uninstall may delete inside of — never the folder itself.
    public static func allowedRoots(home: String) -> [String] {
        let lib = home + "/Library"
        return applicationRoots(home: home) + [
                lib + "/Application Support", lib + "/Caches", lib + "/Preferences", lib + "/Preferences/ByHost",
                lib + "/Containers", lib + "/Group Containers", lib + "/Saved Application State", lib + "/HTTPStorages",
                lib + "/WebKit", lib + "/Cookies", lib + "/Logs", lib + "/Application Scripts", lib + "/LaunchAgents",
                "/Library/Application Support", "/Library/Caches", "/Library/Preferences", "/Library/LaunchAgents",
                "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools", "/Library/Logs"]
    }

    /// The last word on every path before it is moved: inside an allowed root, one level or more below it, no `..`,
    /// and — after resolving symlinks — still inside the same root (a link to `/` must not take `/` along).
    public static func isRemovable(_ path: String, home: String, resolve: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath }) -> Bool {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return false }
        let real = resolve(path)
        for root in allowedRoots(home: home) {
            let r = root + "/"
            if path.hasPrefix(r), real.hasPrefix(r) || real.hasPrefix(resolve(root) + "/"),
               path.count > r.count { return true }
        }
        return false
    }

    /// Apps Pulse refuses to uninstall: anything whose real location is on the sealed system volume (/System — Mail,
    /// Photos, and Safari, whose /Applications entry is a link into /System/Volumes/Preboot/Cryptexes), and Pulse itself.
    /// Apple's App Store apps in /Applications (GarageBand, iMovie, Pages…) ARE removable: the first rule refused every
    /// `com.apple.` id, and the owner asked why they never showed up (2026-11-12).
    public static func canUninstall(_ app: AppIdentity, resolve: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath }) -> Bool {
        !app.path.hasPrefix("/System/") && !resolve(app.path).hasPrefix("/System/")
            && app.bundleID != ThisApp.bundleID && !app.bundleID.isEmpty
    }

    /// Every place the app's pieces may live. The probe keeps the ones that exist.
    public static func candidates(for app: AppIdentity, home: String) -> [Leftover] {
        let id = app.bundleID, lib = home + "/Library"
        var out: [Leftover] = [Leftover(kind: .app, path: app.path, match: .exact)]
        func exact(_ k: Leftover.Kind, _ p: String) { out.append(Leftover(kind: k, path: p, match: .exact)) }
        func named(_ k: Leftover.Kind, _ p: String) { out.append(Leftover(kind: k, path: p, match: .name)) }
        for base in [lib, "/Library"] {
            exact(.support, base + "/Application Support/" + id)
            exact(.cache, base + "/Caches/" + id)
            exact(.preferences, base + "/Preferences/" + id + ".plist")
            exact(.logs, base + "/Logs/" + id)
            // A display name shorter than 3 letters, or a generic vendor folder, would match unrelated apps.
            if isSpecificName(app.name) {
                named(.support, base + "/Application Support/" + app.name)
                named(.cache, base + "/Caches/" + app.name)
                named(.logs, base + "/Logs/" + app.name)
            }
        }
        exact(.container, lib + "/Containers/" + id)
        exact(.state, lib + "/Saved Application State/" + id + ".savedState")
        exact(.webData, lib + "/HTTPStorages/" + id)
        exact(.webData, lib + "/HTTPStorages/" + id + ".binarycookies")
        exact(.webData, lib + "/WebKit/" + id)
        exact(.webData, lib + "/Cookies/" + id + ".binarycookies")
        exact(.other, lib + "/Application Scripts/" + id)
        if let folder = installerFolder(of: app.path, home: home) { named(.app, folder) }
        return out
    }

    /// The folder an installer put the app in (`/Applications/Cisco Packet Tracer 9.0.1/`, beside its maintenance tool
    /// and licences), when its name is the app's. A shared folder (`Chrome Apps.localized`, holding every Chrome web
    /// app) has another name and is never offered. Only a name match: it starts unticked.
    public static func installerFolder(of appPath: String, home: String) -> String? {
        let folder = (appPath as NSString).deletingLastPathComponent
        guard applicationRoots(home: home).contains((folder as NSString).deletingLastPathComponent) else { return nil }
        func stem(_ p: String) -> String {
            var n = (p as NSString).lastPathComponent
            for ext in [".app", ".localized"] where n.hasSuffix(ext) { n = String(n.dropLast(ext.count)) }
            return n.lowercased()
        }
        let f = stem(folder), a = stem(appPath)
        guard isSpecificName(f), a.hasPrefix(f) || f.hasPrefix(a) else { return nil }
        return folder
    }

    /// Files in a folder that belong to the app by name pattern: ByHost preferences (`<id>.<uuid>.plist`) and group
    /// containers (`<team>.<something>`, shared by every app of that team — so only a name match).
    public static func patternMatches(for app: AppIdentity, folder: String, entries: [String], home: String) -> [Leftover] {
        let lib = home + "/Library"
        switch folder {
        case lib + "/Preferences/ByHost":
            return entries.filter { $0.hasPrefix(app.bundleID + ".") && $0.hasSuffix(".plist") }
                .map { Leftover(kind: .preferences, path: folder + "/" + $0, match: .exact) }
        case lib + "/Group Containers":
            guard let team = app.teamID, !team.isEmpty else { return [] }
            return entries.filter { $0.hasPrefix(team + ".") }
                .map { Leftover(kind: .groupContainer, path: folder + "/" + $0, match: .name) }
        default:
            return []
        }
    }

    /// launchd jobs that start the app's code: their program lives inside the app, or their label carries its id.
    public static func launchItems(for app: AppIdentity, items: [LaunchItem]) -> [Leftover] {
        items.filter { !$0.domain.isApple }
            .filter { ($0.program?.hasPrefix(app.path + "/") ?? false) || $0.label == app.bundleID
                      || $0.label.hasPrefix(app.bundleID + ".") }
            .map { Leftover(kind: .launchItem, path: $0.plistPath, match: .exact) }
    }

    /// launchd jobs whose program lives inside one of the app's own folders (Steam's `steamclean` runs from
    /// ~/Library/Application Support/Steam). They inherit the folder's match: a name-matched folder gives a name match.
    public static func launchItemsInside(_ folders: [Leftover], items: [LaunchItem]) -> [Leftover] {
        items.filter { !$0.domain.isApple }.compactMap { item in
            guard let prog = item.program,
                  let folder = folders.first(where: { $0.kind != .app && $0.kind != .receipt && prog.hasPrefix($0.path + "/") })
            else { return nil }
            return Leftover(kind: .launchItem, path: item.plistPath, match: folder.match)
        }
    }

    /// Installer receipts (`pkgutil --pkgs`) named after the app's id — macOS's nearest thing to a registry entry.
    /// A receipt named only after the vendor (`com.microsoft.package.Microsoft_AutoUpdate.app`) is a name match.
    public static func receipts(for app: AppIdentity, pkgs: [String]) -> [Leftover] {
        let vendor = app.bundleID.split(separator: ".").prefix(2).joined(separator: ".")
        let short = app.name.lowercased().replacingOccurrences(of: " ", with: "")
        return pkgs.compactMap { p in
            if p == app.bundleID || p.hasPrefix(app.bundleID + ".") { return Leftover(kind: .receipt, path: p, match: .exact) }
            if p.hasPrefix(vendor + "."), short.count >= 3, p.lowercased().replacingOccurrences(of: "_", with: "").contains(short) {
                return Leftover(kind: .receipt, path: p, match: .name)
            }
            return nil
        }
    }

    /// `defaults delete <id>` empties the app's whole settings domain, so it runs only when the owner ticked the domain's
    /// own file (`~/Library/Preferences/<id>.plist`) — never because a ByHost or a /Library preferences file was ticked
    /// while the main one was left unticked to keep.
    public static func clearsPreferencesDomain(_ app: AppIdentity, selected: [Leftover], home: String) -> Bool {
        let main = home + "/Library/Preferences/" + app.bundleID + ".plist"
        return selected.contains { $0.kind == .preferences && $0.path == main }
    }

    /// Where each root-owned piece goes in the owner's Trash: `~/.Trash/<name> <stamp>`, unique inside one batch. One
    /// app's root pieces often share a name (`/Library/Application Support/<id>` and `/Library/Caches/<id>`), and
    /// `mv -n` onto a taken name moves nothing and still exits 0 — the second piece stayed while the page said "moved".
    public static func trashDestinations(for paths: [String], home: String, stamp: Int) -> [String] {
        var taken = Set<String>()
        return paths.map { p in
            let name = (p as NSString).lastPathComponent
            var dest = home + "/.Trash/\(name) \(stamp)", n = 2
            while !taken.insert(dest).inserted { dest = home + "/.Trash/\(name) \(stamp)-\(n)"; n += 1 }
            return dest
        }
    }

    static let genericNames: Set<String> = ["google", "microsoft", "apple", "adobe", "mozilla", "app", "apps", "helper",
                                            "updater", "update", "data", "cache", "caches", "logs", "settings"]

    public static func isSpecificName(_ name: String) -> Bool {
        name.count >= 3 && !genericNames.contains(name.lowercased()) && !name.contains("/")
    }
}
