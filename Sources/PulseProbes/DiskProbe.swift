import AppKit
import Foundation
import os
import PulseCore

/// M4 disk cleanup, the side that touches the disk. Scanning only reads (on demand, never in the background — a cold
/// scan of every category measured ~35 s). Removing re-checks every path against `DiskRules` right before it moves it.
public enum DiskProbe {
    // MARK: scan

    /// Counts and sizes only — never paths (they name the owner's projects and models).
    static var log: Logger { Logger(subsystem: ThisApp.bundleID, category: "disk") }

    public static func scan(_ category: DiskCategory, home: String = NSHomeDirectory()) -> DiskGroup {
        let start = Date()
        var g = read(category, home: home, now: start)
        g.items = DiskUseRules.ordered(g.items)
        log.notice("""
            scan \(category.rawValue, privacy: .public): \(g.items.count) items, \(g.bytes ?? 0) bytes, \
            \(g.items.filter(\.ticked).count) ticked, \(g.items.filter { DiskUseRules.side($0.use.state) == .notInUse }.count) not in use, \(Date().timeIntervalSince(start), format: .fixed(precision: 1)) s, \
            note: \(g.note.map { "\($0)" } ?? "-", privacy: .public)
            """)
        return g
    }

    private static func read(_ category: DiskCategory, home: String, now: Date) -> DiskGroup {
        let dev = home + "/Library/Developer/Xcode"
        switch category {
        case .ownFolders: return ownFolders(OwnFolderList.load(), now: now)
        case .derivedData:
            let root = dev + "/DerivedData"
            guard let kids = children(root) else { return DiskGroup(category: category, items: [], note: .folderUnread) }
            let items = kids.map { p -> DiskItem in
                // Xcode writes the project's path and its last build into each project folder's info.plist.
                let plist = NSDictionary(contentsOfFile: p + "/info.plist")
                let fact = DiskUseRules.derivedData(workspace: plist?["WorkspacePath"] as? String,
                                                    lastBuilt: plist?["LastAccessedDate"] as? Date, changed: newestChange(p, depth: 1, now: now),
                                                    exists: { FileManager.default.fileExists(atPath: $0) })
                return item(category, p, .plain(DiskRules.derivedDataName((p as NSString).lastPathComponent)), DiskUse(fact, now: now))
            }
            let xcodeOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dt.Xcode").isEmpty
            return DiskGroup(category: category, items: items,
                             note: xcodeOpen ? .xcodeOpen : nil)
        case .archives:
            guard let days = children(dev + "/Archives") else { return DiskGroup(category: category, items: [], note: .folderUnread) }
            var unreadDay = false
            var found: [(day: String, archive: String?)] = []
            for day in days {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: day, isDirectory: &isDir), isDir.boolValue else { continue }
                // A date folder that cannot be listed is not empty: offering it as one would move its archives along.
                guard let kids = children(day) else { unreadDay = true; continue }
                // A date folder emptied before T17 (or by Xcode's Organizer) is offered on its own row, so the
                // rule "an emptied date folder goes too" reaches the ones already left behind. A plain file reads
                // as having no children too — hence the folder check above.
                if kids.isEmpty { found.append((day, nil)) }
                found += kids.filter { $0.hasSuffix(".xcarchive") }.map { (day, $0) }
            }
            // Per app the newest archive is in use; each archive's plist names its app and when it was made.
            let plists = found.compactMap(\.archive).map { a -> (id: String, bundleID: String?, made: Date?) in
                let d = NSDictionary(contentsOfFile: a + "/Info.plist")
                return (a, (d?["ApplicationProperties"] as? [String: Any])?["CFBundleIdentifier"] as? String, d?["CreationDate"] as? Date)
            }
            let facts = DiskUseRules.archives(plists)
            let items = found.map { day, archive -> DiskItem in
                guard let a = archive else {
                    return item(category, day, .emptyArchiveDay((day as NSString).lastPathComponent), DiskUse(.emptyFolder, now: now))
                }
                return item(category, a, .plain(((a as NSString).lastPathComponent as NSString).deletingPathExtension
                            + " · " + (day as NSString).lastPathComponent), DiskUse(facts[a], now: now))
            }
            return DiskGroup(category: category, items: items, note: unreadDay ? .folderUnread : nil)
        case .deviceSupport:
            var unread = false
            var devices: [DiskUseRules.Device]??
            let items = ["iOS", "watchOS", "macOS", "tvOS"].flatMap { os -> [DiskItem] in
                let root = dev + "/\(os) DeviceSupport"
                guard let kids = children(root) else { unread = true; return [] }
                if devices == nil, !kids.isEmpty { devices = .some(pairedDevices()) }
                return kids.map { p in
                    let name = (p as NSString).lastPathComponent
                    let fact = DiskUseRules.deviceSupport(name, platform: os, devices: devices ?? nil)
                    return item(category, p, .plain(os + " · " + name), DiskUse(fact, now: now))
                }
            }
            return DiskGroup(category: category, items: items, note: unread ? .folderUnread : nil)
        case .huggingFace:
            let hub = home + "/.cache/huggingface/hub"
            guard let kids = children(hub) else {
                return DiskGroup(category: category, items: [], note: .folderUnread)
            }
            let models = kids.compactMap { p in DiskRules.huggingFaceName((p as NSString).lastPathComponent).map { (p, $0) } }
            let links = huggingFaceLinks(kids, hub: hub), own = DiskRules.ownShared(links)
            let items = models.map { p, name -> DiskItem in
                // The shared file's `.refs` (which models use it) and `.lock` go with it, or the hub would list a
                // user that is gone.
                let extra = (own[p] ?? []).flatMap { f in
                    [f] + [f + ".refs", f + ".lock"].filter { FileManager.default.fileExists(atPath: $0) }
                }
                let paths = [p] + extra
                let warning = DiskRules.huggingFaceWarning(name)
                // No file says when a model was last loaded: macOS moves the last-read date only on the first read
                // after a write (measured 2026-11-22: a model Ollama loaded on Nov 10 still read Sep 27), and Python
                // tools keep no log. Unknown, never "not used".
                let use = DiskUse.unknown
                return DiskItem(category: category, target: p, label: .plain(name), paths: paths,
                                bytes: paths.reduce(0) { $0 + Uninstaller.size(of: $1) },
                                ticked: DiskUseRules.ticked(category, use, warning: warning), warning: warning, use: use)
            }
            // A model folder that cannot be listed may link to any of the shared files.
            let store = models.allSatisfy { children($0.0) != nil } ? sharedStoreFiles(hub + "/blobs") : []
            let unused = DiskRules.huggingFaceUnused(store, linked: links.values.reduce(into: Set()) { $0.formUnion($1) },
                                                     changed: { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date },
                                                     now: Date())
            let paths = unused.flatMap { $0 }
            let none = DiskUse(.noModelUsesThem, now: now)
            let leftover = unused.isEmpty ? [] : [DiskItem(category: category, target: hub + "/blobs", label: .huggingFaceUnused(unused.count),
                                                           paths: paths, bytes: paths.reduce(0) { $0 + Uninstaller.size(of: $1) },
                                                           ticked: DiskUseRules.ticked(category, none), use: none)]
            return DiskGroup(category: category, items: items + leftover)
        case .aiModels: return AIModelProbe.scan(home: home, now: now, processes: AIModelProbe.running(),
                                                 ollamaModels: AIModelProbe.ollamaVariable())
        case .pip: return wholeCache(category, [(home + "/Library/Caches/pip", nil)], now: now)
        case .npm: return wholeCache(category, [(home + "/.npm/_cacache", nil)], now: now)
        case .homebrew: return wholeCache(category, [(home + "/Library/Caches/Homebrew", nil)], now: now)
        case .appCaches:
            let running = ProcessProbe().read().map { $0.map(\.path) }
            // T135: the Launcher's vault moved to the developer caches, whose sentence says a pack is downloaded again.
            let roots = [home + "/Library/Caches/org.blenderfoundation.blender", home + "/Library/Application Support/Epic/UnrealEngine/Common/DerivedDataCache",
                         DiskRules.unrealZen(home: home), home + "/Library/Caches/com.epicgames.UnrealEngine"]
            let group = wholeCache(category, roots.map { ($0, cacheApp(category, root: $0, home: home)) }, now: now, running: running)
            return DiskRules.untickAskedFirst(group, home: home)
        case .androidEmulators: return androidEmulators(home: home, now: now, processes: emulatorProcesses())
        case .androidImages: return androidImages(home: home, now: now)
        case .unrealEngines: return unrealEngines(home: home, now: now)
        case .devCaches: return devCaches(home: home, now: now)
        case .libraryCaches: return libraryCaches(home: home, now: now)
        case .crashReports:
            // Each engine version folder's `Saved/Crashes` (T129); under `Common`, `Editor` or a file the path is simply
            // absent (`children` reads it as empty, measured). No app is named for their use: the newest report's date
            // says whether a crash is still being looked into.
            let base = DiskRules.unrealData(home: home)
            guard let entries = children(base) else { return DiskGroup(category: category, items: [], note: .folderUnread) }
            let roots = entries.map { ($0 + "/Saved/Crashes", CacheApp?.none) }
            let group = wholeCache(category, roots, now: now)
            return group.note == .nothingCached ? DiskGroup(category: category, items: [], note: .noCrashReports) : group
        case .crashSymbols: return crashSymbols(list: symbolList(), status: symbolStatus())
        case .claudeChats: return claudeChats(home: home, now: now, state: claudeNow(home: home))
        case .simulators: return simulators(home: home, now: now)
        case .oldFiles: return oldFiles(.quick, home: home)
        case .renders: return renders(home: home, now: now)
        case .snapshots:
            guard let listed = BackgroundProbe.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]) else {
                return DiskGroup(category: category, items: [], note: .snapshotsUnread)
            }
            let dates = DiskRules.snapshotDates(listed)
            // macOS's own restore points: nothing says whether one is still wanted, so their use is unknown.
            return DiskGroup(category: category, items: dates.map {
                DiskItem(category: category, target: $0, label: .snapshot($0), paths: [], bytes: nil, ticked: false)
            }, note: dates.isEmpty ? .noSnapshots : .snapshotSizesUnknown)
        case .trash:
            let trash = home + "/.Trash"
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: trash) else {
                return DiskGroup(category: category, items: [],
                                 note: .trashPrivate)
            }
            let paths = names.filter { $0 != ".DS_Store" }.map { trash + "/" + $0 }
            guard !paths.isEmpty else { return DiskGroup(category: category, items: [], note: .trashEmpty) }
            var row = DiskItem(category: category, target: trash, label: .trashEntries(paths.count), paths: paths,
                               bytes: ownBytes(of: paths), ticked: false, use: DiskUse(.inTheTrash, now: now))
            row.numbers = paths.map { fileNumber($0) ?? 0 }
            return DiskGroup(category: category, items: [row])
        }
    }

    /// T306: macOS's crash-symbol store as one row, never ticked; nothing says when macOS last needed it, so its use is unknown.
    /// - list: every entry that could be deleted: their sizes are the row's, since the rest stays (T307, T308).
    static func crashSymbols(list: String?, status: String?) -> DiskGroup {
        guard let bytes = list.flatMap(SymbolStore.deletable) else { return DiskGroup(category: .crashSymbols, items: [], note: .folderUnread) }
        guard bytes >= SymbolStore.minimumBytes else { return DiskGroup(category: .crashSymbols, items: [], note: .nothingCached) }
        guard let store = status.flatMap(SymbolStore.init(status:)) else { return DiskGroup(category: .crashSymbols, items: [], note: .folderUnread) }
        return DiskGroup(category: .crashSymbols, items: [
            DiskItem(category: .crashSymbols, target: SymbolStore.service, label: .symbolStore(used: store.used, max: store.max), paths: [], bytes: bytes,
                     ticked: DiskUseRules.ticked(.crashSymbols, .unknown))])
    }

    /// What Apple's tool says of the store (under a second, no root); nil when it is missing, refuses or does not answer in ten seconds.
    static func symbolStatus() -> String? { symbols(["status"]) }  // not words: an argument
    /// The entries that can be deleted: 2,136 in 0.45 s, 410 kB (2026-12-26).
    static func symbolList() -> String? { symbols(["list", "--tag", "system"]) }  // not words: arguments
    private static func symbols(_ arguments: [String]) -> String? {
        let r = Subprocess.run(SymbolStore.tool, arguments, timeout: 10)
        return r.succeeded && !r.stdout.isEmpty ? r.stdout : nil
    }

    /// The number that tells one file from another that takes its name later (APFS never gives one twice); nil when nothing is there.
    static func fileNumber(_ path: String) -> UInt64? {
        var st = stat()
        return lstat(path, &st) == 0 ? st.st_ino : nil
    }

    /// A folder's entries (`.DS_Store` left out), [] when the folder does not exist, nil when it exists but cannot be
    /// listed (no permission, not a folder: Cocoa 257, 256 — measured). `?? []` once read a locked folder as empty,
    /// and an empty Archives date folder is offered for the Trash (T39 section 7).
    static func children(_ dir: String) -> [String]? {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0 != ".DS_Store" }.sorted().map { dir + "/" + $0 }
        } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError {
            return []
        } catch {
            return nil
        }
    }

    /// The files under `shared` (the hub's `blobs`) that links inside `folder` resolve to, written under `shared` as
    /// given: a resolved path can read /private/var/… where `shared` reads /var/…, and the removal guard checks the
    /// written path against the home folder.
    static func sharedFiles(linkedFrom folder: String, shared: String) -> Set<String> {
        let real = (shared as NSString).resolvingSymlinksInPath + "/"
        var out: Set<String> = []
        let e = FileManager.default.enumerator(atPath: folder)
        while let rel = e?.nextObject() as? String {
            guard e?.fileAttributes?[.type] as? FileAttributeType == .typeSymbolicLink else { continue }
            let target = ((folder + "/" + rel) as NSString).resolvingSymlinksInPath
            if target.hasPrefix(real) { out.insert(shared + "/" + target.dropFirst(real.count)) }
        }
        return out
    }

    // MARK: old files (T45)

    /// The owner's files of `OldFiles.minimumBytes` or more — the quick scan's only when untouched for its months, the
    /// deep scan's all, old or not (owner 2026-12-13, T130) — longest untouched first. The
    /// walk leaves out hidden folders, package contents (a Photos library, an app, a virtual machine) and
    /// `OldFiles.skipped`; Spotlight is asked only about files already large enough. `touched` reads a file's dates
    /// (tests pass made-up ones: the date a file arrived in its folder cannot be set). Measured on this Mac
    /// 2026-11-21: see PLAN.md "T45". `own`: the folders of Your folders, whose files that section already counts; `offered`: the
    /// other sections' (`OwnFolderList.offeredElsewhere`): a model's weights in a store he had moved stood here as an old file.
    public static func oldFiles(_ d: OldFiles.Depth, home: String = NSHomeDirectory(), now: Date = Date(), own: [String] = OwnFolderList.ownPlaces(), offered: [String]? = nil,
                                minimum: UInt64 = OldFiles.minimumBytes, touched: (URL) -> Date? = lastTouched) -> DiskGroup {
        let start = Date()
        // A piece of an emulator he moved is none either: without its disk image it does not start.
        let own = own + (offered ?? OwnFolderList.offeredElsewhere(home: home)) + emulatorFolders(home: home).flatMap(\.places)
        let skip = OldFiles.skipped(home: home) + own
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .totalFileAllocatedSizeKey]
        var items: [DiskItem] = []
        var unreadRoot = false
        var errors = 0
        var walked = 0
        // A file of the owner's at the top of the home folder is judged as one found inside a folder.
        func consider(_ url: URL, _ path: String) {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, v.isSymbolicLink != true,
                  let size = v.totalFileAllocatedSize.map(UInt64.init), size >= minimum,
                  OldFiles.isRemovable(path, home: home) else { return }
            let when = touched(url)
            guard d == .deep || OldFiles.isOld(when, depth: d, now: now) else { return }
            // A file whose dates cannot be read (deep scan only) is listed with its use unknown, never as unused.
            items.append(DiskItem(category: .oldFiles, target: path, label: .oldFile(path: "~/" + path.dropFirst(home.count + 1)),
                                  paths: [path], bytes: size, ticked: false, use: when.map { DiskUse(.opened($0), now: now) } ?? .unknown))
        }
        let entries = d == .deep ? (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [] : []
        for root in OldFiles.roots(d, home: home, entries: entries.sorted()) where !own.contains(where: { root == $0 || root.hasPrefix($0 + "/") }) {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir) else { continue }
            guard isDir.boolValue else { walked += 1; consider(URL(fileURLWithPath: root), root); continue }
            // A folder macOS keeps private (Downloads and Documents ask first) cannot be listed: unknown, not empty.
            guard (try? FileManager.default.contentsOfDirectory(atPath: root)) != nil else { unreadRoot = true; continue }
            let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                   errorHandler: { _, _ in errors += 1; return true })
            // The enumerator hands back resolved URLs (/private/var/… for /var/…); each is written again under `root`
            // so the removal guard sees the path the owner's home folder names (LESSONS 2026-11-13).
            let real = [root, URL(fileURLWithPath: root).resolvingSymlinksInPath().path, realPath(root)]
            while let url = e?.nextObject() as? URL {
                walked += 1
                guard let rel = real.lazy.compactMap({ r in url.path.hasPrefix(r + "/") ? String(url.path.dropFirst(r.count + 1)) : nil }).first
                else { continue }
                let path = root + "/" + rel
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isDirectory == true {
                    if skip.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { e?.skipDescendants() }
                    continue
                }
                consider(url, path)
            }
        }
        items = DiskUseRules.ordered(items.sorted { $0.target < $1.target })
        log.notice("""
            old files \(d.rawValue, privacy: .public): \(items.count) found of \(walked) entries, \(errors) unreadable, \
            \(Date().timeIntervalSince(start), format: .fixed(precision: 1)) s
            """)
        return DiskGroup(category: .oldFiles, items: items, note: unreadRoot ? .folderUnread : .oldFiles(d))
    }

    /// A file's dates on the disk, newest first wins (`OldFiles.lastTouched`): Spotlight's last-opened date, the last
    /// read, the last change, the date it arrived in its folder.
    public static func lastTouched(_ url: URL) -> Date? {
        let v = try? url.resourceValues(forKeys: [.contentAccessDateKey, .contentModificationDateKey, .addedToDirectoryDateKey])
        let used = MDItemCreate(nil, url.path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
        return OldFiles.lastTouched([used, v?.contentAccessDate, v?.contentModificationDate, v?.addedToDirectoryDate])
    }

    /// Right before a listed file is moved: still a plain file (not a link, not a folder), still large, not inside a
    /// package, and touched by nothing since the scan read `scanned` (`OldFiles.untouchedSince`) — so a file opened
    /// between the scan and the click stays, whichever scan listed it.
    public static func isStillUntouched(_ path: String, home: String, scanned: Date?,
                                        minimum: UInt64 = OldFiles.minimumBytes) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey]),
              v.isRegularFile == true, v.isSymbolicLink != true,
              UInt64(v.totalFileAllocatedSize ?? 0) >= minimum else { return false }
        var dir = (path as NSString).deletingLastPathComponent
        while dir.count > home.count {
            if (try? URL(fileURLWithPath: dir).resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return false }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return OldFiles.untouchedSince(scanned, now: lastTouched(url))
    }

    /// realpath(3): /var/… → /private/var/…, which `resolvingSymlinksInPath` strips again.
    static func realPath(_ p: String) -> String {
        guard let r = realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }

    /// The shared store's files, two levels down (`<2 hex>/<file>`); [] when it does not exist.
    static func sharedStoreFiles(_ store: String) -> [String] {
        (children(store) ?? []).flatMap { shard -> [String] in
            guard !(shard as NSString).lastPathComponent.hasPrefix(".") else { return [] }
            return children(shard) ?? []
        }
    }

    static func item(_ c: DiskCategory, _ path: String, _ label: DiskLabel, _ use: DiskUse) -> DiskItem {
        DiskItem(category: c, target: path, label: label, paths: [path], bytes: Uninstaller.size(of: path),
                 ticked: DiskUseRules.ticked(c, use), use: use)
    }

    /// The app that fills a cache: running now (a process inside its bundle — Unreal runs headless from inside
    /// UnrealEditor.app, where LaunchServices lists no app), or when Spotlight saw it last opened.
    struct CacheApp {
        var bundleID: String, bundle: String
        /// A path piece of a helper process that also keeps the cache in use (Unreal's zenserver, T134).
        var alsoRunning: String? = nil
        /// Where macOS has the app, and, for another app's folder in ~/Library/Caches, that folder's name.
        var url: URL? = nil
        var folder: String? = nil
        /// The name Finder shows for its bundle ("UnrealEditor"), never a name typed here.
        var name: String { (bundle as NSString).deletingPathExtension }
    }

    /// Caches are offered whole: every child goes, the folder itself stays for the tool to refill. A cache is in use
    /// while its app runs, otherwise it is dated by its last write or its app's last open, whichever is newer.
    /// - running: the running processes' paths; nil when macOS gave no list, and then no app's cache is ticked, since
    ///   its app may run (T123).
    /// - shared: the roots whose files other folders share (`ownBytes`).
    static func wholeCache(_ c: DiskCategory, _ roots: [(String, CacheApp?)], now: Date, running: [String]? = [], shared: Set<String> = []) -> DiskGroup {
        var unread = false
        let items = roots.compactMap { root, app -> DiskItem? in
            guard let all = children(root) else { unread = true; return nil }
            let kids = c == .libraryCaches ? withoutLocalHistory(all) : all
            guard !kids.isEmpty else { return nil }
            var fact: DiskUseFact?
            if let app, let holder = holder(app, root: root, running: running ?? []) { fact = .running(holder) }
            else {
                let opened = app.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) }
                    .flatMap { MDItemCreate(nil, $0.path as CFString) }.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
                let changed = changes(root, depth: 2)
                fact = DiskUseRules.lastChange([changed.newest, opened].compactMap { $0 }.max(), unread: changed.unread, now: now).map(DiskUseFact.used)
            }
            let use = DiskUse(fact, now: now)
            return DiskItem(category: c, target: root, label: .plain((root as NSString).abbreviatingWithTildeInPath), paths: kids,
                            bytes: shared.contains(root) ? ownBytes(of: kids) : kids.reduce(0) { $0 + Uninstaller.size(of: $1) },
                            ticked: (app == nil || running != nil) && DiskUseRules.ticked(c, use), use: use)
        }
        return DiskGroup(category: c, items: items, note: unread ? .folderUnread : items.isEmpty ? .nothingCached : nil)
    }

    /// The newest change of a folder (`changes`); nil when nothing could be read, or not all and what was read is old (`DiskUseRules.lastChange`).
    static func newestChange(_ path: String, depth: Int, now: Date) -> Date? {
        let found = changes(path, depth: depth)
        return DiskUseRules.lastChange(found.newest, unread: found.unread, now: now)
    }

    /// The newest change of a folder and of what lies up to `depth` levels in it, reading at most `limit` entries (a
    /// cache can hold hundreds of thousands); nil when nothing could be read. - unread: a folder in it could not be listed.
    static func changes(_ path: String, depth: Int, limit: Int = 5_000) -> (newest: Date?, unread: Bool) {
        let fm = FileManager.default
        var newest = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        var level = isFolder(path) ? [path] : [], read = 0, unread = false
        for _ in 0..<depth {
            var next: [String] = []
            for dir in level {
                guard let kids = children(dir) else { unread = true; continue }
                for p in kids where read < limit {
                    read += 1
                    guard let a = try? fm.attributesOfItem(atPath: p) else { continue }
                    if let d = a[.modificationDate] as? Date, d > newest ?? .distantPast { newest = d }
                    if a[.type] as? FileAttributeType == .typeDirectory { next.append(p) }
                }
            }
            level = next
        }
        return (newest, unread)
    }

    /// The paired devices and the OS each runs (`xcrun devicectl`, 0.2 s measured 2026-11-22); nil when devicectl
    /// gives no answer (an Xcode before 15, or none), so the device support rows read unknown.
    static func pairedDevices() -> [DiskUseRules.Device]? {
        let out = NSTemporaryDirectory() + "steinra-devices-\(UUID().uuidString).json"
        defer { try? FileManager.default.removeItem(atPath: out) }
        guard BackgroundProbe.run("/usr/bin/xcrun", ["devicectl", "list", "devices", "--quiet", "--json-output", out]) != nil,
              let data = FileManager.default.contents(atPath: out) else { return nil }
        return DiskUseRules.devices(json: data)
    }

    private static func simulators(home: String, now: Date) -> DiskGroup {
        let devices = DiskRules.simulatorDevices(home: home)
        // xcrun on a Mac without the developer tools opens an install prompt; the folder tells us they are there.
        guard FileManager.default.fileExists(atPath: devices) else {
            return DiskGroup(category: .simulators, items: [], note: .noSimulators)
        }
        guard let json = BackgroundProbe.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"]) else {
            return DiskGroup(category: .simulators, items: [], note: .simulatorsUnread)
        }
        guard let devicesNow = DiskRules.simulators(json: Data(json.utf8)) else { return DiskGroup(category: .simulators, items: [], note: .simulatorsUnread) }
        let fm = FileManager.default
        let runtimeList = BackgroundProbe.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"]).map { Data($0.utf8) }
        let known = runtimeList.flatMap(DiskRules.runtimeIDs)
        // What has a row of its own among the developer caches is not counted twice.
        let leftovers = Dictionary(simulatorLeftovers(home: home).found.map { ($0.udid, $0.bytes) }, uniquingKeysWith: +)
        let items = devicesNow.map { s -> DiskItem in
            let dir = devices + "/" + s.udid
            // Each boot writes the simulator's syslog.pid; the device folder's birth is when it was made.
            let fact = DiskUseRules.simulator(s, bootFile: (try? fm.attributesOfItem(atPath: dir + "/data/var/run/syslog.pid"))?[.modificationDate] as? Date,
                                              made: (try? fm.attributesOfItem(atPath: dir))?[.creationDate] as? Date, runtimes: known)
            let use = DiskUse(fact, now: now)
            return DiskItem(category: .simulators, target: s.udid,
                            label: .simulator(name: s.name, runtime: s.runtime, runtimeMissing: fact == .runtimeGone), paths: [],
                            bytes: { $0 - min($0, leftovers[s.udid] ?? 0) }(Uninstaller.size(of: dir)), ticked: DiskUseRules.ticked(.simulators, use), use: use)
        }
        // T134: older runtimes after the devices, never ticked (a runtime needed again is a 4-9 GB download).
        let runtimes = runtimeList.map { DiskRules.oldRuntimes(json: $0) } ?? []
        let old = runtimes.map { r in
            DiskItem(category: .simulators, target: DiskRules.runtimePrefix + r.id,
                     label: r.isBroken ? .brokenSimRuntime(r.name) : .simRuntime(r.name), paths: [],
                     bytes: r.bytes, ticked: false, use: DiskUse(r.lastUsed.map(DiskUseFact.used), now: now))
        }
        return DiskGroup(category: .simulators, items: items + old)
    }

    /// Folders under ~/Desktop/Projects holding a `FINISHED` file, at most six levels down (renders sit in
    /// <project>/renders/<shot>); hidden folders and node_modules are not walked (packages such as .app are).
    private static func renders(home: String, now: Date) -> DiskGroup {
        // Paths are built from the enumerator's relative names: its URLs come back resolved (/private/var/…), which
        // would no longer start with `home` and fail the guard (LESSONS 2026-11-13).
        let projects = home + "/Desktop/Projects"
        var found: [String] = []
        let e = FileManager.default.enumerator(atPath: projects)
        while let rel = e?.nextObject() as? String {
            let name = (rel as NSString).lastPathComponent
            // skipDescendants on a file skips the last directory instead (measured: 823 of 32,844 entries walked).
            let isDir = e?.fileAttributes?[.type] as? FileAttributeType == .typeDirectory
            if name.hasPrefix(".") || name == "node_modules" || (e?.level ?? 0) >= 6 { if isDir { e?.skipDescendants() }; continue }
            if name == "FINISHED" { found.append(projects + "/" + (rel as NSString).deletingLastPathComponent) }
        }
        // One inside another goes with it, and was counted twice.
        let outer = found.sorted().filter { DiskRules.isRemovable($0, home: home, hasFinishedFile: { _ in true }) && !isProject($0) }
            .reduce(into: [String]()) { out, p in if !out.contains(where: { p.hasPrefix($0 + "/") }) { out.append(p) } }
        let items = outer.map { p in
            item(.renders, p, .plain(String(p.dropFirst(projects.count + 1))),
                 DiskUse(((try? FileManager.default.attributesOfItem(atPath: p + "/FINISHED"))?[.modificationDate] as? Date).map(DiskUseFact.finished), now: now))
        }
        return DiskGroup(category: .renders, items: items,
                         note: items.isEmpty ? .noFinishedRenders : nil)
    }

    // MARK: remove

    /// What removing does to the disk. The real Mac by default; tests pass recorders.
    public struct Actions: Sendable {
        public var moveToTrash: @Sendable (String) throws -> Void
        public var erase: @Sendable (String) throws -> Void
        public var run: @Sendable (String, [String]) -> (Int32, Refusal?)
        public var admin: @Sendable (String) throws -> Void
        public var hasFinishedFile: @Sendable (String) -> Bool
        /// T45: a listed file is still a plain, large file nothing touched since the scan's date (`isStillUntouched`);
        /// nil when it is no longer there at all — gone is what removing wanted, not "touched".
        public var stillUntouched: @Sendable (String, Date?) -> Bool?
        /// T72: the running processes and their arguments, read again right before a model goes (`AIModels.holder`);
        /// nil when macOS gave no list (T123).
        public var processes: @Sendable () -> [AIModels.RunningCommand]?
        /// T124: the AI model stores of `home`, moved ones included, read again right before a model goes.
        public var aiStores: @Sendable (String) -> AIModels.Stores
        /// T137: the owner's folder list, read again right before a child of one goes.
        public var ownFolders: @Sendable () -> [String]
        /// What the page's other sections count and remove, read again right before a folder of his or an old file goes (`OwnFolderList.offeredElsewhere`).
        public var offeredElsewhere: @Sendable (String) -> [String]
        /// T137: whether a folder is, holds or lies in a project (`OwnFolderList.holdsProject`).
        public var holdsProject: @Sendable (String) -> Bool
        /// The simulators running now by their UDIDs, and the local snapshots there are; nil when the tool did not say.
        public var bootedSimulators: @Sendable () -> Set<String>?
        public var snapshots: @Sendable () -> [String]?
        /// Whether a program has a file open in one of these folders, asked right before an emulator goes (`ProcessProbe.hasOpenFile`); nil when nobody can say.
        public var openFile: @Sendable ([String]) -> Bool?
        /// T256: which chats run and which programs work in Claude's temporary folder, asked right before something there goes; nil when nobody can say.
        public var claudeTemp: @Sendable (String) -> ClaudeTemp.Now?
        /// T300: whether Gradle works, asked right before its temporary folder goes; nil when nobody can say.
        public var gradleRuns: @Sendable () -> Bool? = { DiskProbe.gradleRuns() }
        /// T339: the files in a folder that a program has open, asked right before an emulator's leftovers go; nil when nobody can say.
        public var heldFiles: @Sendable (String) -> Set<String>? = { DiskProbe.heldFiles($0) }
        /// T306: what `symbolscache status` says, asked before and after the store is emptied; nil when it does not answer.
        public var symbolStatus: @Sendable () -> String?
        /// T307: what a program can write to the disk now; nil when macOS does not say.
        public var diskFree: @Sendable () -> UInt64?

        public static let mac = Actions(
            moveToTrash: { try FileManager.default.trashItem(at: URL(fileURLWithPath: $0), resultingItemURL: nil) },
            erase: { try FileManager.default.removeItem(atPath: $0) },
            run: { LaunchControl.runChecked($0, $1) },
            admin: { try LaunchControl.runAdmin($0) },
            hasFinishedFile: { FileManager.default.fileExists(atPath: $0 + "/FINISHED") && !DiskProbe.isProject($0) },
            stillUntouched: { p, scanned in
                (try? FileManager.default.attributesOfItem(atPath: p)) == nil ? nil : DiskProbe.isStillUntouched(p, home: NSHomeDirectory(), scanned: scanned)
            },
            processes: { AIModelProbe.running() },
            aiStores: { AIModelProbe.stores(home: $0) },
            ownFolders: { OwnFolderList.load() },
            offeredElsewhere: { OwnFolderList.offeredElsewhere(home: $0) },
            holdsProject: { OwnFolderList.holdsProject($0) },
            bootedSimulators: { DiskProbe.simulatorList().map { Set($0.filter(\.booted).map(\.udid)) } },
            snapshots: { BackgroundProbe.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]).map(DiskRules.snapshotDates) },
            openFile: { ProcessProbe.hasOpenFile(under: $0) },
            claudeTemp: { DiskProbe.claudeNow(home: $0) },
            symbolStatus: { DiskProbe.symbolStatus() }, diskFree: { SystemProbe().disk()?.free })

        public init(moveToTrash: @escaping @Sendable (String) throws -> Void, erase: @escaping @Sendable (String) throws -> Void,
                    run: @escaping @Sendable (String, [String]) -> (Int32, Refusal?), admin: @escaping @Sendable (String) throws -> Void,
                    hasFinishedFile: @escaping @Sendable (String) -> Bool,
                    stillUntouched: @escaping @Sendable (String, Date?) -> Bool? = { _, _ in false },
                    processes: @escaping @Sendable () -> [AIModels.RunningCommand]? = { [] },
                    aiStores: @escaping @Sendable (String) -> AIModels.Stores = { AIModels.Stores.defaults(home: $0) },
                    ownFolders: @escaping @Sendable () -> [String] = { [] },
                    offeredElsewhere: @escaping @Sendable (String) -> [String] = { _ in [] },
                    holdsProject: @escaping @Sendable (String) -> Bool = { OwnFolderList.holdsProject($0) },
                    bootedSimulators: @escaping @Sendable () -> Set<String>? = { [] }, snapshots: @escaping @Sendable () -> [String]? = { nil },
                    openFile: @escaping @Sendable ([String]) -> Bool? = { ProcessProbe.hasOpenFile(under: $0) },
                    claudeTemp: @escaping @Sendable (String) -> ClaudeTemp.Now? = { _ in nil },
                    symbolStatus: @escaping @Sendable () -> String? = { nil }, diskFree: @escaping @Sendable () -> UInt64? = { nil }) {
            self.moveToTrash = moveToTrash; self.erase = erase; self.run = run; self.admin = admin
            self.hasFinishedFile = hasFinishedFile; self.stillUntouched = stillUntouched; self.processes = processes
            self.aiStores = aiStores; self.ownFolders = ownFolders; self.offeredElsewhere = offeredElsewhere; self.holdsProject = holdsProject
            self.bootedSimulators = bootedSimulators; self.snapshots = snapshots; self.openFile = openFile; self.claudeTemp = claudeTemp
            self.symbolStatus = symbolStatus; self.diskFree = diskFree
        }
    }

    public struct Outcome: Sendable, Equatable {
        /// Ids of items removed whole.
        public var done: [String] = []
        /// Each item that was refused or failed whole, with why.
        public var failed: [DiskFailure] = []
        /// Each item of which a part went and the rest did not, with why. What went is counted below: 39 of 40 things erased from
        /// the Trash read "Not removed", with nothing freed (T206).
        public var partly: [DiskFailure] = []
        /// Still on the disk until the Trash is emptied.
        public var movedToTrash: UInt64 = 0
        /// Freed now.
        public var erased: UInt64 = 0
    }

    /// Removes the rows the owner ticked and confirmed. The list may be days old, so what a row says is asked again where a
    /// mistake would cost him something: whether its app or its simulator runs by now, whether a folder is still empty, whose a
    /// model's files are. The Trash goes first, so that what the other rows move there stays where he can put it back.
    /// - readAt: when each section was read (`DiskUseRules.sizesStand`).
    public static func remove(_ items: [DiskItem], readAt: [DiskCategory: Date] = [:], now: Date = Date(), home: String = NSHomeDirectory(), actions: Actions = .mac) -> Outcome {
        var out = Outcome()
        var askedRunning = false, running: [String]?, askedBooted = false, booted: Set<String>?
        /// He closed macOS's password question for a snapshot: the next one is not asked for again.
        var passwordRefused = false
        /// The other sections' folders, and what the emulators say of the images: asked once, before the first of these rows goes. An image he let go although an emulator
        /// runs it would make the others unknown.
        var elsewhere: [String]?, imageFact: ((String) -> DiskUseFact?)?
        func offered() -> [String] { let known = elsewhere ?? actions.offeredElsewhere(home); elsewhere = known; return known }
        let items = items.filter { $0.category == .trash } + items.filter { $0.category != .trash }, emulators = emulatorFolders(home: home)
        /// What a row holds now, where a part of it had gone by itself or its list is old: of 80 GB he had deleted 79 himself, and 80 were said to be in the Trash (T242).
        /// All of them before the first question: a walk takes seconds, and an app opened during it was moved from under.
        var stood: [String: UInt64] = [:]
        for item in items where item.bytes != nil && !item.paths.isEmpty {
            let isAsRead = stillThere(item, item.paths).count == item.paths.count && DiskUseRules.sizesStand(readAt: readAt[item.category], now: now)
            if !isAsRead { stood[item.id] = measured(item, item.paths, home: home) }
        }
        for item in items {
            var problems: [DiskProblem] = []
            /// Paths already gone when their turn came (Homebrew's own cleanup, a parent render folder moved first), and the ones
            /// that went now.
            var gone = 0, went = 0
            /// An erase that stopped halfway through a folder: a part of it is gone for good.
            var tore = false
            /// What goes: the scan's paths, and for a model of a shared store those that are its own by now.
            var paths = item.paths
            /// The AI model stores read for this item (`.aiModels` only); nil = the defaults.
            var aiStores: AIModels.Stores?
            /// What holds the row now although the scan saw nothing.
            func heldSince() -> DiskProblem? {
                // A simulator that runs writes there now, whatever he was asked: only one that is shut down makes its store anew (T310).
                if item.category == .devCaches, let udid = DiskRules.simulator(ofLeftover: item.target, home: home) {
                    if !askedBooted { askedBooted = true; booted = actions.bootedSimulators() }
                    guard let booted else { return .refused(.processesUnread) }
                    if booted.contains(udid) { return .refused(.appRunning("Simulator")) }  // not words: the app's name
                    if item.target.hasSuffix("/tmp"), containerOwner((item.target as NSString).deletingLastPathComponent).map(DiskRules.isTestRunner) != true { return .touchedSinceTheScan(item.target) }
                }
                // The scan saw it run and he answered the question that said so. "Last started three days ago" is no yes to deleting a
                // simulator that runs by now (T206).
                if item.use.fact?.saysItRuns == true { return nil }
                if item.category == .simulators, !item.target.hasPrefix(DiskRules.runtimePrefix) {
                    if !askedBooted { askedBooted = true; booted = actions.bootedSimulators() }
                    guard let booted else { return .refused(.processesUnread) }
                    guard booted.contains(item.target) else { return nil }
                    if case .simulator(let name, _, _) = item.label { return .refused(.appRunning(name)) } else { return .refused(.appRunning(item.target)) }
                }
                if item.category == .derivedData, isBuiltSince(item, openFile: actions.openFile) { return .touchedSinceTheScan(item.target) }
                if item.category == .devCaches, item.target == DiskRules.gradleTemp(home: home) {
                    guard let runs = actions.gradleRuns() else { return .refused(.processesUnread) }
                    return runs ? .refused(.appRunning("Gradle")) : nil  // not words: a product's name
                }
                if item.category == .devCaches, item.target == DiskRules.emulatorTemp(home: home) {
                    guard let held = actions.heldFiles(item.target) else { return .refused(.processesUnread) }
                    return held.isDisjoint(with: item.paths) ? nil : .refused(.appRunning("Android Emulator"))  // not words: the tool's name
                }
                guard let app = cacheApp(item.category, root: item.target, home: home) else { return nil }
                if !askedRunning { askedRunning = true; running = actions.processes()?.map(\.path) }
                guard let running else { return .refused(.processesUnread) }
                return holder(app, root: item.target, running: running).map { .refused(.appRunning($0)) }
            }
            // Its disk was taken out since the scan: out of reach is not gone, and nothing of it was moved.
            let isAway = DiskUseRules.isOnAbsentDisk(BackgroundProbe.leads(item.target)) { FileManager.default.fileExists(atPath: $0) }
            if let held = isAway ? .refused(.gone) : heldSince() { out.failed.append(DiskFailure(label: item.label, problems: [held])); continue }
            var there = stood[item.id]
            switch item.category {
            case .simulators where item.target.hasPrefix(DiskRules.runtimePrefix):
                let id = String(item.target.dropFirst(DiskRules.runtimePrefix.count))
                if UUID(uuidString: id) == nil { problems.append(.notASimulator) }
                else {
                    let (code, err) = actions.run("/usr/bin/xcrun", ["simctl", "runtime", "delete", id])
                    if code != 0 { problems.append(.refused(err ?? .exitedSilently(tool: "simctl", code: code))) }
                }
            case .simulators:
                if UUID(uuidString: item.target) == nil { problems.append(.notASimulator) }
                else {
                    let (code, err) = actions.run("/usr/bin/xcrun", ["simctl", "delete", item.target])
                    if code != 0 { problems.append(.refused(err ?? .exitedSilently(tool: "simctl", code: code))) }
                }
            case .unrealEngines:
                if let problem = removeEngine(item, home: home, actions: actions) { problems.append(problem) }
            case .androidEmulators:
                let r = removeEmulator(item, home: home, actions: actions)
                (problems, went, tore) = (r.problems, r.went, r.tore)
            case .claudeChats:
                let r = removeChats(item, home: home, now: now, actions: actions)
                (problems, went, gone) = (r.problems, r.went, r.gone)
            case .crashSymbols:
                // What went is what the tool says before less what it says after: compacting gives back more than the row had counted. Where it did not say one of them, the row's own.
                func size() -> UInt64? { actions.symbolStatus().flatMap(SymbolStore.init(status:))?.bytes }
                let before = size()
                let (code, err) = actions.run(SymbolStore.tool, SymbolStore.emptying)
                if code != 0 { problems.append(.refused(err ?? .exitedSilently(tool: "symbolscache", code: code))) }
                else if var after = size() {
                    if SymbolStore.mayCompact(left: after, free: actions.diskFree()) {
                        // Refused or not, what the delete freed counts.
                        _ = actions.run(SymbolStore.tool, SymbolStore.compacting)
                        after = size() ?? after
                    }
                    if let before { there = before > after ? before - after : 0 }
                }
            case .snapshots:
                if !DiskRules.isSnapshotDate(item.target) { problems.append(.notASnapshot) }
                else if actions.run("/usr/bin/tmutil", ["deletelocalsnapshots", item.target]).0 != 0 {
                    // macOS lets a snapshot go by itself after a day: nothing is left to ask a password for.
                    if let there = actions.snapshots(), !there.contains(item.target) { break }
                    if passwordRefused { problems.append(.refused(.cancelled)); break }
                    // tmutil needs root for this on some macOS versions; the owner sees macOS's own password prompt.
                    do { try actions.admin("/usr/bin/tmutil deletelocalsnapshots " + LaunchCommand.shellQuote(item.target)) }
                    catch { passwordRefused = Refusal(error) == .cancelled; problems.append(.refused(Refusal(error))) }
                }
            case .trash:
                for (i, p) in item.paths.enumerated() {
                    guard DiskRules.isTrashChild(p, home: home) else { problems.append(.notInTheTrash(p)); continue }
                    // Another file under a listed name is not the one he saw listed.
                    if let numbers = item.numbers, i < numbers.count, fileNumber(p) != numbers[i] { gone += 1; continue }
                    do { try actions.erase(p); went += 1 } catch where isGone(error) { gone += 1 } catch { tore = true; problems.append(.refused(Refusal(error))) }
                }
            case .ownFolders:
                // The owner's own folders (T137): their own guard against the list as it is now, never the cache roots'.
                guard isFolder(item.target) else { problems.append(.refused(.gone)); break }
                // Nothing was listed: an empty folder is done with; one that could not be read is not.
                if item.paths.isEmpty, children(item.target) != [] { problems.append(.touchedSinceTheScan(item.target)) }
                let mayGo = OwnFolders.mayBeEmptied(item.target, saved: actions.ownFolders(), home: home, moved: OwnFolderList.movedPersonal(home: home), resolve: realPath,
                                                    holdsProject: actions.holdsProject)
                for p in item.paths {
                    guard mayGo, OwnFolders.isChild(p, of: item.target), !OwnFolders.isOffered(p, offered(), resolve: realPath) else { problems.append(.outsideTheSafeFolders(p)); continue }
                    let moved = emulators.filter { OwnFolders.isOffered(p, $0.places, resolve: realPath) }
                    if !moved.isEmpty {
                        guard let processes = actions.processes(), let isOpen = actions.openFile(moved.flatMap(\.places)) else { problems.append(.refused(.processesUnread)); continue }
                        if !isOpen, processes.contains(where: DiskRules.isUntoldEmulator) { problems.append(.refused(.processesUnread)); continue }
                        if isOpen || moved.contains(where: { avd in processes.contains { DiskRules.runsEmulator(avd.id, $0) } }) { problems.append(.refused(.appRunning("Android Emulator"))); continue }  // not words: the tool's name
                    }
                    do { try actions.moveToTrash(p); went += 1 } catch where isGone(error) { gone += 1 } catch { problems.append(.refused(Refusal(error))) }
                }
            case .oldFiles:
                // The owner's own files: their own guard (never the cache roots'), then the disk asked again.
                for p in item.paths {
                    guard OldFiles.isRemovable(p, home: home), !offered().contains(where: { p == $0 || p.hasPrefix($0 + "/") }) else {
                        problems.append(.outsideTheSafeFolders(p)); continue
                    }
                    if emulators.contains(where: { OwnFolders.isOffered(p, $0.places, resolve: realPath) }) { problems.append(.outsideTheSafeFolders(p)); continue }
                    switch actions.stillUntouched(p, item.use.fact?.date) {
                    case nil: gone += 1; continue
                    case false?: problems.append(.touchedSinceTheScan(p)); continue
                    case true?: break
                    }
                    do { try actions.moveToTrash(p); went += 1 } catch where isGone(error) { gone += 1 } catch { problems.append(.refused(Refusal(error))) }
                }
            case .huggingFace where isLinkedElsewhere(item, home: home):
                problems.append(.touchedSinceTheScan(item.target))
            case .aiModels:
                // The stores are read again now: a moved store the owner gave back since the scan lets no row go.
                let stores = actions.aiStores(home)
                aiStores = stores
                if let problem = releaseModel(item, home: home, stores: stores, actions: actions, paths: &paths) { problems.append(problem); break }
                if item.bytes != nil, paths != item.paths { there = measured(item, paths, home: home) }
                fallthrough
            default:
                if item.category == .androidImages {
                    let fact = imageFact ?? self.imageFact(home: home, imageFolders(home: home) ?? [])
                    imageFact = fact
                    if DiskUseRules.isUsedSince(item.use.fact, now: fact(item.target)) { problems.append(.touchedSinceTheScan(item.target)); break }
                }
                // A model is its folder or manifest and the weights it links to: without the first the rest stays, or the tool lists a
                // model it cannot load.
                let whole = item.category == .huggingFace || item.category == .aiModels
                for p in paths where !(whole && !problems.isEmpty) {
                    guard DiskRules.isRemovable(p, home: home, hasFinishedFile: actions.hasFinishedFile, aiStores: aiStores, holdsHistory: holdsLocalHistory) else {
                        // A render folder inside one that went just before.
                        if item.category == .renders, fileNumber(p) == nil { gone += 1 } else { problems.append(.outsideTheSafeFolders(p)) }
                        continue
                    }
                    // A date folder of Archives was offered because it was empty: an archive made since stays.
                    if item.category == .archives, (p as NSString).deletingLastPathComponent.hasSuffix("/Xcode/Archives"), let now = children(p), !now.isEmpty {
                        problems.append(.touchedSinceTheScan(p)); continue
                    }
                    do {
                        if item.target == DiskRules.gradleTemp(home: home) { try trashGradleTemp(p, home: home, actions: actions) } else { try actions.moveToTrash(p) }
                        went += 1
                    } catch where isGone(error) { gone += 1; continue } catch {
                        problems.append(.refused(Refusal(error))); continue
                    }
                    if item.category == .archives { tidyArchiveDay(after: p, home: home, actions: actions) }
                }
            }
            if problems.isEmpty {
                out.done.append(item.id)
                // An item whose every path had already gone freed nothing here.
                let freed = gone > 0 && gone == paths.count ? 0 : there ?? item.bytes ?? 0
                if item.category.permanent { out.erased += freed } else { out.movedToTrash += freed }
            } else {
                let failure = DiskFailure(label: item.label, problems: problems)
                // Only then is what stayed measured: a refused engine version is 54 GB to walk for nothing.
                guard went > 0 || tore else { out.failed.append(failure); continue }
                // What went although the rest did not: the row's size without what is still there.
                let left = measured(item, paths, home: home)
                let freed = (there ?? item.bytes).map { $0 > left ? $0 - left : 0 } ?? 0
                if went > 0 || freed > 0 { out.partly.append(failure) } else { out.failed.append(failure) }
                if item.category.permanent { out.erased += freed } else { out.movedToTrash += freed }
            }
        }
        log.notice("remove: \(out.done.count) done, \(out.partly.count) in part, \(out.failed.count) failed, \(out.movedToTrash) bytes to the Trash, \(out.erased) bytes erased")
        return out
    }

    /// Whether a project was built since its row was read, or a build works in its folder now: "built 40 days ago" is no yes to moving that from under it (T284).
    static func isBuiltSince(_ item: DiskItem, openFile: ([String]) -> Bool?) -> Bool {
        if case .built(let said) = item.use.fact, let last = NSDictionary(contentsOfFile: item.target + "/info.plist")?["LastAccessedDate"] as? Date,
           last > said.addingTimeInterval(1) { return true }
        return openFile(item.paths) == true
    }

    /// Those of a row's paths that are still there. Another file under a listed name of the Trash is not the one he saw listed (T206).
    private static func stillThere(_ item: DiskItem, _ paths: [String]) -> [String] {
        paths.enumerated().filter { i, p in
            guard let now = fileNumber(p) else { return false }
            return item.numbers.map { i >= $0.count || $0[i] == now } ?? true
        }.map(\.element)
    }

    /// What stands of a row now, measured as its size was: of a cache that shares its files with every project, a chat's copies and the Trash only what deleting them gives back. Measured whole, what had
    /// stayed of uv's was more than the row had said, and nothing had been freed (the laptop's T223, B13; T242).
    static func measured(_ item: DiskItem, _ paths: [String], home: String) -> UInt64 {
        let there = stillThere(item, paths)
        let isShared = [.claudeChats, .trash].contains(item.category)
            || item.category == .devCaches && DiskRules.devCacheRoots(home: home).contains { $0.path == item.target && DiskRules.sharingTools.contains($0.tool) }
        return isShared ? ownBytes(of: there) : there.reduce(0) { $0 + Uninstaller.size(of: $1) }
    }

    /// The files of the shared store each downloaded model links to, by the model's folder.
    static func huggingFaceLinks(_ kids: [String], hub: String) -> [String: Set<String>] {
        kids.filter { DiskRules.huggingFaceName(($0 as NSString).lastPathComponent) != nil }.reduce(into: [:]) { $0[$1] = sharedFiles(linkedFrom: $1, shared: hub + "/blobs") }
    }

    /// Whether another model links to one of a row's shared files by now, or may: downloaded since the scan, it lost its weights to
    /// the Trash (T206).
    static func isLinkedElsewhere(_ item: DiskItem, home: String) -> Bool {
        let hub = home + "/.cache/huggingface/hub", shared = item.paths.filter { $0.hasPrefix(hub + "/blobs/") }
        guard !shared.isEmpty else { return false }
        guard let kids = children(hub) else { return true }
        return huggingFaceLinks(kids, hub: hub).contains { model, files in model != item.target && (children(model) == nil || !files.isDisjoint(with: shared)) }
    }

    /// A path that is no longer there is what removing it wanted: it is not reported as refused. Before this, a cache
    /// file Homebrew deleted between the scan and the click showed as "Not removed: … doesn't exist" (T39 section 7).
    static func isGone(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == NSCocoaErrorDomain && e.code == NSFileNoSuchFileError
    }

    /// Before a local AI model's files go (T72): refused when its store says by now that another model uses one of them
    /// (`ollama cp gemma4:26b mine` took the weights away from "mine", T206), and while its app holds it (loaded now, or Docker Desktop running,
    /// which owns models.json); a Docker model is first taken out of models.json, as Docker's own delete does, so Docker
    /// never lists a model whose files are in the Trash. A model already gone from the index only has its files moved.
    /// - paths: the model's own files as they are now: a file it shared with one that has just gone was in neither row, and stayed on the
    ///   disk on no page, weights and all (T206).
    private static func releaseModel(_ item: DiskItem, home: String, stores: AIModels.Stores, actions: Actions, paths: inout [String]) -> DiskProblem? {
        guard let app = AIModels.app(of: item.target, home: home, stores: stores) else { return .outsideTheSafeFolders(item.target) }
        let model = AIModels.Model(app: app, name: "", target: item.target, files: [], paths: item.paths)
        // No list: whether its app holds it is unknown, so it stays — read as empty, a loaded model went to the Trash
        // under Ollama (the laptop's 490823d9, ported T123).
        guard let processes = actions.processes() else { return .refused(.processesUnread) }
        if let who = AIModels.holder(model, processes: processes) { return .refused(.appRunning(who)) }
        let (now, unread) = AIModelProbe.models(home: home, stores: stores)
        // Whose the shared files are only all the lists of the store together say.
        if [.ollama, .docker].contains(app), unread.contains(where: { item.target.hasPrefix($0 + "/") }) { return .touchedSinceTheScan(item.target) }
        if let row = now.first(where: { $0.target == item.target }) {
            // More files are its own by now when the other model that used them has just gone with it: of two ticked ones the second was
            // refused. One more list in its row is a copy of it (`ollama cp`), which uses them all.
            func lists(_ paths: [String]) -> Set<String> { Set(paths.filter { $0.contains("/manifests/") }) }
            guard Set(item.paths).isSubset(of: row.paths), lists(item.paths) == lists(row.paths) else { return .touchedSinceTheScan(item.target) }
            paths = row.paths
        } else if now.contains(where: { !Set($0.files + $0.paths).isDisjoint(with: item.paths) }) { return .touchedSinceTheScan(item.target) }
        guard let id = AIModels.dockerID(manifest: item.target, home: home) else { return nil }
        let index = AIModels.docker(home: home) + "/models.json"
        guard let data = FileManager.default.contents(atPath: index), let kept = AIModels.dockerIndex(data, without: id) else { return nil }
        do { try kept.write(to: URL(fileURLWithPath: index), options: .atomic) } catch { return .refused(Refusal(error)) }
        return nil
    }

    /// The date folder an archive leaves empty goes to the Trash after it, through the same guard. A failure here does
    /// not fail the item — the archive the owner chose is gone, and an empty folder left behind is the state before
    /// T17 — so it is logged, not shown.
    private static func tidyArchiveDay(after archive: String, home: String, actions: Actions) {
        let day = (archive as NSString).deletingLastPathComponent
        guard let left = children(day), let empty = DiskRules.emptiedArchiveDay(of: archive, home: home, left: left),
              DiskRules.isRemovable(empty, home: home, hasFinishedFile: actions.hasFinishedFile) else { return }
        // The error code only: Foundation's message names the folder, and this log never carries paths.
        do { try actions.moveToTrash(empty) } catch { log.notice("remove: an emptied archive date folder stayed, error \((error as NSError).code)") }
    }
}
