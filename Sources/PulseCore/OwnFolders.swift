import Foundation

/// Why a folder the owner picked is not added to Clean up disk's "Your folders" (T137), as facts; PulseText writes
/// the words.
public enum OwnFolderRefusal: Sendable, Equatable, CaseIterable {
    /// Not a plain absolute path.
    case notAFolder
    /// Outside the home folder and outside an external disk's folders: /System, /Applications, /Library, /usr...
    case systemPlace
    /// The home folder, a folder above it, or a whole disk.
    case tooWide
    /// ~/Library or inside it: macOS and the apps keep their data there; the other sections offer its caches.
    case library
    /// The Trash, keys and settings folders (~/.ssh, ~/.claude...).
    case privateSettings
    /// A project, a folder holding one, or a folder inside one.
    case project
    /// Desktop, Documents, Pictures, Music, Movies or Public as a whole, or inside a media library (Photos...).
    case personal
    /// A folder another section already offers, inside one, or holding one: its bytes would be counted twice.
    case alreadyOffered
    case alreadyAdded
}

/// T137 (owner 2026-12-15): folders the owner adds to Clean up disk himself. Each is offered whole, like a cache: its
/// children go to the Trash, the folder itself stays. This file decides which folders may be added and which paths
/// may go; it touches nothing. A scan never ticks one (`DiskUseRules.ticked`): Steinra cannot tell whether anything in
/// a folder of his is still wanted.
public enum OwnFolders {
    /// Home folders whose children are the owner's own life as a whole; a folder inside them may be added.
    public static let personalTops: Set<String> = ["Desktop", "Documents", "Pictures", "Music", "Movies", "Public"]
    /// Home folders holding keys, settings or the Trash (and Claude's own records).
    static let privateTops: Set<String> = [".Trash", ".ssh", ".gnupg", ".claude", ".config", ".aws", ".kube", ".docker", ".local"]
    /// Packages that are one library to their app: a folder inside one is the library's own.
    static let libraryPackages: Set<String> = ["photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "imovielibrary",
                                               "fcpbundle", "app"]

    /// Why `path` may not be added, or nil when it may. `real` is the path with its links resolved, checked by the same
    /// rules: /Volumes/Macintosh HD/Users is /Users. `holdsProject` answers from the disk: the folder, a folder above it
    /// or one of its children holds a project (a `.git`).
    /// `moved`: where the owner's Documents, Desktop and the like really are when a link in the home folder points elsewhere
    /// (`personalTops`, resolved): picked there, they are the same folders.
    /// `realHome`: the home folder with its links resolved, when it lies elsewhere (on an external disk).
    /// `offered`: what the page's other sections count and remove by their own rules besides the cache roots (`OwnFolderList.offeredElsewhere`). `resolve`: a listed folder's
    /// path with its links resolved, as `real` for this one: a link stood beside its own target, and both were counted (T242).
    public static func refusal(_ path: String, home: String, realHome: String? = nil, real: String, saved: [String], moved: [String] = [], offered: [String] = [],
                               resolve: (String) -> String = { $0 }, holdsProject: (String) -> Bool) -> OwnFolderRefusal? {
        // The disk itself (Finder's "Macintosh HD") comes from the folder picker as "/": too wide, not "no folder".
        guard isPlain(path) || path == "/", isPlain(real) || real == "/" else { return .notAFolder }
        if saved.contains(path) { return .alreadyAdded }
        if saved.contains(where: { s in [s, resolve(s)].contains { overlap(path, $0) || overlap(real, $0) } }) { return .alreadyOffered }
        for p in [path, real] {
            let home = [home, realHome ?? home].first { p == $0 || p.hasPrefix($0 + "/") || $0.hasPrefix(p + "/") } ?? home
            if let why = placeRefusal(p, home: home) { return why }
            if moved.contains(where: { p == $0 || $0.hasPrefix(p + "/") }) { return .personal }
            if offered.contains(where: { overlap(p, $0) }) { return .alreadyOffered }
        }
        return holdsProject(path) || holdsProject(real) ? .project : nil
    }

    /// The rules that read the path alone.
    static func placeRefusal(_ p: String, home: String) -> OwnFolderRefusal? {
        if p == "/" || p == home || home.hasPrefix(p + "/") { return .tooWide }
        guard p.hasPrefix(home + "/") else {
            // An external disk's folder; the disk itself is too wide. The boot disk's link resolves to / above. Asked after the home
            // folder, which may lie on such a disk itself: its Library was free to add then, and to empty (T206).
            guard p.hasPrefix("/Volumes/") else { return .systemPlace }
            return p.dropFirst("/Volumes/".count).split(separator: "/").count < 2 ? .tooWide : nil
        }
        let parts = p.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        guard let top = parts.first else { return .tooWide }
        if top == "Library" { return .library }
        if top == "Applications" { return .systemPlace }
        if privateTops.contains(top) { return .privateSettings }
        let projects = home + "/Desktop/Projects"
        if p == projects || p.hasPrefix(projects + "/") { return .project }
        if parts.count == 1, personalTops.contains(top) { return .personal }
        if parts.contains(where: { libraryPackages.contains(($0 as NSString).pathExtension.lowercased()) }) { return .personal }
        for root in DiskRules.roots(home: home) + DiskRules.devCacheRoots(home: home).map(\.path) + [DiskRules.gradleTemp(home: home)]
        where p == root || p.hasPrefix(root + "/") || root.hasPrefix(p + "/") {
            return .alreadyOffered
        }
        return nil
    }

    /// Only plain absolute paths: "a//b", "a/", "a/../b" could name another folder once something normalises them.
    static func isPlain(_ p: String) -> Bool {
        p.hasPrefix("/") && p.count > 1 && !p.contains("//") && !p.hasSuffix("/")
            && !p.split(separator: "/").contains(where: { $0 == ".." || $0 == "." })
    }

    /// The guard a child passes right before it is moved: it lies directly in a folder of the saved list (read again
    /// at that moment), and that folder still passes every rule of `refusal`.
    public static func isRemovable(_ child: String, saved: [String], home: String, moved: [String] = [], offered: [String] = [], resolve: (String) -> String,
                                   holdsProject: (String) -> Bool) -> Bool {
        let folder = (child as NSString).deletingLastPathComponent
        return isChild(child, of: folder) && !isOffered(child, offered, resolve: resolve)
            && mayBeEmptied(folder, saved: saved, home: home, moved: moved, resolve: resolve, holdsProject: holdsProject)
    }

    /// Whether a child is, holds or lies in a place another section removes from by its own rules, as named and where its folder leads. It alone stays: one model in it refused a
    /// whole Downloads, at every press (T242).
    public static func isOffered(_ child: String, _ offered: [String], resolve: (String) -> String) -> Bool {
        let folder = (child as NSString).deletingLastPathComponent
        return [child, resolve(folder) + child.dropFirst(folder.count)].contains { c in offered.contains { overlap(c, $0) } }
    }

    private static func overlap(_ a: String, _ b: String) -> Bool { a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/") }

    /// Only a whole child of the folder goes.
    public static func isChild(_ child: String, of folder: String) -> Bool {
        isPlain(child) && (child as NSString).deletingLastPathComponent == folder && child.count > folder.count + 1
    }

    /// Whether a folder's children may go now: asked once for the folder. Asked for each child, the look for a project in it listed a Downloads of 2,000 entries 2,000 times (T242).
    public static func mayBeEmptied(_ folder: String, saved: [String], home: String, moved: [String] = [], resolve: (String) -> String, holdsProject: (String) -> Bool) -> Bool {
        saved.contains(folder) && refusal(folder, home: home, realHome: resolve(home), real: resolve(folder), saved: [], moved: moved, holdsProject: holdsProject) == nil
    }

    /// The saved list after `path` is added (in the order added), or why it is not.
    public static func adding(_ path: String, to saved: [String], home: String, realHome: String? = nil, real: String, moved: [String] = [], offered: [String] = [],
                              resolve: (String) -> String = { $0 }, holdsProject: (String) -> Bool) -> Result<[String], RefusedFolder> {
        if let why = refusal(path, home: home, realHome: realHome, real: real, saved: saved, moved: moved, offered: offered, resolve: resolve, holdsProject: holdsProject) {
            return .failure(RefusedFolder(path: path, why: why))
        }
        return .success(saved + [path])
    }

    public struct RefusedFolder: Error, Sendable, Equatable {
        public var path: String
        public var why: OwnFolderRefusal
        public init(path: String, why: OwnFolderRefusal) { self.path = path; self.why = why }
    }
}
