import AppKit
import Foundation
import PulseCore

/// T135 (owner 2026-12-15, all four picked): the cleanup kinds added after the first twelve - Android emulator system
/// images, Unreal Engine versions, developer tool caches and every other app's cache folder - and T140's emulators. Kept out of DiskProbe.swift,
/// which already holds the first twelve and the remover.
extension DiskProbe {
    /// T140: one row per emulator whose folder lies in ~/.android/avd, Android Studio's place (all six here,
    /// 2026-12-15). In use while it runs; otherwise dated by its last start - every start rewrites
    /// `emu-launch-params.txt` and `hardware-qemu.ini` (measured) - or, never started, by when it was made.
    /// `processes`: the emulator processes and their arguments; nil when macOS gave no list, so no row is called unused.
    static func androidEmulators(home: String, now: Date, processes: [AIModels.RunningCommand]?) -> DiskGroup {
        let dir = DiskRules.androidAVDs(home: home)
        guard let entries = children(dir) else { return DiskGroup(category: .androidEmulators, items: [], note: .folderUnread) }
        let folders = entries.filter { $0.hasSuffix(".avd") && isFolder($0) && DiskRules.avdPaths($0, home: home) != nil }
        guard !folders.isEmpty else { return DiskGroup(category: .androidEmulators, items: [], note: .noEmulators) }
        let fm = FileManager.default
        let items = folders.map { folder -> DiskItem in
            let (_, ini) = DiskRules.avdPaths(folder, home: home)!
            let id = ((ini as NSString).lastPathComponent as NSString).deletingPathExtension
            let config = (try? String(contentsOfFile: folder + "/config.ini", encoding: .utf8)) ?? ""
            let name = DiskRules.iniValue("avd.ini.displayname", in: config) ?? DiskRules.avdName(id)
            let modified = { (f: String) in (try? fm.attributesOfItem(atPath: folder + "/" + f))?[.modificationDate] as? Date }
            let fact: DiskUseFact?
            if let processes {
                if processes.contains(where: { DiskRules.runsEmulator(id, $0) }) { fact = .running("Android Emulator") }  // not words: the tool's name
                else if let last = [modified("emu-launch-params.txt"), modified("hardware-qemu.ini")].compactMap({ $0 }).max() { fact = .started(last) }
                else { fact = ((try? fm.attributesOfItem(atPath: folder))?[.creationDate] as? Date).map(DiskUseFact.neverStarted) }
            } else {
                fact = nil
            }
            let use = DiskUse(fact, now: now)
            let paths = [folder] + (fm.fileExists(atPath: ini) ? [ini] : [])
            return DiskItem(category: .androidEmulators, target: folder, label: .plain(name), paths: paths,
                            bytes: paths.reduce(0) { $0 + Uninstaller.size(of: $1) }, ticked: DiskUseRules.ticked(.androidEmulators, use), use: use)
        }
        return DiskGroup(category: .androidEmulators, items: items)
    }

    /// The emulator processes and their arguments, read for the scan: only paths that may be an emulator have their
    /// arguments read (`DiskRules.mayBeEmulator`), not every process's.
    static func emulatorProcesses() -> [AIModels.RunningCommand]? {
        ProcessProbe().read()?.filter { DiskRules.mayBeEmulator($0.path) }
            .map { AIModels.RunningCommand(path: $0.path, args: ProcessProbe.arguments($0.pid) ?? []) }
    }

    /// Erases an emulator's folder, then the `.ini` that lists it, for good. Asked again right before: both must still
    /// be that emulator's two paths, and no process may run it.
    static func removeEmulator(_ item: DiskItem, home: String, actions: Actions) -> [DiskProblem] {
        guard let (folder, ini) = DiskRules.avdPaths(item.target, home: home), item.paths == [folder] || item.paths == [folder, ini] else {
            return [.outsideTheSafeFolders(item.target)]
        }
        guard let processes = actions.processes() else { return [.refused(.processesUnread)] }
        let id = ((ini as NSString).lastPathComponent as NSString).deletingPathExtension
        if processes.contains(where: { DiskRules.runsEmulator(id, $0) }) { return [.refused(.appRunning("Android Emulator"))] }  // not words: the tool's name
        for p in item.paths {
            do { try actions.erase(p) } catch where isGone(error) { continue } catch { return [.refused(Refusal(error))] }
        }
        return []
    }

    /// One row per image folder (`system-images/<api>/<tag>/<abi>`), in use while an emulator's `config.ini` names it.
    static func androidImages(home: String, now: Date) -> DiskGroup {
        let base = DiskRules.androidSystemImages(home: home)
        let sdk = (base as NSString).deletingLastPathComponent
        guard let apis = children(base) else { return DiskGroup(category: .androidImages, items: [], note: .folderUnread) }
        var images: [String] = []
        for api in apis where isFolder(api) {
            for tag in children(api) ?? [] where isFolder(tag) { images += (children(tag) ?? []).filter(isFolder) }
        }
        guard !images.isEmpty else { return DiskGroup(category: .androidImages, items: [], note: .nothingCached) }
        let (users, allRead) = emulators(home: home, sdk: sdk)
        let items = images.map { image in
            // An emulator that could not be read may name this image: unknown, never "no emulator uses it".
            let fact: DiskUseFact? = users[image].map { .emulatorsUseIt($0.sorted()) } ?? (allRead ? .noEmulatorUsesIt : nil)
            let label = image.dropFirst(base.count + 1).split(separator: "/").joined(separator: " · ")
            return item(.androidImages, image, .plain(label), DiskUse(fact, now: now))
        }
        return DiskGroup(category: .androidImages, items: items)
    }

    /// The emulators (AVDs) by the image folder each runs, and whether every one was read.
    static func emulators(home: String, sdk: String) -> (users: [String: [String]], allRead: Bool) {
        let dir = DiskRules.androidAVDs(home: home)
        guard let inis = children(dir) else { return ([:], false) }
        var users: [String: [String]] = [:], allRead = true
        for ini in inis where ini.hasSuffix(".ini") {
            let text = (try? String(contentsOfFile: ini, encoding: .utf8)) ?? ""
            // `path=` is absolute; `path.rel=avd/<name>.avd` is relative to ~/.android.
            let avd = DiskRules.iniValue("path", in: text)
                ?? DiskRules.iniValue("path.rel", in: text).map { (dir as NSString).deletingLastPathComponent + "/" + $0 }
            guard let avd, let config = try? String(contentsOfFile: avd + "/config.ini", encoding: .utf8),
                  let image = DiskRules.avdImage(config: config) else { allRead = false; continue }
            let name = DiskRules.iniValue("avd.ini.displayname", in: config)
                ?? DiskRules.avdName(((ini as NSString).lastPathComponent as NSString).deletingPathExtension)
            users[sdk + "/" + image, default: []].append(name)
        }
        return (users, allRead)
    }

    /// One row per engine version in the Launcher's list whose folder exists. In use while it runs or a project names
    /// it; otherwise dated by the last write to Unreal's own data folder for that version.
    static func unrealEngines(home: String, now: Date) -> DiskGroup {
        guard let data = FileManager.default.contents(atPath: DiskRules.launcherInstalled(home: home)) else {
            return DiskGroup(category: .unrealEngines, items: [], note: .nothingCached)
        }
        let installs = DiskRules.engineInstalls(launcherJSON: data).filter { isFolder($0.location) }
        guard !installs.isEmpty else { return DiskGroup(category: .unrealEngines, items: [], note: .nothingCached) }
        let projects = unrealProjects(home: home)
        let running = ProcessProbe().read().map { $0.map(\.path) }
        let items = installs.map { e -> DiskItem in
            let fact: DiskUseFact?
            let users = Set(projects.filter { $0.version == e.version }.map(\.name)).sorted()
            if let holder = running?.first(where: { $0.hasPrefix(e.location + "/") }) {
                fact = .running(DiskRules.processName(holder))
            } else if !users.isEmpty {
                fact = .projectsUseIt(users)
            } else if running == nil {
                // The process list was not read: it may run now (T123).
                fact = nil
            } else {
                fact = newestChange(DiskRules.unrealVersionData(e.version, home: home), depth: 2).map(DiskUseFact.used)
            }
            return item(.unrealEngines, e.location, .plain("Unreal Engine " + e.version), DiskUse(fact, now: now))  // not words: a product's name
        }
        return DiskGroup(category: .unrealEngines, items: items)
    }

    /// The Unreal projects on this Mac and the engine version each names: `.uproject` files under ~/Desktop/Projects
    /// (six levels, as the render walk) and ~/Documents/Unreal Projects (the editor's default place). A project's own
    /// big folders are not walked.
    static func unrealProjects(home: String) -> [(name: String, version: String)] {
        let skip: Set<String> = ["node_modules", "Saved", "Intermediate", "Content", "Binaries", "DerivedDataCache", "Plugins"]
        var found: [(String, String)] = []
        for (root, depth) in [(home + "/Desktop/Projects", 6), (home + "/Documents/Unreal Projects", 3)] {
            let e = FileManager.default.enumerator(atPath: root)
            while let rel = e?.nextObject() as? String {
                let name = (rel as NSString).lastPathComponent
                // skipDescendants only on a folder, and `level` read before it (LESSONS 2026-11-22).
                let isDir = e?.fileAttributes?[.type] as? FileAttributeType == .typeDirectory
                if isDir, name.hasPrefix(".") || skip.contains(name) || (e?.level ?? 0) >= depth { e?.skipDescendants(); continue }
                guard name.hasSuffix(".uproject"), let data = FileManager.default.contents(atPath: root + "/" + rel),
                      let v = DiskRules.engineAssociation(uproject: data) else { continue }
                found.append(((name as NSString).deletingPathExtension, v))
            }
        }
        return found
    }

    /// The developer tool caches and the Launcher's vault, each offered whole; a row names its tool. The vault is never
    /// ticked by a scan (T134).
    static func devCaches(home: String, now: Date) -> DiskGroup {
        let launcher = CacheApp(bundleID: "com.epicgames.EpicGamesLauncher", bundle: "Epic Games Launcher.app")  // not words: the app bundle's file name
        let tools = DiskRules.devCacheRoots(home: home).map { ($0.path, $0.tool) } + [(DiskRules.epicVaultCache, "Epic Games Launcher")]  // not words: a product's name
        let running = ProcessProbe().read().map { $0.map(\.path) }
        var group = wholeCache(.devCaches, tools.map { ($0.0, $0.0 == DiskRules.epicVaultCache ? launcher : nil) }, now: now, running: running)
        let names = Dictionary(tools, uniquingKeysWith: { a, _ in a })
        for i in group.items.indices {
            group.items[i].label = .plain((names[group.items[i].target] ?? "") + " · " + (group.items[i].target as NSString).abbreviatingWithTildeInPath)
        }
        return DiskRules.untickAskedFirst(group, home: home)
    }

    /// Every other app's folder in ~/Library/Caches of `DiskRules.libraryCacheMinimumBytes` or more, one row per app,
    /// named as Finder names the app when macOS knows it. In use while a process runs from the app, or from a path
    /// holding the folder's name ("Google" while Google Chrome runs); otherwise dated as every cache is.
    static func libraryCaches(home: String, now: Date) -> DiskGroup {
        let root = DiskRules.libraryCaches(home: home)
        guard let all = children(root) else { return DiskGroup(category: .libraryCaches, items: [], note: .folderUnread) }
        var names: [String: String] = [:]
        let roots = all.filter { isFolder($0) && DiskRules.isOtherAppCache(($0 as NSString).lastPathComponent, home: home) }.map { path -> (String, CacheApp?) in
            let folder = (path as NSString).lastPathComponent
            // An app's updater keeps `<bundle id>.ShipIt` beside its cache.
            let id = folder.hasSuffix(".ShipIt") ? String(folder.dropLast(".ShipIt".count)) : folder
            let app = id.contains(".") ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) : nil
            names[path] = app.map { FileManager.default.displayName(atPath: $0.path) } ?? folder
            return (path, CacheApp(bundleID: id, bundle: app?.lastPathComponent ?? folder + ".app", alsoRunning: "/" + folder))
        }
        let running = ProcessProbe().read().map { $0.map(\.path) }
        var group = wholeCache(.libraryCaches, roots, now: now, running: running)
        group.items = group.items.filter { ($0.bytes ?? .max) >= DiskRules.libraryCacheMinimumBytes }.map {
            var i = $0
            i.label = .plain(names[i.target] ?? (i.target as NSString).lastPathComponent)
            return i
        }
        if group.items.isEmpty, group.note == nil { group.note = .nothingCached }
        return group
    }

    static func isFolder(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    // MARK: remove an engine version

    /// Moves an engine version's folder to the Trash and takes it out of the Launcher's list. Asked again right before:
    /// the folder must still be a version the Launcher lists, nothing may run from it, and the Launcher must not run,
    /// since it writes its list back from memory.
    static func removeEngine(_ item: DiskItem, home: String, actions: Actions) -> DiskProblem? {
        let file = DiskRules.launcherInstalled(home: home), location = item.target
        guard item.paths == [location], location.split(separator: "/").count >= 3, !home.hasPrefix(location),
              let data = FileManager.default.contents(atPath: file),
              DiskRules.engineInstalls(launcherJSON: data).contains(where: { $0.location == location }),
              let without = DiskRules.launcherInstalled(data, without: location) else {
            return .outsideTheSafeFolders(location)
        }
        guard let processes = actions.processes() else { return .refused(.processesUnread) }
        if processes.contains(where: { $0.path.hasPrefix(location + "/") }) { return .refused(.appRunning("UnrealEditor")) }  // not words: the app's name
        if processes.contains(where: { $0.path.contains("/Epic Games Launcher.app/") }) {  // not words: the app bundle's file name
            return .refused(.appRunning("Epic Games Launcher"))  // not words: a product's name
        }
        do { try actions.moveToTrash(location) } catch { return .refused(Refusal(error)) }
        do { try without.write(to: URL(fileURLWithPath: file), options: .atomic) } catch { return .refused(Refusal(error)) }
        return nil
    }
}
