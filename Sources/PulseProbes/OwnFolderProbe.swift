import Foundation
import PulseCore

/// T137: the folders the owner added to Clean up disk, kept in the app's settings in the order added. Every add passes
/// `OwnFolders.refusal`; every removal is checked again against the list as it is at that moment.
public enum OwnFolderList {
    static let key = "diskOwnFolders"

    public static func load(_ defaults: UserDefaults = .standard) -> [String] { defaults.stringArray(forKey: key) ?? [] }

    /// Adds `path` unless a rule refuses it; the refusal says why.
    /// - offered: `offeredElsewhere`, read once for a press.
    public static func add(_ path: String, home: String = NSHomeDirectory(), offered: [String],
                           defaults: UserDefaults = .standard) -> OwnFolders.RefusedFolder? {
        switch OwnFolders.adding(path, to: load(defaults), home: home, realHome: DiskProbe.realPath(home), real: DiskProbe.realPath(path), moved: movedPersonal(home: home),
                                 offered: offered, resolve: DiskProbe.realPath, holdsProject: holdsProject) {
        case .success(let list): defaults.set(list, forKey: key); return nil
        case .failure(let refused): return refused
        }
    }

    /// Every folder another section of the page counts and removes by its own rules, besides the cache roots (`DiskRules.roots`), as named and by where its links lead: the
    /// model stores he moved, the emulators and the engine versions the Launcher installed. In Your folders or among the old files they were counted twice, and a tick there took
    /// a model's weights past the question whether it is loaded, an emulator's disk past the one whether it runs (the laptop's T223, B2 and B3; T242). Of LM Studio's folder only
    /// the models in it: it may be a folder of his where other things lie too. Of Ollama's only the two it keeps models in, while they hold something: its
    /// kept logs name stores long given up, and one of those kept Downloads off the list.
    /// It reads Ollama's logs, which may be gigabytes: never on the window's thread, and once for a press.
    public static func offeredElsewhere(home: String = NSHomeDirectory(), stores: AIModels.Stores? = nil) -> [String] {
        let stores = stores ?? AIModelProbe.stores(home: home)
        let models = AIModelProbe.models(home: home, stores: stores).models.filter { $0.app == .lmStudio }.flatMap(\.paths)
        let ollama = stores.ollama.flatMap { [$0 + "/blobs", $0 + "/manifests"] }.filter { DiskProbe.children($0) != [] }
        let engines = (FileManager.default.contents(atPath: DiskRules.launcherInstalled(home: home)).map { DiskRules.engineInstalls(launcherJSON: $0) } ?? [])
            .map(\.location).filter { DiskProbe.isEngine($0, home: home) }
        return Set((ollama + models + [DiskRules.androidAVDs(home: home)] + engines).flatMap { places($0, home: home) }).sorted()
    }

    /// A place as named, where its links lead, and that as the walks write it, under a home folder that is a link itself. By its name alone an emulator, or a folder of his, that a
    /// link names was no one's: its disk image stood among the old files, and it went while it ran (T244).
    static func places(_ path: String, home: String) -> [String] {
        let real = DiskProbe.realPath(path), realHome = DiskProbe.realPath(home)
        return [path, real] + (real.hasPrefix(realHome + "/") ? [home + real.dropFirst(realHome.count)] : [])
    }

    /// His own folders by all their places: a file in one is counted by its row, whichever way he named the folder.
    public static func ownPlaces(home: String = NSHomeDirectory(), _ defaults: UserDefaults = .standard) -> [String] { load(defaults).flatMap { places($0, home: home) } }

    /// Where Documents, Desktop and the like really are when the owner moved one off the home folder and left a link.
    static func movedPersonal(home: String) -> [String] {
        OwnFolders.personalTops.map { home + "/" + $0 }.compactMap { top in
            guard FileManager.default.fileExists(atPath: top) else { return nil }
            let real = DiskProbe.realPath(top)
            return real == DiskProbe.realPath(home) + "/" + (top as NSString).lastPathComponent ? nil : real
        }
    }

    /// Takes `path` off the list; nothing on the disk changes.
    public static func remove(_ path: String, defaults: UserDefaults = .standard) {
        defaults.set(load(defaults).filter { $0 != path }, forKey: key)
    }

    /// Whether `folder` is a project, lies inside one or holds one: a `.git` in it, in a folder above it below the home
    /// folder (a home folder kept in git would make every folder a project), or in one of its children.
    public static func holdsProject(_ folder: String) -> Bool {
        let fm = FileManager.default, home = NSHomeDirectory()
        var p = folder
        while p.count > 1, p != home {
            if fm.fileExists(atPath: p + "/.git") { return true }
            p = (p as NSString).deletingLastPathComponent
        }
        return (DiskProbe.children(folder) ?? []).contains { fm.fileExists(atPath: $0 + "/.git") }
    }
}

extension DiskProbe {
    /// One row per added folder, kept even when it is empty or gone, so it can always be taken off the list. Its
    /// children are what goes; it is dated by the newest change in it, and never ticked by a scan.
    static func ownFolders(_ folders: [String], now: Date) -> DiskGroup {
        var unread = false
        let items = folders.map { folder -> DiskItem in
            let kids = children(folder)
            if kids == nil { unread = true }
            return DiskItem(category: .ownFolders, target: folder, label: .plain((folder as NSString).abbreviatingWithTildeInPath),
                            paths: kids ?? [], bytes: kids.map { $0.reduce(0) { $0 + Uninstaller.size(of: $1) } },
                            ticked: false, use: DiskUse(newestChange(folder, depth: 2, now: now).map(DiskUseFact.used), now: now))
        }
        return DiskGroup(category: .ownFolders, items: items, note: unread ? .folderUnread : nil)
    }
}
