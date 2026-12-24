import Foundation
import PulseCore
import WinSDK

/// T178 (the Mac's T137): Clean up disk's Your folders on Windows - the rows of the folders the owner added, the facts
/// `WinOwnFolders` reads from the disk, and the move of their children. Nothing here decides what may be added or may
/// go: `WinOwnFolders` does. The list itself is the app's setting (PulseWin keeps it); it is handed in here and read
/// again right before anything moves.
extension DiskFolders {
    /// Every folder another section of the page counts and removes by its own rules: the cache roots, the model stores he moved included, the emulators and the
    /// engine versions the Launcher installed. In Your folders or under the large files they were counted twice, and a tick there took a model's weights past the
    /// question whether it is loaded, an emulator's disk past the one whether it runs (T223, B2 and B3).
    public static func offeredElsewhere(_ places: Places) -> [String] {
        let stores = AIModelFolders.stores(places, ollamaLog: AIModelFolders.ollamaLogs(local: places.local))
        // Of LM Studio's folder only the models in it: it may be a folder of his where other things lie too, and those stood on no page (T223).
        var others = stores
        others.lmStudio = []
        // Of a store he moved only while it holds something: Ollama's kept logs name stores long given up, and one of those kept his Downloads off the list (T251).
        others.ollama.removeAll { store in stores.isMoved(store, home: places.home) && !["blobs", "manifests"].contains { mayHoldSomething(store + "\\" + $0) } }
        // A folder of LM Studio's that cannot be listed may be full of models (T254).
        let models = AIModelFolders.models(places, stores: stores)
        var offered = WinDiskRules.roots(local: places.local, home: places.home, programData: places.programData, aiStores: others).map(\.path)
            + models.models.flatMap(\.paths) + models.closed + [WinDiskRules.androidAVDs(home: places.home)]
        if let programData = places.programData,
           let data = FileManager.default.contents(atPath: WinDiskRules.launcherInstalled(programData: programData)) {
            offered += WinDiskRules.engineInstalls(launcherJSON: data, home: places.home).map(\.location)
        }
        return everyName(of: offered, home: places.home)
    }

    /// What stands in no list of large files: every other section's folders, and the emulators he moved, which have no row of their own. One without its disk image does
    /// not start (T251, the Mac's T244).
    public static func keptOffLargeFiles(_ places: Places) -> [String] { offeredElsewhere(places) + emulatorFolders(places).all.flatMap(\.places) }

    /// Whether an emulator may lie where nobody can say: a place of theirs, or an `.ini`, could not be read (T254).
    public static func mayMissAnEmulator(_ places: Places) -> Bool { !emulatorFolders(places).isWhole }

    /// Each place by all its names: as it was given, where its links lead, and that as a walk writes it under a user folder that is a link itself. By the one name alone the
    /// folder a model store really lies in could be added to Your folders, and went past the question whether the model is loaded (T251, the Mac's T244).
    static func everyName(of paths: [String], home: String) -> [String] {
        let realHome = finalPath(home).flatMap { $0.lowercased() == home.lowercased() ? nil : $0 }
        return paths.flatMap { path -> [String] in
            // Never asked of another computer: a server that is away holds the reader up for 21 seconds (T254).
            guard !WinDiskRules.isOutOfReach(path, exists: exists), let real = finalPath(path) else { return [path] }
            let below = realHome.flatMap { WinUninstallRules.within(real, $0) ? [home + real.dropFirst($0.count)] : nil } ?? []
            return [path] + (real.lowercased() == path.lowercased() ? [] : [real]) + below
        }
    }

    /// Whether a folder holds something, or nobody can say.
    static func mayHoldSomething(_ folder: String) -> Bool { children(of: folder).map { !$0.isEmpty } ?? (StartupItems.look(folder) != false) }

    /// The places the rules read: the user folder, Windows' drive and every folder another section reads.
    /// It reads Ollama's logs, which may be gigabytes: once for a press, never on the window's thread (T223).
    public static func ownFolderPlaces(_ places: Places) -> WinOwnFolders.Places {
        let drive = environmentValue("SystemDrive").flatMap { $0.count >= 2 ? String($0.prefix(2)) : nil }
            ?? String(places.home.prefix(2))
        return WinOwnFolders.Places(home: places.home, systemDrive: drive, offered: offeredElsewhere(places), personal: InstalledApps.personalFolders(downloads: false),
                                    desktop: places.folders.desktop)
    }

    /// Why `path` may not be added, or nil when it may: every rule, on the path and on where Windows reaches through it.
    public static func ownFolderRefusal(_ path: String, saved: [String], _ places: Places, rules: WinOwnFolders.Places? = nil) -> OwnFolderRefusal? {
        let real = WinOwnFolders.isDrive(path) ? path : finalPath(path) ?? ""
        guard !real.isEmpty else { return .notAFolder }
        guard WinOwnFolders.isDrive(path) || isFolderPath(path) else { return .notAFolder }
        return WinOwnFolders.refusal(path, real: real, places: rules ?? ownFolderPlaces(places), saved: saved, reach: finalPath,
                                     holdsProject: { holdsProject($0, home: places.home) })
    }

    /// Whether `folder` is a project, lies inside one or holds one: a `.git` in it, in a folder above it (up to the user
    /// folder, or the drive on another drive: a user folder kept in git would make every folder a project), or in one of
    /// its children.
    static func holdsProject(_ folder: String, home: String) -> Bool {
        var p = folder
        while p.count > 3, p.lowercased() != home.lowercased() {
            if exists(p + "\\.git") { return true }
            guard let cut = p.lastIndex(of: "\\") else { break }
            p = String(p[..<cut])
        }
        return (children(of: folder) ?? []).contains { $0.isFolder && exists($0.path + "\\.git") }
    }

    /// One row per added folder, kept even when it is empty or gone, so it can always be taken off the list. Its
    /// children are what goes; it is dated by the newest change in it, and never ticked by a scan.
    static func ownFolders(_ folders: [String], _ places: Places, now: Date) -> WinDiskGroup {
        var unread = false
        let items = folders.map { folder -> WinDiskItem in
            let kids = children(of: folder)
            if kids == nil { unread = true }
            var walk = Walk()
            for child in kids ?? [] {
                let w = measure(child.path, isFolder: child.isFolder)
                walk.bytes += w.bytes
                walk.unread = walk.unread || w.unread
                if let changed = w.newest, walk.newest.map({ changed > $0 }) ?? true { walk.newest = changed }
            }
            let last = WinDiskRules.lastChange(walk.newest, unread: walk.unread, now: now)
            return WinDiskItem(category: .ownFolders, label: .plain(shown(folder, places)), paths: (kids ?? []).map(\.path),
                               bytes: kids == nil || walk.unread ? nil : walk.bytes, ticked: false,
                               use: DiskUse(last.map(DiskUseFact.used), now: now), folder: folder)
        }
        return WinDiskGroup(category: .ownFolders, items: items, note: unread ? .folderUnread : nil)
    }

    /// Moves one added folder's children to the Recycle Bin, each passing `WinOwnFolders.isRemovable` against the list
    /// as it is now (`saved`, read again by the caller right before), never the cache roots' guard. An emulator he moved has no row of its own and goes with
    /// the folder it lies in, but not while it runs or while nobody can say whether it does (T251, the Mac's T244).
    /// - Returns: what stayed and why, and how many went.
    static func moveOwnFolder(_ item: WinDiskItem, saved: [String], _ places: Places, processes: () -> [AIModels.RunningCommand]? = emulatorProcesses,
                              recycle: (String) -> Refusal? = DiskFolders.recycle) -> (problems: [DiskProblem], went: Int) {
        // A folder out of reach, its drive taken out, or one the scan could not list, is no empty one: its 80 GB were said to be in the bin (T223, B6).
        if let folder = item.folder, isGone(folder) { return ([.refused(.gone)], 0) }
        if item.paths.isEmpty, item.bytes == nil { return ([.refused(.notPermitted)], 0) }
        let rules = ownFolderPlaces(places), emulators = emulatorFolders(places)
        // The folder's project check reads all its children: once per folder, not once per child (a Downloads of
        // 2,000 entries would read it 2,000 times).
        var projects: [String: Bool] = [:]
        let holds = { (p: String) -> Bool in
            if let known = projects[p.lowercased()] { return known }
            let found = holdsProject(p, home: places.home)
            projects[p.lowercased()] = found
            return found
        }
        var problems: [DiskProblem] = [], went = 0, stayed: [(names: [String], why: DiskProblem)] = []
        func names(_ path: String) -> [String] { [path, finalPath(path) ?? path] }
        // An emulator's `.ini` goes after its folder, whatever the two are called, and only once that is gone.
        let last = emulators.all.isEmpty ? [] : Set(item.paths.filter { path in let names = names(path); return emulators.all.contains { !$0.leftBehind(by: names).isEmpty } })
        for path in item.paths.filter({ !last.contains($0) }) + item.paths.filter(last.contains) {
            if isGone(path) { continue }
            let names = names(path)
            func stays(_ why: DiskProblem) { problems.append(why); stayed.append((names, why)) }
            guard WinOwnFolders.isRemovable(path, saved: saved, places: rules, resolve: finalPath, holdsProject: holds) else {
                stays(.outsideTheSafeFolders(path)); continue
            }
            let left = emulators.all.lazy.map { $0.leftBehind(by: names) }.first { !$0.isEmpty }
            if let left {
                // For the reason its folder has just stayed for; one that is in no part of this row stays by the rule alone.
                stays(stayed.first { $0.names.contains { name in left.contains { WinOwnFolders.meet(name, $0) } } }?.why ?? .refused(.unsafeLabel)); continue
            }
            let inIt = emulators.all.filter { $0.places.contains { place in names.contains { WinOwnFolders.meet($0, place) } } }
            if !inIt.isEmpty || !emulators.isWhole {
                let pieces = everything(of: path)
                // Where not every emulator could be read, any that runs may be the one in this folder (T254).
                let mayBeAny = !emulators.isWhole && pieces?.contains { $0.lowercased().hasSuffix(".avd") } ?? true
                if !inIt.isEmpty || mayBeAny {
                    guard let pieces else { stays(.refused(.notPermitted)); continue }
                    guard let running = processes() else { stays(.refused(.processesUnread)); continue }
                    if running.contains(where: { p in p.args.isEmpty || mayBeAny && WinDiskRules.runsAnEmulator(args: p.args) || inIt.contains { WinDiskRules.runsEmulator($0.id, args: p.args) } }) {
                        stays(.refused(.appRunning("Android Emulator"))); continue  // not words: the tool's name
                    }
                    if let held = held(pieces) { stays(.refused(held)); continue }
                }
            }
            if let refusal = recycle(path) { stays(.refused(refusal)) } else { went += 1 }
        }
        return (problems, went)
    }
}
