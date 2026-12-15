import Foundation
import PulseCore

/// T137: the folders the owner added to Clean up disk, kept in the app's settings in the order added. Every add passes
/// `OwnFolders.refusal`; every removal is checked again against the list as it is at that moment.
public enum OwnFolderList {
    static let key = "diskOwnFolders"

    public static func load(_ defaults: UserDefaults = .standard) -> [String] { defaults.stringArray(forKey: key) ?? [] }

    /// Adds `path` unless a rule refuses it; the refusal says why.
    public static func add(_ path: String, home: String = NSHomeDirectory(),
                           defaults: UserDefaults = .standard) -> OwnFolders.RefusedFolder? {
        switch OwnFolders.adding(path, to: load(defaults), home: home, real: DiskProbe.realPath(path), holdsProject: holdsProject) {
        case .success(let list): defaults.set(list, forKey: key); return nil
        case .failure(let refused): return refused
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
                            ticked: false, use: DiskUse(newestChange(folder, depth: 2).map(DiskUseFact.used), now: now))
        }
        return DiskGroup(category: .ownFolders, items: items, note: unread ? .folderUnread : nil)
    }
}
