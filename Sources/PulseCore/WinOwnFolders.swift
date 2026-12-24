import Foundation

/// T178 (the Mac's T137, owner 2026-12-15: add the folder he wants): folders the owner adds to Clean up disk on Windows
/// himself. Each is offered whole, like a cache: its children go to the Recycle Bin, the folder itself stays. This file
/// decides which folders may be added and which paths may go; it touches nothing. A scan never ticks one
/// (`WinDiskCategory.tickedByDefault`): Steinra cannot tell whether anything in a folder of his is still wanted. The
/// refusals are the Mac's `OwnFolderRefusal`, read from Windows' places; Windows compares paths without case.
public enum WinOwnFolders {
    /// The places the rules read, each without a trailing backslash.
    public struct Places: Sendable, Equatable {
        /// `%USERPROFILE%`.
        public var home: String
        /// `%SystemDrive%` as `C:`: outside the home folder, this drive is Windows' and the programs'.
        public var systemDrive: String
        /// Every folder another section reads (`WinDiskRules.roots`, an engine version's folder): its bytes would be
        /// counted twice.
        public var offered: [String]
        /// The owner's own folders where Windows really keeps them (`WinPlaces.personal`, T202).
        public var personal: [String] = []
        /// His Desktop, whose `Projects` holds his work.
        public var desktop: String
        public init(home: String, systemDrive: String, offered: [String], personal: [String] = [], desktop: String? = nil) {
            self.personal = personal
            self.desktop = desktop ?? home + "\\Desktop"  // not words: a folder name
            self.home = home; self.systemDrive = systemDrive; self.offered = offered
        }
    }

    /// Home folders whose children are the owner's own life as a whole; a folder inside them may be added. OneDrive's
    /// folder is named "OneDrive" or "OneDrive - <organisation>".
    static let personalTops: Set<String> = ["desktop", "documents", "pictures", "music", "videos", "saved games"]  // not words: folder names
    /// Home folders holding keys and settings (and Claude's own records).
    static let privateTops: Set<String> = [".ssh", ".gnupg", ".claude", ".config", ".aws", ".kube", ".docker", ".local"]
    /// A drive's own top folders: Windows' and the programs'. On any drive: an old Windows or a program installed to D:.
    static let driveSystemTops: Set<String> = [
        "windows", "windows.old", "program files", "program files (x86)", "programdata",  // not words: folder names
        "users", "system volume information", "recovery", "perflogs", "$winreagent",  // not words: folder names
    ]

    /// Why `path` may not be added, or nil when it may. `real` is the path as Windows reaches it after links and
    /// junctions, checked by the same rules. `holdsProject` answers from the disk: the folder, a folder above it or one
    /// of its children holds a project (a `.git`). - reach: where Windows reaches through a saved folder, as `real` for this one.
    public static func refusal(_ path: String, real: String, places: Places, saved: [String], reach: (String) -> String? = { _ in nil },
                               holdsProject: (String) -> Bool) -> OwnFolderRefusal? {
        // A whole drive comes from the folder picker as "D:\": too wide, not "no folder".
        guard isFolderPath(path), isFolderPath(real) else { return .notAFolder }
        if saved.contains(where: { same($0, path) }) { return .alreadyAdded }
        // One inside another: its files stood in both rows, and were counted twice (T211, the Mac's T206); by where Windows reaches too, or a junction stood
        // beside its own target (T223, B15).
        let there = saved.flatMap { [$0, reach($0) ?? $0] }
        if there.contains(where: { s in [path, real].contains { same($0, s) || inside($0, s) || inside(s, $0) } }) { return .alreadyOffered }
        for p in [path, real] {
            if let why = placeRefusal(p, places: places) { return why }
        }
        return holdsProject(path) || holdsProject(real) ? .project : nil
    }

    /// The rules that read the path alone.
    static func placeRefusal(_ p: String, places: Places) -> OwnFolderRefusal? {
        if isDrive(p) || same(p, places.home) || inside(places.home, p) { return .tooWide }
        // T202 (G2-3): Documents moved by OneDrive's backup (`home\OneDrive\Documents`) or to another drive is still
        // Documents: emptying it recycled every file in it, and OneDrive carried that to every device.
        for folder in places.personal where same(p, folder) || inside(folder, p) { return .personal }
        let projects = places.desktop + "\\Projects"  // not words: a folder name
        if same(p, projects) || inside(p, projects) { return .project }
        let parts = p.split(separator: "\\").map { $0.lowercased() }
        if inside(p, places.home) {
            let mine = String(p.dropFirst(places.home.count + 1)).split(separator: "\\").map { $0.lowercased() }
            guard let top = mine.first else { return .tooWide }
            if top == "appdata" { return .library }
            if privateTops.contains(top) { return .privateSettings }
            if mine.count == 1, personalTops.contains(top) || top == "onedrive" || top.hasPrefix("onedrive - ") { return .personal }
        } else {
            // Outside the home folder: Windows' own drive is Windows' and the programs'; another drive's folders are the
            // owner's, except that drive's own system folders and its Recycle Bin.
            if parts[0] == places.systemDrive.lowercased() { return .systemPlace }
            if parts.count > 1, parts[1] == "$recycle.bin" { return .privateSettings }
            if parts.count > 1, driveSystemTops.contains(parts[1]) { return .systemPlace }
        }
        return places.offered.contains { meet(p, $0) } ? .alreadyOffered : nil
    }

    /// Whether one of the two is the other or lies in it.
    public static func meet(_ a: String, _ b: String) -> Bool { same(a, b) || inside(a, b) || inside(b, a) }

    /// A plain drive path (`WinDiskRules.isPlainPath`) or a whole drive.
    static func isFolderPath(_ p: String) -> Bool { WinDiskRules.isPlainPath(p) || isDrive(p) }

    /// `D:` or `D:\`.
    public static func isDrive(_ p: String) -> Bool {
        let u = Array(p.unicodeScalars)
        guard u.count == 2 || (u.count == 3 && u[2] == "\\") else { return false }
        return u[0].isASCII && u[0].properties.isAlphabetic && u[1] == ":"
    }

    static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    /// Whether `path` lies strictly inside `folder`.
    static func inside(_ path: String, _ folder: String) -> Bool {
        let f = folder.hasSuffix("\\") ? folder : folder + "\\"
        return path.count > f.count && path.prefix(f.count).lowercased() == f.lowercased()
    }

    /// The guard a child passes right before it moves: it lies directly in a folder of the saved list (read again at
    /// that moment), Windows reaches it inside that folder (a junction in it pointing at Documents is refused), and the
    /// folder still passes every rule of `refusal`. `resolve` is Windows' final path, nil when it cannot be opened.
    /// Of a folder in which another section's place came to lie since it was added, the child that is, holds or lies in that place stays and the rest may go: an old
    /// store's name kept all of it (T251, the Mac's T242). A folder that itself lies in such a place keeps everything, for each child does too.
    public static func isRemovable(_ child: String, saved: [String], places: Places, resolve: (String) -> String?,
                                   holdsProject: (String) -> Bool) -> Bool {
        guard WinDiskRules.isPlainPath(child), let cut = child.lastIndex(of: "\\") else { return false }
        let parent = String(child[..<cut])
        guard let folder = saved.first(where: { same($0, parent) }), let realFolder = resolve(folder), let realChild = resolve(child), inside(realChild, realFolder) else { return false }
        var around = places
        around.offered = []
        return refusal(folder, real: realFolder, places: around, saved: [], holdsProject: holdsProject) == nil
            && !places.offered.contains { meet(child, $0) || meet(realChild, $0) }
    }

    /// The saved list after `path` is added (in the order added), or why it is not.
    public static func adding(_ path: String, to saved: [String], real: String, places: Places,
                              holdsProject: (String) -> Bool) -> Result<[String], OwnFolders.RefusedFolder> {
        if let why = refusal(path, real: real, places: places, saved: saved, holdsProject: holdsProject) {
            return .failure(OwnFolders.RefusedFolder(path: path, why: why))
        }
        return .success(saved + [path])
    }
}
