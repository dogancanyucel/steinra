import Foundation

/// Full uninstall (owner, 2026-11-12: "delete everything, every piece like IObit does, the ones in the ledger included").
/// macOS has no registry; its pieces are the preferences domain (cfprefsd), containers, caches, launchd jobs and the
/// installer's package receipts. This file decides WHAT belongs to an app; nothing here touches the disk.
public struct AppIdentity: Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public var path: String
    public var teamID: String?
    /// The app groups its signature claims (`com.apple.security.application-groups`), named as their folders are.
    public var groups: [String]
    /// The root helpers its Info.plist installs (`SMPrivilegedExecutables`), by their launchd labels.
    public var helpers: [String]
    /// The ids of the extensions and helpers it carries: macOS gives each a container and a script folder of its own.
    public var parts: [String]
    public init(bundleID: String, name: String, path: String, teamID: String?, groups: [String] = [], helpers: [String] = [], parts: [String] = []) {
        self.bundleID = bundleID; self.name = name; self.path = path; self.teamID = teamID; self.groups = groups; self.helpers = helpers; self.parts = parts
    }
}

/// What the rules ask of the other apps on this Mac: their ids, and the app groups their signatures claim.
public struct OtherApps: Sendable, Equatable {
    public var ids: [String]
    public var groups: Set<String>
    /// The root helpers their Info.plists install.
    public var helpers: Set<String>
    /// The ids they carry (`AppIdentity.parts`).
    public var parts: Set<String>
    public init(ids: [String] = [], groups: Set<String> = [], helpers: Set<String> = [], parts: Set<String> = []) {
        self.ids = ids; self.groups = groups; self.helpers = helpers; self.parts = parts
    }

    /// Whether `name` is another app's id or a name under it, although it may begin with `own`: Chrome Canary's id continues
    /// Chrome's, and uninstalling Chrome had Canary's settings, jobs and receipts ticked (T206).
    func claims(_ name: String, besides own: String) -> Bool {
        ids.contains { $0 != own && (name == $0 || name.hasPrefix($0 + ".")) && !own.hasPrefix($0 + ".") }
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

    public var needsAdmin: Bool { kind == .receipt || path.hasPrefix("/Library/") }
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
        !isSealed(app.path, resolve: resolve) && app.bundleID != ThisApp.bundleID
    }

    /// Whether an app lies on the sealed system volume, whatever folder its entry stands in.
    public static func isSealed(_ path: String, resolve: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath }) -> Bool {
        path.hasPrefix("/System/") || resolve(path).hasPrefix("/System/")
    }

    /// An id that can name an app's own folders and settings: two or more parts, each beginning with a letter or a digit.
    /// "Google" is the folder of every Google app and ".GlobalPreferences" every program's settings (T206), "Google/Chrome"
    /// and "-g" were the first two seen (T196).
    static func isPlainID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && id.count <= 200 && parts.allSatisfy { part in
            part.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } == true
                && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }

    /// Where macOS and the frameworks put what they name after an id in the owner's Library: the app's, or one of its parts'.
    static func places(of id: String, library lib: String) -> [(kind: Leftover.Kind, path: String)] {
        [(.container, lib + "/Containers/" + id), (.state, lib + "/Saved Application State/" + id + ".savedState"), (.webData, lib + "/HTTPStorages/" + id),
         (.webData, lib + "/HTTPStorages/" + id + ".binarycookies"), (.webData, lib + "/WebKit/" + id), (.webData, lib + "/Cookies/" + id + ".binarycookies"),
         (.other, lib + "/Application Scripts/" + id)]
    }

    /// The places of the extensions and helpers the app carries: Keka's Finder extension left a container and a script folder nobody was told of
    /// (T206). An id under the app's own that no other app carries is the app's alone; any other may be a sibling's too (Xcode's, TeamViewer's), so
    /// it is a name match, and one that is another app's own or macOS's is not the app's to give away.
    public static func parts(of app: AppIdentity, home: String, others: OtherApps = OtherApps()) -> [Leftover] {
        let lib = home + "/Library"
        return Set(app.parts).subtracting([app.bundleID]).sorted().flatMap { id -> [Leftover] in
            guard isPlainID(id), !others.ids.contains(id), !others.claims(id, besides: app.bundleID), !OrphanRules.isApple(id) || OrphanRules.isApple(app.bundleID) else { return [] }
            let match: Leftover.Match = isPlainID(app.bundleID) && id.hasPrefix(app.bundleID + ".") && !others.parts.contains(id) ? .exact : .name
            let named: [(kind: Leftover.Kind, path: String)] = [(.support, lib + "/Application Support/" + id), (.cache, lib + "/Caches/" + id), (.preferences, lib + "/Preferences/" + id + ".plist")]
            return (named + places(of: id, library: lib)).map { Leftover(kind: $0.kind, path: $0.path, match: match) }
        }
    }

    /// Every place the app's pieces may live. The probe keeps the ones that exist.
    public static func candidates(for app: AppIdentity, home: String) -> [Leftover] {
        let id = app.bundleID, lib = home + "/Library"
        var out: [Leftover] = [Leftover(kind: .app, path: app.path, match: .exact)]
        // An id is part of these paths: one that is no plain id would name another app's folder.
        let plain = isPlainID(id)
        func exact(_ k: Leftover.Kind, _ p: String) { if plain { out.append(Leftover(kind: k, path: p, match: .exact)) } }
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
        for place in places(of: id, library: lib) { exact(place.kind, place.path) }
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

    /// Files in a folder that belong to the app by name: ByHost preferences (`<id>.<uuid>.plist`) and its app groups' folders.
    /// The signature names the groups, whatever they are called (WhatsApp keeps its messages in
    /// `group.net.whatsapp.WhatsApp.shared`, 663 MB the page never showed, T206): one no other installed app claims is the
    /// app's own. A name with the maker's team in front that nobody claims is only a name match, and one that another app
    /// claims, or that carries another app's id or macOS's, is not this app's at all.
    public static func patternMatches(for app: AppIdentity, folder: String, entries: [String], home: String, others: OtherApps = OtherApps()) -> [Leftover] {
        let lib = home + "/Library"
        switch folder {
        case lib + "/Preferences/ByHost":
            guard isPlainID(app.bundleID) else { return [] }
            return entries.filter { $0.hasPrefix(app.bundleID + ".") && $0.hasSuffix(".plist") && !others.claims($0, besides: app.bundleID) }
                .map { Leftover(kind: .preferences, path: folder + "/" + $0, match: .exact) }
        case lib + "/Group Containers", lib + "/Application Scripts":
            let kind: Leftover.Kind = folder.hasSuffix("Scripts") ? .other : .groupContainer
            return entries.compactMap { entry in
                let shared = others.groups.contains(entry)
                if app.groups.contains(entry) { return Leftover(kind: kind, path: folder + "/" + entry, match: shared ? .name : .exact) }
                guard kind == .groupContainer, !shared, let team = app.teamID, !team.isEmpty, entry.hasPrefix(team + ".") else { return nil }
                if let id = OrphanRules.bundleID(entry: entry, kind: kind), OrphanRules.isApple(id) || others.claims(id, besides: app.bundleID) { return nil }
                return Leftover(kind: kind, path: folder + "/" + entry, match: .name)
            }
        default:
            return []
        }
    }

    /// Folders of the app inside its maker's one: `Google/Chrome`, `JetBrains/DataGrip2026.2`, `Google/AndroidStudio2026.1.3`.
    /// The child is the app's name, alone or with a version after it ("Chrome Canary" is another app). Name matches:
    /// Chrome's profiles are here, 4.7 GB the page said nothing about (T206).
    /// - children: what a folder of `base` holds.
    public static func inMakersFolder(for app: AppIdentity, base: String, kind: Leftover.Kind, entries: [String], children: (String) -> [String]) -> [Leftover] {
        func plain(_ s: some StringProtocol) -> String { s.lowercased().filter { !" -_".contains($0) } }
        let parts = app.bundleID.split(separator: ".")
        guard parts.count >= 3, isSpecificName(app.name) else { return [] }
        let maker = plain(parts[1]), name = plain(app.name)
        guard maker.count >= 3, name.count >= 3 else { return [] }
        return entries.filter { plain($0) == maker || maker.count >= 5 && plain($0).hasPrefix(maker) }.flatMap { folder in
            children(base + "/" + folder).filter { child in
                let c = plain(child), rest = c.dropFirst(name.count)
                return c.hasPrefix(name) && (rest.isEmpty || rest.first!.isNumber && rest.allSatisfy { $0.isNumber || $0 == "." })
            }
            .map { Leftover(kind: kind, path: base + "/" + folder + "/" + $0, match: .name) }
        }
    }

    /// Where macOS keeps the tools an app's root jobs run, apart from the app.
    public static let helperTools = "/Library/PrivilegedHelperTools"  // not words: a path
    /// Id prefixes many makers share (a code host, a framework): they tell nothing about who made an app.
    static let sharedVendors: Set<String> = ["com.apple", "io.github", "com.github", "io.gitlab", "com.electron", "com.yourcompany", "com.example"]

    /// launchd jobs that belong to the app, each with the tool it runs when that lies in macOS's folder for such tools and no
    /// other job runs it. Its own (exact): the program lies inside the app, the app's Info.plist installs it, the job names the
    /// app (`AssociatedBundleIdentifiers`), or its label carries the app's id. The maker's others are name matches: uninstalling
    /// Docker or TeamViewer left their root helpers running without a word (T206).
    public static func launchItems(for app: AppIdentity, items: [LaunchItem], others: OtherApps = OtherApps()) -> [Leftover] {
        let maker = app.bundleID.split(separator: ".").prefix(2).joined(separator: ".").lowercased()
        // A Chrome web app's id continues Chrome's: the maker's other jobs are Chrome's matter, not its.
        let isPart = others.ids.contains { app.bundleID.hasPrefix($0 + ".") }
        func match(_ item: LaunchItem) -> Leftover.Match? {
            if item.program?.hasPrefix(app.path + "/") ?? false { return .exact }
            // Two apps of one maker may install one helper: the other still needs it.
            let shared = others.helpers.contains(item.label) || item.associated.contains { $0 != app.bundleID && others.ids.contains($0) }
            if app.helpers.contains(item.label) || !app.bundleID.isEmpty && item.associated.contains(app.bundleID) { return shared ? .name : .exact }
            guard isPlainID(app.bundleID), !others.claims(item.label, besides: app.bundleID) else { return nil }
            if item.label == app.bundleID || item.label.hasPrefix(app.bundleID + ".") { return .exact }
            let inAnApp = applicationRoots(home: "").contains { item.program?.hasPrefix($0 + "/") ?? false } || item.program?.contains("/Applications/") ?? false
            guard !shared, !inAnApp, !isPart, !sharedVendors.contains(maker), item.label.lowercased().hasPrefix(maker + ".") else { return nil }
            return .name
        }
        let own = items.filter { !$0.domain.isApple }.compactMap { i in match(i).map { (item: i, match: $0) } }
        let ownPaths = Set(own.map(\.item.plistPath)), taken = Set(items.filter { !ownPaths.contains($0.plistPath) }.compactMap(\.program))
        return own.flatMap { item, match -> [Leftover] in
            let job = Leftover(kind: .launchItem, path: item.plistPath, match: match)
            guard let tool = item.program, tool.hasPrefix(helperTools + "/"), !taken.contains(tool) else { return [job] }
            return [job, Leftover(kind: .launchItem, path: tool, match: match)]
        }
    }

    /// A program that runs from inside the app although the app itself is closed: Xcode's own Python runs scripts of his (seen
    /// 2026-12-22 with Xcode closed), and moving the app would break them. Not an extension - Finder's and the share sheet's run
    /// for as long as they are switched on, and nobody can quit one - nor a job whose launchd item is ended first, with what it started.
    public static func holder(of app: AppIdentity, running: [ProcessRow], endedFirst: Set<String>,
                              resolve: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath }) -> String? {
        let roots = [app.path + "/", resolve(app.path) + "/"], byPID = Dictionary(running.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        // The app's own programs only: a job may run `/bin/sh`, and so does a script of his that uses a tool of the app.
        let endedFirst = endedFirst.filter { program in roots.contains { program.hasPrefix($0) } }
        func endsFirst(_ row: ProcessRow) -> Bool {
            var at: ProcessRow? = row
            for _ in 0..<ActiveWork.depth {
                guard let now = at else { return false }
                if endedFirst.contains(now.path) { return true }
                at = now.ppid > 1 ? byPID[now.ppid] : nil
            }
            return false
        }
        return running.first { r in roots.contains { r.path.hasPrefix($0) } && !r.path.contains(".appex/") && !endsFirst(r) }
            .map { ($0.path as NSString).lastPathComponent }
    }

    /// The ticks on the list read after a removal: one the scan had set on a piece that was the app's alone goes when another app shares it by
    /// now. Kept, the next press took what the first had left for that app (T206). And a tick set before its row named who works there is no answer to that: refused at the first
    /// press, the folder went at the second (T242, as T239 on Leftovers).
    /// - said, says: the rows that named somebody before, and those that do now.
    public static func ticks(_ ticked: Set<String>, before: [Leftover], now: [Leftover], said: Set<String> = [], says: Set<String> = []) -> Set<String> {
        let setByTheScan = Set(before.filter { $0.match == .exact }.map(\.id))
        return ticked.intersection(now.filter { $0.match == .exact || !setByTheScan.contains($0.id) }.map(\.id)).subtracting(says.subtracting(said))
    }

    /// The list he ticked may be days old, and the page keeps it: of what he chose, what is still this app's. Excel installed since shares
    /// Office's folder with Word, and Word's uninstall took it, ticked by itself when Word was alone (T206).
    /// - now: what belongs to the app by now; nil when it was not asked. Receipts are only a line of the installer's list.
    public static func stillOwn(_ chosen: [Leftover], now: [Leftover]?, exists: (String) -> Bool) -> (own: [Leftover], claimed: [Leftover]) {
        guard let now else { return (chosen, []) }
        let match = Dictionary(now.map { ($0.path, $0.match) }, uniquingKeysWith: { a, _ in a })
        func isClaimed(_ l: Leftover) -> Bool {
            l.kind != .receipt && (match[l.path] == nil || l.match == .exact && match[l.path] == .name) && exists(l.path)
        }
        return (chosen.filter { !isClaimed($0) }, chosen.filter(isClaimed))
    }

    /// A folder found by the app's name alone may be another program's: who works in it is asked for these, and said on the row. One named by the app's id is its own, and so is what
    /// runs there; the installer's folder holds the app itself.
    public static func mayBeAnothers(_ l: Leftover) -> Bool { l.match == .name && ![.app, .preferences, .launchItem, .receipt].contains(l.kind) }

    /// Of what he chose, the folders something works in by now that their rows had not said: his tick was no answer to that (the laptop's d474bdf2; T242). Not known is no "nobody".
    public static func usedSince(_ chosen: [Leftover], said: Set<String>, user: ([String]) -> Orphan.Reason?) -> [Leftover] {
        chosen.filter { mayBeAnothers($0) && !said.contains($0.id) && user([$0.path]) != nil }
    }

    /// The app came back since its pieces were listed without it: the page keeps the list of what an uninstall left, for days (T223 on Windows).
    /// - wasThere: whether the app stood at its place when the list was read. Told by the list's own pieces, an app linked from another disk, which is
    ///   never one of them, was "back" at every press, and an installer's folder passed for the app (T233).
    public static func isBack(_ app: AppIdentity, wasThere: Bool, exists: (String) -> Bool) -> Bool { !wasThere && exists(app.path) }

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

    /// The pieces as they are offered when another installed app carries the same id: a second copy of the app, or an app that
    /// took another one's id. What is named after the id is then as much the other's, so it is shown unticked; and not at all
    /// when the other one is part of macOS: an app calling itself com.apple.mail had Mail's own data listed, ticked (T196).
    /// The app itself and the launchd jobs that run from inside it stay its own.
    /// - others: the other apps' bundle paths, resolved.
    public static func shared(_ pieces: [Leftover], app: AppIdentity, others: [String], launch: [LaunchItem]) -> [Leftover] {
        guard !others.isEmpty else { return pieces }
        let sealed = others.contains { $0.hasPrefix("/System/") }
        let own = Set(launch.filter { $0.program?.hasPrefix(app.path + "/") ?? false }.map(\.plistPath))
        return pieces.compactMap { p in
            if p.match == .name || p.kind == .app || own.contains(p.path) { return p }
            return sealed ? nil : Leftover(kind: p.kind, path: p.path, match: .name)
        }
    }

    /// Installer receipts (`pkgutil --pkgs`) named after the app's id — macOS's nearest thing to a registry entry.
    /// A receipt named only after the vendor (`com.microsoft.package.Microsoft_AutoUpdate.app`) is a name match.
    public static func receipts(for app: AppIdentity, pkgs: [String], others: OtherApps = OtherApps()) -> [Leftover] {
        guard isPlainID(app.bundleID) else { return [] }
        let vendor = app.bundleID.split(separator: ".").prefix(2).joined(separator: ".")
        let short = app.name.lowercased().replacingOccurrences(of: " ", with: "")
        return pkgs.compactMap { p in
            if others.claims(p, besides: app.bundleID) { return nil }
            if p == app.bundleID || p.hasPrefix(app.bundleID + ".") { return Leftover(kind: .receipt, path: p, match: .exact) }
            if p.hasPrefix(vendor + "."), short.count >= 3, p.lowercased().replacingOccurrences(of: "_", with: "").contains(short) {
                return Leftover(kind: .receipt, path: p, match: .name)
            }
            return nil
        }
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
