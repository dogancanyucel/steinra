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
                if processes.contains(where: { DiskRules.runsEmulator(id, $0) }) || ProcessProbe.hasOpenFile(under: [folder]) == true { fact = .running("Android Emulator") }  // not words: the tool's name
                else if processes.contains(where: DiskRules.isUntoldEmulator) { fact = nil }
                else if let last = [modified("emu-launch-params.txt"), modified("hardware-qemu.ini")].compactMap({ $0 }).max() { fact = .started(last) }
                else { fact = ((try? fm.attributesOfItem(atPath: folder))?[.creationDate] as? Date).map(DiskUseFact.neverStarted) }
            } else {
                fact = nil
            }
            let use = DiskUse(fact, now: now)
            let paths = [folder] + (names(ini, folder, home: home) ? [ini] : [])
            return DiskItem(category: .androidEmulators, target: folder, label: .plain(name), paths: paths,
                            bytes: paths.reduce(0) { $0 + Uninstaller.size(of: $1) }, ticked: DiskUseRules.ticked(.androidEmulators, use), use: use)
        }
        return DiskGroup(category: .androidEmulators, items: items)
    }

    /// Whether an emulator's `.ini` is there and names this folder. He may have moved the emulator to another disk and left its old folder: the `.ini` is the living one's then,
    /// and went for good with the leftover (the laptop's T223, B17; T242).
    static func names(_ ini: String, _ folder: String, home: String) -> Bool {
        guard let named = avdFolder(ini, home: home) else { return false }
        return realPath(named) == realPath(folder)
    }

    /// The folder an `.ini` names, as the emulator reads it (tried with one 2026-12-23): the whole path, and where nothing stands there, his home folder having been renamed, the
    /// one beside ~/.android. Read by the whole path alone, the emulator went for good and its `.ini` stayed, and every image was "not known" from then on (T242).
    static func avdFolder(_ ini: String, home: String) -> String? {
        let named = DiskRules.avdFolders(ini: (try? String(contentsOfFile: ini, encoding: .utf8)) ?? "", home: home)
        // On a disk that is out it may well stand.
        guard let first = named.first, !isFolder(first), !DiskUseRules.isOnAbsentDisk(BackgroundProbe.leads(first), exists: { FileManager.default.fileExists(atPath: $0) }) else { return named.first }
        return named.dropFirst().first(where: isFolder) ?? first
    }

    /// Each emulator Android Studio lists and its folder, wherever he moved it, by all its places (`OwnFolderList.places`).
    static func emulatorFolders(home: String) -> [(id: String, places: [String])] {
        (children(DiskRules.androidAVDs(home: home)) ?? []).filter { $0.hasSuffix(".ini") }.compactMap { ini in
            avdFolder(ini, home: home).map { (((ini as NSString).lastPathComponent as NSString).deletingPathExtension, OwnFolderList.places($0, home: home)) }
        }
    }

    /// The emulator processes and their arguments, read for the scan: only paths that may be an emulator have their
    /// arguments read (`DiskRules.mayBeEmulator`), not every process's.
    static func emulatorProcesses() -> [AIModels.RunningCommand]? {
        ProcessProbe().read()?.filter { DiskRules.mayBeEmulator($0.path) }
            .map { AIModels.RunningCommand(path: $0.path, args: ProcessProbe.arguments($0.pid) ?? []) }
    }

    /// Erases an emulator's folder, then the `.ini` that lists it, for good. Asked again right before: both must still
    /// be that emulator's two paths, and no process may run it.
    /// - went: how many of its paths went; - tore: an erase stopped halfway. Its folder gone for good and only the `.ini` left read "Not
    ///   removed", with nothing freed (T206).
    static func removeEmulator(_ item: DiskItem, home: String, actions: Actions) -> (problems: [DiskProblem], went: Int, tore: Bool) {
        guard let (folder, ini) = DiskRules.avdPaths(item.target, home: home), item.paths == [folder] || item.paths == [folder, ini] else {
            return ([.outsideTheSafeFolders(item.target)], 0, false)
        }
        if item.paths.count == 2, fileNumber(ini) != nil, !names(ini, folder, home: home) { return ([.touchedSinceTheScan(ini)], 0, false) }
        guard let processes = actions.processes(), let isOpen = actions.openFile([folder]) else { return ([.refused(.processesUnread)], 0, false) }
        let id = ((ini as NSString).lastPathComponent as NSString).deletingPathExtension
        // An open file does not stop an erase on macOS: the emulator would run on over files that are gone for good. So its files are asked for too, whatever the list said (T252).
        if !isOpen, processes.contains(where: DiskRules.isUntoldEmulator) { return ([.refused(.processesUnread)], 0, false) }
        if isOpen || processes.contains(where: { DiskRules.runsEmulator(id, $0) }) { return ([.refused(.appRunning("Android Emulator"))], 0, false) }  // not words: the tool's name
        var went = 0
        for p in item.paths {
            do { try actions.erase(p); went += 1 } catch where isGone(error) { continue } catch { return ([.refused(Refusal(error))], went, true) }
        }
        return ([], went, false)
    }

    /// One row per image folder (`system-images/<api>/<tag>/<abi>`), in use while an emulator's `config.ini` names it.
    static func androidImages(home: String, now: Date) -> DiskGroup {
        let base = DiskRules.androidSystemImages(home: home)
        guard let images = imageFolders(home: home) else { return DiskGroup(category: .androidImages, items: [], note: .folderUnread) }
        guard !images.isEmpty else { return DiskGroup(category: .androidImages, items: [], note: .nothingCached) }
        let fact = imageFact(home: home, images)
        let items = images.map { image in
            let label = image.dropFirst(base.count + 1).split(separator: "/").joined(separator: " · ")
            return item(.androidImages, image, .plain(label), DiskUse(fact(image), now: now))
        }
        return DiskGroup(category: .androidImages, items: items)
    }

    /// Every image there is; nil when their folder cannot be listed.
    static func imageFolders(home: String) -> [String]? {
        children(DiskRules.androidSystemImages(home: home))?.filter(isFolder).flatMap { api in
            (children(api) ?? []).filter(isFolder).flatMap { tag in (children(tag) ?? []).filter(isFolder) }
        }
    }

    /// What the emulators say of each of these images now; the scan and the move ask the same (the laptop's T223, B4; T242).
    static func imageFact(home: String, _ images: [String]) -> (String) -> DiskUseFact? {
        let (users, listed) = emulators(home: home, sdk: (DiskRules.androidSystemImages(home: home) as NSString).deletingLastPathComponent)
        // An emulator of an image that is none of these names it in a way not known here: any of them may be the one.
        let allRead = listed && users.keys.allSatisfy(Set(images).contains)
        // An emulator that could not be read may name this image: unknown, never "no emulator uses it".
        return { users[$0].map { .emulatorsUseIt($0.sorted()) } ?? (allRead ? .noEmulatorUsesIt : nil) }
    }

    /// The files a shell reads as it starts, where he may have moved the emulators; and what launchd gives every app (`launchctl setenv`).
    static let shellProfiles = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bashrc", ".profile", ".config/fish/config.fish"]
    static func emulatorsAreElsewhere(home: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        DiskRules.emulatorVariables.contains { environment[$0]?.isEmpty == false }
            // A profile that is there and cannot be read may name one.
            || shellProfiles.contains { file in
                FileManager.default.contents(atPath: home + "/" + file).map { DiskRules.movesEmulators(profile: String(decoding: $0, as: UTF8.self)) }
                    ?? (fileNumber(home + "/" + file) != nil)
            }
    }

    /// The emulators (AVDs) by the image folder each runs, and whether every one was read. Without the folder nothing is known:
    /// `ANDROID_AVD_HOME` may have put them elsewhere, and every image in use was ticked as used by none (T206).
    static func emulators(home: String, sdk: String) -> (users: [String: [String]], allRead: Bool) {
        let dir = DiskRules.androidAVDs(home: home)
        guard isFolder(dir), let inis = children(dir) else { return ([:], false) }
        var users: [String: [String]] = [:], allRead = !emulatorsAreElsewhere(home: home)
        for ini in inis where ini.hasSuffix(".ini") {
            guard let avd = avdFolder(ini, home: home), let config = try? String(contentsOfFile: avd + "/config.ini", encoding: .utf8),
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
        let installs = DiskRules.engineInstalls(launcherJSON: data).filter { isEngine($0.location, home: home) }
        guard !installs.isEmpty else { return DiskGroup(category: .unrealEngines, items: [], note: .nothingCached) }
        let projects = unrealProjects(home: home)
        let running = ProcessProbe().read().map { $0.map(\.path) }
        let items = installs.map { e -> DiskItem in
            let fact: DiskUseFact?
            let (users, isKnown) = engineUse(e.version, projects)
            if let holder = running?.first(where: { $0.hasPrefix(e.location + "/") }) {
                fact = .running(DiskRules.processName(holder))
            } else if !users.isEmpty {
                fact = .projectsUseIt(users)
            } else if running == nil || !isKnown {
                // The process list was not read: it may run now (T123). Or who uses it nobody can say.
                fact = nil
            } else {
                fact = newestChange(DiskRules.unrealVersionData(e.version, home: home), depth: 2, now: now).map(DiskUseFact.used)
            }
            return item(.unrealEngines, e.location, .plain("Unreal Engine " + e.version), DiskUse(fact, now: now))  // not words: a product's name
        }
        return DiskGroup(category: .unrealEngines, items: items)
    }

    /// The projects of an engine version, and whether that is all there is to say. The scan and the move ask the same (the laptop's T223, B4; T242).
    static func engineUse(_ version: String, _ projects: (found: [(name: String, version: String)], unread: Set<String>, isWhole: Bool)) -> (users: [String], isKnown: Bool) {
        let users = Set(projects.found.filter { $0.version == version }.map(\.name)).sorted()
        return (users, !users.isEmpty || projects.isWhole && !projects.unread.contains(version))
    }

    /// The Unreal projects on this Mac and the engine version each names: `.uproject` files under ~/Desktop/Projects
    /// (six levels, as the render walk) and ~/Documents/Unreal Projects (the editor's default place). A project's own
    /// big folders are not walked.
    /// The projects each engine version's editor opened last count too, wherever they lie (`EditorSettings.ini`): one on another
    /// disk or in another folder did not hold its engine, 45 GB ticked after two quiet weeks (T206).
    /// - unread: the versions whose editor opened a project that cannot be read now (its disk is not connected, macOS refused): whether it still needs its engine nobody can say.
    /// - isWhole: false when a folder looked in, or a project in one, could not be read: that no project needs an engine cannot be said then. Documents refused to Steinra
    ///   read as "no project", and tens of GB were ticked after two quiet weeks (T242).
    static func unrealProjects(home: String) -> (found: [(name: String, version: String)], unread: Set<String>, isWhole: Bool) {
        let skip: Set<String> = ["node_modules", "Saved", "Intermediate", "Content", "Binaries", "DerivedDataCache", "Plugins"]
        var found: [(String, String)] = [], unread = Set<String>(), isWhole = true
        /// A file's bytes; nil, and `isMissed`, when it is there and cannot be read.
        func read(_ path: String, isMissed: () -> Void) -> Data? {
            if let data = FileManager.default.contents(atPath: path) { return data }
            if !BackgroundProbe.isGone(path) { isMissed() }
            return nil
        }
        for (root, depth) in [(home + "/Desktop/Projects", 6), (home + "/Documents/Unreal Projects", 3)] {
            if children(root) == nil { isWhole = false; continue }
            let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey], options: [],
                                                   errorHandler: { url, _ in if !BackgroundProbe.isGone(url.path) { isWhole = false }; return true })
            while let url = e?.nextObject() as? URL {
                let name = url.lastPathComponent
                // skipDescendants only on a folder, and `level` read before it (LESSONS 2026-11-22). A link to a folder is none.
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                if isDir, name.hasPrefix(".") || skip.contains(name) || (e?.level ?? 0) >= depth { e?.skipDescendants(); continue }
                guard !isDir, name.hasSuffix(".uproject"), let data = read(url.path, isMissed: { isWhole = false }), let v = DiskRules.engineAssociation(uproject: data) else { continue }
                found.append(((name as NSString).deletingPathExtension, v))
            }
        }
        let editors = children(DiskRules.unrealData(home: home))
        if editors == nil { isWhole = false }
        for version in editors ?? [] {
            let miss = { _ = unread.insert((version as NSString).lastPathComponent) }
            guard let settings = read(version + "/Saved/Config/MacEditor/EditorSettings.ini", isMissed: miss) else { continue }
            for path in DiskRules.recentProjects(editorSettings: DiskRules.unrealText(settings)) {
                guard let data = read(path, isMissed: miss), let v = DiskRules.engineAssociation(uproject: data) else { continue }
                found.append((((path as NSString).lastPathComponent as NSString).deletingPathExtension, v))
            }
        }
        return (found, unread, isWhole)
    }

    /// The developer tool caches and the Launcher's vault, each offered whole; a row names its tool. The vault is never
    /// ticked by a scan (T134).
    static func devCaches(home: String, now: Date) -> DiskGroup {
        let tools = DiskRules.devCacheRoots(home: home).map { ($0.path, $0.tool) } + [(DiskRules.epicVaultCache, "Epic Games Launcher")]  // not words: a product's name
        let running = ProcessProbe().read().map { $0.map(\.path) }
        var group = wholeCache(.devCaches, tools.map { ($0.0, cacheApp(.devCaches, root: $0.0, home: home)) }, now: now, running: running,
                               shared: Set(tools.filter { DiskRules.sharingTools.contains($0.1) }.map(\.0)))
        let names = Dictionary(tools, uniquingKeysWith: { a, _ in a })
        for i in group.items.indices {
            group.items[i].label = .plain((names[group.items[i].target] ?? "") + " · " + (group.items[i].target as NSString).abbreviatingWithTildeInPath)
        }
        if let left = gradleTemp(home: home, now: now, runs: gradleRuns()) {
            group.items.insert(left, at: group.items.firstIndex { names[$0.target] != "Gradle" } ?? group.items.endIndex)  // not words: a product's name
        }
        if let left = emulatorTemp(home: home, now: now, held: heldFiles(DiskRules.emulatorTemp(home: home))) { group.items.append(left) }
        let left = simulatorLeftovers(home: home)
        group.items += simulatorRows(left.found, listed: left.found.isEmpty ? nil : simulatorList(), now: now)
        if left.unread { group.note = .folderUnread } else if !group.items.isEmpty, group.note == .nothingCached { group.note = nil }
        return DiskRules.untickAskedFirst(group, home: home)
    }

    /// What piles up in a simulator (T310): its wallpaper store, or a test runner's temporary folder.
    struct SimulatorLeftover: Equatable {
        var udid: String, target: String, paths: [String], bytes: UInt64
        /// What it is, as it is named on the disk.
        var name: String
    }

    /// The simulators as simctl lists them now; nil when it gave no answer.
    static func simulatorList() -> [DiskRules.Simulator]? {
        BackgroundProbe.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"]).flatMap { DiskRules.simulators(json: Data($0.utf8)) }
    }

    /// The bundle id a container of a simulator's was made for: its folder has a new name after each install, so it is never told by its path.
    static func containerOwner(_ container: String) -> String? {
        NSDictionary(contentsOfFile: container + "/.com.apple.mobile_container_manager.metadata.plist")?["MCMMetadataIdentifier"] as? String  // not words: a file and its key
    }

    /// - unread: a folder there could not be listed. - store, runner: the least of each that is told of.
    static func simulatorLeftovers(home: String, store: UInt64 = DiskRules.posterStoreMinimumBytes, runner: UInt64 = DiskRules.testRunnerMinimumBytes) -> (found: [SimulatorLeftover], unread: Bool) {
        guard let devices = children(DiskRules.simulatorDevices(home: home)) else { return ([], true) }
        var found: [SimulatorLeftover] = [], unread = false
        for device in devices where UUID(uuidString: (device as NSString).lastPathComponent) != nil {
            let udid = (device as NSString).lastPathComponent
            func add(_ target: String, _ paths: [String], _ name: String, least: UInt64) {
                // Never a link, whose far end is somebody else's.
                guard !paths.isEmpty, realPath(target) == realPath(home) + target.dropFirst(home.count) else { return }
                let bytes = paths.reduce(UInt64(0)) { $0 + Uninstaller.size(of: $1) }
                if bytes >= least { found.append(SimulatorLeftover(udid: udid, target: target, paths: paths, bytes: bytes, name: name)) }
            }
            let posters = device + DiskRules.posterStore
            if isFolder(posters) { add(posters, [posters], (posters as NSString).lastPathComponent, least: store) }
            guard let apps = children(device + DiskRules.simulatorApps.dropLast()) else { unread = true; continue }
            for app in apps {
                guard let owner = containerOwner(app), DiskRules.isTestRunner(owner) else { continue }
                guard let kids = children(app + "/tmp") else { unread = true; continue }
                add(app + "/tmp", kids, owner + "/tmp", least: runner)
            }
        }
        return (found, unread)
    }

    /// Each as a row that names its simulator, in use while that one runs. - listed: nil when simctl said nothing: whether it runs is unknown then.
    static func simulatorRows(_ found: [SimulatorLeftover], listed: [DiskRules.Simulator]?, now: Date) -> [DiskItem] {
        found.map { left in
            let device = listed?.first { $0.udid == left.udid }
            let fact: DiskUseFact? = listed == nil ? nil : device?.booted == true ? .simulatorRunning : newestChange(left.target, depth: 2, now: now).map(DiskUseFact.used)
            let use = DiskUse(fact, now: now), named = device.map { $0.name + " · " + $0.runtime } ?? left.udid
            return DiskItem(category: .devCaches, target: left.target, label: .plain("Simulator · " + named + " · " + left.name), paths: left.paths, bytes: left.bytes,  // not words: the app's name
                            ticked: DiskUseRules.ticked(.devCaches, use), use: use)
        }
    }

    /// Whether a daemon of Gradle's runs now; nil when macOS gave no list.
    static func gradleRuns() -> Bool? { ProcessProbe.shared.read().map { JobsProbe.buildHelpers($0).values.contains("Gradle") } }  // not words: a product's name

    /// What Gradle left in its temporary folder (T300), in one row; nil while it is little.
    static func gradleTemp(home: String, now: Date, runs: Bool?) -> DiskItem? {
        let root = DiskRules.gradleTemp(home: home)
        // Its second name: what a refused move to the Trash could not give its own name back, for Gradle had made a new one.
        let there = [root, DiskRules.gradleTempInTrash(home: home)].filter { isFolder($0) && realPath($0) == realPath(home) + $0.dropFirst(home.count) }
        let bytes = there.reduce(UInt64(0)) { $0 + Uninstaller.size(of: $1) }
        guard bytes >= DiskRules.libraryCacheMinimumBytes else { return nil }
        // The folder itself is changed by each file that comes: half a million need not be asked.
        let use = DiskUse(runs == true ? .running("Gradle") : newestChange(root, depth: 0, now: now).map(DiskUseFact.used), now: now)  // not words: a product's name
        return DiskItem(category: .devCaches, target: root, label: .plain("Gradle · " + (root as NSString).abbreviatingWithTildeInPath), paths: there, bytes: bytes,  // not words: a product's name
                        ticked: runs != nil && DiskUseRules.ticked(.devCaches, use), use: use)
    }

    /// The files in a folder that a program of his has open; nil when macOS gives no list of programs.
    static func heldFiles(_ folder: String) -> Set<String>? { ProcessProbe.used(below: folder).map { Set($0.map(\.path)) } }

    /// What killed emulators left in their temporary folder (T339), in one row: only the files no program holds, for the others are a running emulator's disk. nil while it is little.
    /// - held: nil when nobody can say who holds one: then none is offered.
    static func emulatorTemp(home: String, now: Date, held: Set<String>?) -> DiskItem? {
        let root = DiskRules.emulatorTemp(home: home)
        guard let held, realPath(root) == root, let all = children(root) else { return nil }
        let left = all.filter { !held.contains($0) && (try? FileManager.default.attributesOfItem(atPath: $0))?[.type] as? FileAttributeType == .typeRegular }
        let bytes = left.reduce(UInt64(0)) { $0 + Uninstaller.size(of: $1) }
        guard bytes >= DiskRules.libraryCacheMinimumBytes else { return nil }
        let use = DiskUse(left.compactMap { newestChange($0, depth: 0, now: now) }.max().map(DiskUseFact.used), now: now)
        return DiskItem(category: .devCaches, target: root, label: .plain("Android Emulator · " + root), paths: left, bytes: bytes,  // not words: the tool's name
                        ticked: DiskUseRules.ticked(.devCaches, use), use: use)
    }

    /// Under a name the Finder shows; back under its own where the Trash does not take it.
    static func trashGradleTemp(_ path: String, home: String, actions: Actions) throws {
        let shown = DiskRules.gradleTempInTrash(home: home)
        guard path == DiskRules.gradleTemp(home: home), fileNumber(shown) == nil else { return try actions.moveToTrash(path) }
        try FileManager.default.moveItem(atPath: path, toPath: shown)
        do { try actions.moveToTrash(shown) } catch {
            try? FileManager.default.moveItem(atPath: shown, toPath: path)
            throw error
        }
    }

    /// Every other app's folder in ~/Library/Caches of `DiskRules.libraryCacheMinimumBytes` or more, one row per app,
    /// named as Finder names the app when macOS knows it. In use while a process runs from the app, or from a path
    /// holding the folder's name ("Google" while Google Chrome runs); otherwise dated as every cache is.
    static func libraryCaches(home: String, now: Date) -> DiskGroup {
        let root = DiskRules.libraryCaches(home: home)
        guard let all = children(root) else { return DiskGroup(category: .libraryCaches, items: [], note: .folderUnread) }
        var names: [String: String] = [:]
        let roots = all.filter { isFolder($0) && DiskRules.isOtherAppCache(($0 as NSString).lastPathComponent, home: home) }.map { path -> (String, CacheApp?) in
            let app = cacheApp(.libraryCaches, root: path, home: home)
            names[path] = app?.url.map { FileManager.default.displayName(atPath: $0.path) } ?? (path as NSString).lastPathComponent
            return (path, app)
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

    /// The app that fills the cache folder `root`: asked at the scan, and again right before it goes.
    static func cacheApp(_ c: DiskCategory, root: String, home: String) -> CacheApp? {
        // not words: the app bundles' file names
        let unreal = CacheApp(bundleID: "com.epicgames.UnrealEditor", bundle: "UnrealEditor.app")
        switch c {
        case .appCaches where root == home + "/Library/Caches/org.blenderfoundation.blender": return CacheApp(bundleID: "org.blenderfoundation.blender", bundle: "Blender.app")
        // T134: Zen's server can outlive the editor; while it runs its store is in use.
        case .appCaches where root == DiskRules.unrealZen(home: home): return CacheApp(bundleID: unreal.bundleID, bundle: unreal.bundle, alsoRunning: "/Zen/Install/")
        case .appCaches: return unreal
        case .devCaches: return root == DiskRules.epicVaultCache ? CacheApp(bundleID: "com.epicgames.EpicGamesLauncher", bundle: "Epic Games Launcher.app") : nil  // not words: a file name
        case .libraryCaches:
            let folder = (root as NSString).lastPathComponent
            // An app's updater keeps `<bundle id>.ShipIt` beside its cache.
            let id = folder.hasSuffix(".ShipIt") ? String(folder.dropLast(".ShipIt".count)) : folder
            let app = id.contains(".") ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) : nil
            return CacheApp(bundleID: id, bundle: app?.lastPathComponent ?? folder + ".app", url: app, folder: folder)
        default: return nil
        }
    }

    /// The running program that holds a cache, by the name a person knows it by: a process inside its app's bundle, its helper, one
    /// named after the cache's folder, or the app one of a maker's product folders belongs to (a running PyCharm holds JetBrains).
    static func holder(_ app: CacheApp, root: String, running: [String]) -> String? {
        var products: [String] = []
        if app.folder != nil { products = (children(root) ?? []).map { ($0 as NSString).lastPathComponent } }
        func holds(_ p: String) -> Bool {
            if p.contains("/" + app.bundle + "/Contents/") { return true }
            if let piece = app.alsoRunning, p.contains(piece) { return true }
            if let folder = app.folder, DiskRules.names(folder, in: p) { return true }
            return DiskRules.isProduct(products, of: p)
        }
        return running.first(where: holds).map(DiskRules.processName)
    }

    /// What of a maker's cache folder may go: a product folder with Local History in it is given as its other children.
    static func withoutLocalHistory(_ kids: [String]) -> [String] {
        kids.flatMap { kid -> [String] in
            if (kid as NSString).lastPathComponent == DiskRules.localHistory { return [] }
            guard isFolder(kid + "/" + DiskRules.localHistory) else { return [kid] }
            return (children(kid) ?? []).filter { ($0 as NSString).lastPathComponent != DiskRules.localHistory }
        }
    }

    /// Whether a folder of ~/Library/Caches is a product's or a maker's with Local History in it.
    static func holdsLocalHistory(_ path: String) -> Bool {
        isFolder(path + "/" + DiskRules.localHistory) || (children(path) ?? []).contains { isFolder($0 + "/" + DiskRules.localHistory) }
    }

    /// A project keeps its history in it: a folder with a `.git`, or with one right below, is no render folder whatever it holds.
    static func isProject(_ folder: String) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: folder + "/.git") || (children(folder) ?? []).contains { fm.fileExists(atPath: $0 + "/.git") }
    }

    /// What deleting a tree gives back. APFS keeps a cloned file's blocks for its other copy, and a file with a second name
    /// outside the tree stays under that one: of 2.72 GB in the owner's uv cache 1.70 were its own (measured 2026-12-22; the
    /// laptop's 7d91e6d8).
    /// - paths: a file with a name in two of them is counted once, for deleting them all, and so is one whose every whole copy lies in them (T256): nine chats' copies of a game held
    ///   176 GB by their files' sizes, 33 by what is each file's alone, 38.6 so, and 39.3 by their blocks compared one by one (2026-12-23). A copy whose original was changed in
    ///   place since shares blocks macOS does not tell of, and is said a little too large.
    static func ownBytes(of paths: [String]) -> UInt64 {
        enum Shared: Hashable { case file(ino_t), clone(UInt64) }
        var shared: [Shared: (seen: UInt32, of: UInt32, bytes: UInt64)] = [:], sum: UInt64 = 0
        func note(_ key: Shared, of all: UInt32, _ bytes: UInt64) { shared[key] = ((shared[key]?.seen ?? 0) + 1, all, bytes) }
        var roots: [UnsafeMutablePointer<CChar>?] = paths.map { strdup($0) } + [nil]
        defer { roots.forEach { free($0) } }
        guard !paths.isEmpty, let walk = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return 0 }
        defer { fts_close(walk) }
        while let entry = fts_read(walk) {
            guard [FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT].contains(Int32(entry.pointee.fts_info)), let st = entry.pointee.fts_statp?.pointee, st.st_blocks > 0 else { continue }
            let all = UInt64(st.st_blocks) * 512, clone = cloned(entry.pointee.fts_accpath)
            let own = clone.map { min(all, $0.own) } ?? all
            if st.st_nlink > 1 { note(.file(st.st_ino), of: UInt32(st.st_nlink), own); continue }
            sum += own
            if let clone, clone.copies > 1 { note(.clone(clone.id), of: clone.copies, all - own) }
        }
        return shared.values.reduce(sum) { $0 + ($1.seen >= $1.of ? $1.bytes : 0) }
    }

    /// What of a file is its own alone, and its whole copies: their common number and how many there are. nil for a file that shares nothing, and where the volume keeps no clones.
    private static func cloned(_ file: UnsafePointer<CChar>?) -> (own: UInt64, id: UInt64, copies: UInt32)? {
        guard let file else { return nil }
        // The answer: its own length (4 bytes), then what was asked in the order of the bits, packed.
        func ask(_ what: Int32, _ size: Int) -> [UInt8]? {
            var list = attrlist(), answer = [UInt8](repeating: 0, count: size)
            list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            list.forkattr = attrgroup_t(what)
            return getattrlist(file, &list, &answer, size, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0 ? answer : nil
        }
        func number<T: FixedWidthInteger>(_ answer: [UInt8], at: Int, as: T.Type) -> T { answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: T.self) } }
        if let a = ask(ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_EXT_FLAGS | ATTR_CMNEXT_CLONE_REFCNT, 32) {
            // A file just written says nothing of its own yet: only one that may share its blocks is asked.
            guard number(a, at: 20, as: UInt64.self) & UInt64(EF_MAY_SHARE_BLOCKS) != 0 else { return nil }
            return (UInt64(max(0, number(a, at: 4, as: Int64.self))), number(a, at: 12, as: UInt64.self), number(a, at: 28, as: UInt32.self))
        }
        // A macOS that does not count copies.
        return ask(ATTR_CMNEXT_PRIVATESIZE, 12).map { (UInt64(max(0, number($0, at: 4, as: Int64.self))), 0, 0) }
    }

    static func isEngine(_ location: String, home: String) -> Bool {
        // Both sides in one form: `realPath` keeps the /private that this resolving takes off.
        let resolve = { (path: String) in (path as NSString).resolvingSymlinksInPath }
        return DiskRules.isEngineFolder(location, home: home, moved: OwnFolderList.movedPersonal(home: home).map(resolve),
                                        resolve: resolve, holds: { FileManager.default.fileExists(atPath: $0) })
    }

    static func isFolder(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    // MARK: remove an engine version

    /// Moves an engine version's folder to the Trash and takes it out of the Launcher's list. Asked again right before:
    /// the folder must still be a version the Launcher lists, nothing may run from it, and the Launcher must not run,
    /// since it writes its list back from memory. The list is written as it is before anything moves: one that cannot be written was found out after the folder had
    /// gone, named a dead engine for good, and the page said "not removed" of an engine in the Trash (the laptop's 8538782f, T237).
    static func removeEngine(_ item: DiskItem, home: String, actions: Actions) -> DiskProblem? {
        let file = DiskRules.launcherInstalled(home: home), list = URL(fileURLWithPath: file), location = item.target
        // Removed by hand since the scan: only the Launcher's list is left to put right (as Windows does; T242).
        let isThere = !BackgroundProbe.isGone(location)
        guard item.paths == [location], !isThere || isEngine(location, home: home),
              let data = FileManager.default.contents(atPath: file),
              let version = DiskRules.engineInstalls(launcherJSON: data).first(where: { $0.location == location })?.version,
              DiskRules.launcherInstalled(data, without: location) != nil else {
            return .outsideTheSafeFolders(location)
        }
        // A project made or copied since the scan, or one that cannot be read since, unless he was told that projects use it, or that nobody knows.
        if isThere {
            let now = engineUse(version, unrealProjects(home: home))
            let fact = now.users.isEmpty ? (now.isKnown ? item.use.fact : nil) : .projectsUseIt(now.users)
            if DiskUseRules.isUsedSince(item.use.fact, now: fact) { return .touchedSinceTheScan(location) }
        }
        // Asked only now: the look at every project took seconds, and a Launcher opened meanwhile would have named the engine again (T240).
        guard let processes = actions.processes() else { return .refused(.processesUnread) }
        if processes.contains(where: { $0.path.hasPrefix(location + "/") }) { return .refused(.appRunning("UnrealEditor")) }  // not words: the app's name
        if processes.contains(where: { $0.path.contains("/Epic Games Launcher.app/") }) {  // not words: the app bundle's file name
            return .refused(.appRunning("Epic Games Launcher"))  // not words: a product's name
        }
        // Read again: an engine added meanwhile would be gone from it.
        do { try (FileManager.default.contents(atPath: file) ?? data).write(to: list, options: .atomic) } catch { return .refused(Refusal(error)) }
        if isThere { do { try actions.moveToTrash(location) } catch { return .refused(Refusal(error)) } }
        // As the list stands by now: it takes seconds to move tens of GB.
        guard let without = DiskRules.launcherInstalled(FileManager.default.contents(atPath: file) ?? data, without: location) else { return nil }
        do { try without.write(to: list, options: .atomic) } catch { return .refused(Refusal(error)) }
        return nil
    }
}
