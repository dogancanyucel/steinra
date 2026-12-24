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
        /// Who works in a folder that may be another program's (`UninstallRules.mayBeAnothers`).
        public var user: Orphan.Reason?
        public var id: String { leftover.id }
    }

    /// The rows that name who works there.
    public static func used(_ found: [Found]) -> Set<String> { Set(found.filter { $0.user != nil }.map(\.id)) }

    /// What the ticked pieces take on disk. A piece inside another ticked piece (the app inside its ticked installer
    /// folder) is already counted in it: adding it again showed Cisco Packet Tracer's 1.4 GB as 2.6 GB.
    public static func bytes(of found: [Found], ticked: Set<String>) -> UInt64 {
        let chosen = found.filter { ticked.contains($0.id) && $0.leftover.kind != .receipt }
        let paths = chosen.map(\.leftover.path)
        return chosen.filter { f in !paths.contains { f.leftover.path.hasPrefix($0 + "/") } }.reduce(0) { $0 + $1.bytes }
    }

    /// nil only for a path that holds no bundle. One without an id (Steam's shortcut for a game) is still an app he can remove.
    public static func identity(of appPath: String) -> AppIdentity? {
        guard let info = info(appPath) else { return nil }
        let name = (info["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        let signed = signature(appPath)
        return AppIdentity(bundleID: info["CFBundleIdentifier"] as? String ?? "", name: name, path: appPath, teamID: signed.team, groups: signed.groups,
                           helpers: (info["SMPrivilegedExecutables"] as? [String: Any]).map { $0.keys.sorted() } ?? [], parts: parts(in: appPath))
    }

    /// The ids of the extensions, login items and helpers in the places macOS runs an app's own ones from. Not what a framework carries: a
    /// crash reporter or an updater there is in many apps.
    static func parts(in app: String) -> [String] {
        let ids = ["PlugIns", "Extensions", "XPCServices", "Library/LoginItems"].flatMap { name -> [String] in
            let folder = app + "/Contents/" + name
            return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { ["appex", "xpc", "app"].contains(($0 as NSString).pathExtension) }
                .compactMap { info(folder + "/" + $0)?["CFBundleIdentifier"] as? String }
        }
        return Set(ids).sorted()
    }

    /// A bundle's Info.plist, read each time: a `Bundle` object stays in memory for good.
    static func info(_ path: String) -> [String: Any]? { CFBundleCopyInfoDictionaryForURL(URL(fileURLWithPath: path) as CFURL) as? [String: Any] }

    /// The team that signed a bundle and the app groups its signature claims.
    static func signature(_ path: String) -> (team: String?, groups: [String]) {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any] else { return (nil, []) }
        let rights = d[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        return (d[kSecCodeInfoTeamIdentifier as String] as? String, rights?["com.apple.security.application-groups"] as? [String] ?? [])
    }

    /// Every other app the owner could pick, and macOS's own: whose ids and groups are not this app's.
    static func otherApps(besides app: AppIdentity, home: String) -> OtherApps {
        func real(_ p: String) -> String { (p as NSString).resolvingSymlinksInPath }
        let mine = real(app.path)
        var out = OtherApps()
        for p in installedApps(home: home) + appBundles(in: systemRoots) where real(p) != mine {
            let plist = info(p)
            if let id = plist?["CFBundleIdentifier"] as? String, id != app.bundleID { out.ids.append(id) }
            out.helpers.formUnion((plist?["SMPrivilegedExecutables"] as? [String: Any])?.keys.map { $0 } ?? [])
            out.groups.formUnion(signature(p).groups)
            out.parts.formUnion(parts(in: p))
        }
        return out
    }
    static let systemRoots = ["/System/Applications", "/System/Applications/Utilities"]

    public struct Scan: Sendable {
        public var found: [Found]
        /// `pkgutil --pkgs` could not be read: the receipts are unknown, not "none" (change scan T14).
        public var receiptsUnread: Bool
    }

    /// The other installed apps with this app's id: in the folders apps are installed in, or part of macOS.
    static func othersWithID(of app: AppIdentity, home: String) -> [String] {
        func real(_ p: String) -> String { (p as NSString).resolvingSymlinksInPath }
        let mine = real(app.path), roots = UninstallRules.applicationRoots(home: home).map { real($0) + "/" } + ["/System/"]
        return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID).map { real($0.path) }
            .filter { p in p != mine && roots.contains { p.hasPrefix($0) } && FileManager.default.fileExists(atPath: p) }
    }

    /// What belongs to the app, whether it is there or not, and without sizes.
    /// - others: the other installed apps with the same id (`othersWithID`); - rest: every other app's id and groups. A test
    ///   passes its own.
    static func pieces(of app: AppIdentity, home: String, others: [String]? = nil, rest: OtherApps? = nil) -> (all: [Leftover], receiptsUnread: Bool) {
        let fm = FileManager.default, rest = rest ?? otherApps(besides: app, home: home)
        func list(_ p: String) -> [String] { (try? fm.contentsOfDirectory(atPath: p)) ?? [] }
        var all = UninstallRules.candidates(for: app, home: home) + UninstallRules.parts(of: app, home: home, others: rest)
        for folder in ["/Preferences/ByHost", "/Group Containers", "/Application Scripts"].map({ home + "/Library" + $0 }) {
            all += UninstallRules.patternMatches(for: app, folder: folder, entries: list(folder), home: home, others: rest)
        }
        for lib in [home + "/Library", "/Library"] {
            for (name, kind) in [("/Application Support", Leftover.Kind.support), ("/Caches", .cache), ("/Logs", .logs)] {
                all += UninstallRules.inMakersFolder(for: app, base: lib + name, kind: kind, entries: list(lib + name), children: list)
            }
        }
        let launch = BackgroundProbe.items(home: home)
        all += UninstallRules.launchItems(for: app, items: launch, others: rest)
        all += UninstallRules.launchItemsInside(all.filter { fm.fileExists(atPath: $0.path) }, items: launch)
        let pkgs = receipts()
        all += UninstallRules.receipts(for: app, pkgs: pkgs ?? [], others: rest)
        all = UninstallRules.shared(all, app: app, others: others ?? othersWithID(of: app, home: home), launch: launch)
        return (all, pkgs == nil)
    }

    public static func scan(_ app: AppIdentity, home: String = NSHomeDirectory(), others: [String]? = nil, rest: OtherApps? = nil, uses: OrphanRules.Uses? = nil) -> Scan {
        let fm = FileManager.default, (all, receiptsUnread) = pieces(of: app, home: home, others: others, rest: rest)
        var seen = Set<String>(), uses = uses
        func user(_ l: Leftover) -> Orphan.Reason? {
            guard UninstallRules.mayBeAnothers(l) else { return nil }
            let known = uses ?? OrphanProbe.uses(home: home)
            uses = known
            // Not read: the row says already that it may be another app's.
            return known.user(of: OrphanProbe.places([l.path])).flatMap { $0 == .unproven ? nil : $0 }
        }
        let found: [Found] = all.compactMap { l in
            guard seen.insert(l.path).inserted else { return nil }
            if l.kind == .receipt { return Found(leftover: l, bytes: 0) }
            guard fm.fileExists(atPath: l.path), UninstallRules.isRemovable(l.path, home: home) else { return nil }
            return Found(leftover: l, bytes: size(of: l.path), user: user(l))
        }
        return Scan(found: found, receiptsUnread: receiptsUnread)
    }

    static func receipts() -> [String]? { BackgroundProbe.run("/usr/sbin/pkgutil", ["--pkgs"])?.split(separator: "\n").map(String.init) }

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

    /// - changed: pieces another app uses by now; they stay.
    public struct Result: Sendable { public var moved: Int; public var forgotten: Int; public var failed: [String]; public var changed: [String] = [] }

    /// What `remove` does to the disk, so a test can run it on a throwaway folder without the owner's Trash or a
    /// password prompt.
    public struct Actions: Sendable {
        public var moveToTrash: @Sendable (String) throws -> Void
        public var admin: @Sendable (String) throws -> Void
        /// The running programs, and the installer receipts there are; nil when macOS did not say.
        public var running: @Sendable () -> [ProcessRow]?
        public var receipts: @Sendable () -> [String]?
        /// What belongs to the app now (`Uninstaller.pieces`); nil: not asked.
        public var pieces: @Sendable (AppIdentity, String) -> [Leftover]?
        /// Who works where now (`OrphanProbe.uses`); nil: not asked.
        public var uses: @Sendable (String) -> OrphanRules.Uses?
        /// launchd's jobs, the system's or his own, with the process of each that runs (`LaunchdProbe.jobs`); nil when it gives none.
        public var launchd: @Sendable (_ system: Bool) -> [String: Int32?]?
        public static let mac = Actions(
            moveToTrash: { try FileManager.default.trashItem(at: URL(fileURLWithPath: $0), resultingItemURL: nil) },
            admin: { try LaunchControl.runAdmin($0) }, running: { ProcessProbe().read(includeUnreadable: true) }, receipts: { Uninstaller.receipts() },
            pieces: { Uninstaller.pieces(of: $0, home: $1).all }, uses: { OrphanProbe.uses(home: $0) }, launchd: { LaunchdProbe.jobs(system: $0) })
        public init(moveToTrash: @escaping @Sendable (String) throws -> Void, admin: @escaping @Sendable (String) throws -> Void,
                    running: @escaping @Sendable () -> [ProcessRow]? = { [] }, receipts: @escaping @Sendable () -> [String]? = { [] },
                    pieces: @escaping @Sendable (AppIdentity, String) -> [Leftover]? = { _, _ in nil }, uses: @escaping @Sendable (String) -> OrphanRules.Uses? = { _ in nil },
                    launchd: @escaping @Sendable (Bool) -> [String: Int32?]? = { _ in [:] }) {
            self.moveToTrash = moveToTrash; self.admin = admin; self.running = running; self.receipts = receipts; self.pieces = pieces; self.uses = uses; self.launchd = launchd
        }
    }

    /// The app's own launchd jobs whose lists lie inside it (`SMAppService`), each with its program. launchd runs one although the app is
    /// closed, and nobody can quit it: "X is running, quit it first" would have stood there for good (T206). Only a program of the app's: its list may name any other.
    static func jobsInside(_ app: String) -> [(label: String, program: String, isDaemon: Bool)] {
        [("LaunchAgents", false), ("LaunchDaemons", true)].flatMap { folder, isDaemon in
            let dir = app + "/Contents/Library/" + folder
            return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".plist") }.sorted().compactMap { name -> (label: String, program: String, isDaemon: Bool)? in
                let job = NSDictionary(contentsOfFile: dir + "/" + name) as? [String: Any] ?? [:]
                guard let label = job["Label"] as? String, BackgroundPolicy.isSafeLabel(label), !BackgroundPolicy.isUntouchable(label),
                      let named = job["BundleProgram"] as? String ?? job["Program"] as? String ?? (job["ProgramArguments"] as? [String])?.first else { return nil }
                let program = named.hasPrefix("/") ? named : app + "/" + named
                return program.hasPrefix(app + "/") && !program.split(separator: "/").contains("..") ? (label, program, isDaemon) : nil
            }
        }
    }

    /// Removes the pieces the owner ticked. The app must not be running (its files are in use and it would write
    /// its preferences back). Its settings go to the Trash as the file they are: macOS notices that the file is gone and never
    /// writes it back (measured 2026-12-22, also right after a write), while the `defaults delete` that ran here first
    /// emptied the file, so that the Trash got `{ }` and the settings were gone for good (T206).
    /// - wasThere: whether the app was at its place when his list was read; nil: not told.
    public static func remove(_ app: AppIdentity, _ chosen: [Leftover], wasThere: Bool? = nil, saidUsed: Set<String> = [], home: String = NSHomeDirectory(),
                              actions: Actions = .mac) throws -> Result {
        guard UninstallRules.canUninstall(app) else {
            throw Refusal.protectedApp(app.name)
        }
        // Installed again since the list said it was gone: its folders, settings and jobs are the new copy's (T223 on Windows).
        if let wasThere, UninstallRules.isBack(app, wasThere: wasThere, exists: FileManager.default.fileExists) { throw Refusal.stillInstalled(app.name) }
        if !app.bundleID.isEmpty, !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty {
            throw Refusal.appRunning(app.name)
        }
        let (own, others) = UninstallRules.stillOwn(chosen, now: actions.pieces(app, home), exists: { (try? FileManager.default.attributesOfItem(atPath: $0)) != nil })
        let uses = own.contains(where: UninstallRules.mayBeAnothers) ? actions.uses(home) : nil
        let used = uses.map { uses in UninstallRules.usedSince(own, said: saidUsed) { uses.user(of: OrphanProbe.places($0)) } } ?? [], claimed = others + used, selected = own.filter { !used.contains($0) }
        var moved = 0, failed: [String] = [], receipts: [String] = []
        var admin: [String] = []
        /// Root-owned pieces the admin step moves; checked afterwards, because a `mv` that did nothing still exits 0.
        var rootOwned: [String] = []
        let launchByPath = Dictionary(BackgroundProbe.items(home: home).map { ($0.plistPath, $0) }, uniquingKeysWith: { a, _ in a })
        if selected.contains(where: { $0.kind == .app && (app.path == $0.path || app.path.hasPrefix($0.path + "/")) }) {
            guard let running = actions.running() else { throw Refusal.processesUnread }
            // By its real path too: macOS names a program of a linked app by where it lies.
            func paths(_ program: String) -> [String] { [program, (program as NSString).resolvingSymlinksInPath] }
            // launchd's word that the job of this name is this program: an app's list takes any name, and with his password another maker's daemon was ended by it (T284).
            // Where launchd says nothing, only what needs no password goes by the list alone.
            let inside = jobsInside(app.path).filter { job in
                let pids = running.filter { paths(job.program).contains($0.path) }.map(\.pid)
                guard !pids.isEmpty, let jobs = actions.launchd(job.isDaemon) else { return !pids.isEmpty && !job.isDaemon }
                return (jobs[job.label] ?? nil).map(pids.contains) ?? false
            }
            let ticked: [String] = selected.filter { $0.kind == .launchItem }.compactMap { launchByPath[$0.path]?.program }
            let ended = Set(ticked).union(inside.flatMap { paths($0.program) })
            if let holder = UninstallRules.holder(of: app, running: running.filter { $0.uid == getuid() }, endedFirst: ended) { throw Refusal.appRunning(holder) }
            for job in inside {
                if job.isDaemon { admin.append("/bin/launchctl bootout " + LaunchCommand.shellQuote("system/" + job.label) + " 2>/dev/null") }
                else { BackgroundProbe.run("/bin/launchctl", ["bootout", "gui/\(getuid())/" + job.label]) }
            }
        }
        for l in selected {
            switch l.kind {
            case .receipt:
                guard BackgroundPolicy.isSafeLabel(l.path) else { failed.append(l.path); continue }
                admin.append("/usr/sbin/pkgutil --forget " + LaunchCommand.shellQuote(l.path) + " >/dev/null")
                receipts.append(l.path)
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
            admin.append(LaunchCommand.moveShell(path, to: dest))
        }
        if !admin.isEmpty {
            // Each step is checked below, by the disk and by pkgutil: the last one's exit code says nothing about the others.
            do { try actions.admin(admin.joined(separator: " ; ") + " ; true") } catch {
                throw Refusal.adminPartNotDone(Refusal(error))
            }
        }
        let left = receipts.isEmpty ? [] : actions.receipts() ?? receipts
        failed += receipts.filter(left.contains)
        // Counted from the disk, not from the commands: a piece still in place was not moved, whatever `mv` returned.
        let stayed = rootOwned.filter { FileManager.default.fileExists(atPath: $0) }
        moved += rootOwned.count - stayed.count
        failed += stayed
        return Result(moved: moved, forgotten: receipts.count { !left.contains($0) }, failed: failed, changed: claimed.map(\.path))
    }

    /// macOS's own apps (/System/Applications) — listed so the owner sees why they cannot be removed.
    public static func systemApps() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/System/Applications")) ?? []).filter { $0.hasSuffix(".app") }
            .map { "/System/Applications/" + $0 }.sorted()
    }

    /// What the page lists: the apps he may remove, and macOS's own with a lock. Safari stands in /Applications only as a link into macOS: among
    /// the first it had no lock, and its page said that it cannot be removed (T206).
    public static func listed(home: String = NSHomeDirectory()) -> (removable: [String], sealed: [String]) {
        let there = installedApps(home: home), sealed = there.filter { UninstallRules.isSealed($0) }
        return (there.filter { !sealed.contains($0) }, byName(systemApps() + sealed))
    }

    static func byName(_ apps: [String]) -> [String] {
        apps.sorted { ($0 as NSString).lastPathComponent.lowercased() < ($1 as NSString).lastPathComponent.lowercased() }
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
        return byName(roots.flatMap { root in
            list(root).flatMap { entry -> [String] in
                if entry.hasSuffix(".app") { return [entry] }
                // Never into a bundle: a top-level .app's helpers are the app's own, not apps to pick.
                return isFolder(entry) ? list(entry).filter { $0.hasSuffix(".app") } : []
            }
        })
    }
}
