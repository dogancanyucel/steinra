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
    static let personalTops: Set<String> = ["Desktop", "Documents", "Pictures", "Music", "Movies", "Public"]
    /// Home folders holding keys, settings or the Trash (and Claude's own records).
    static let privateTops: Set<String> = [".Trash", ".ssh", ".gnupg", ".claude", ".config", ".aws", ".kube", ".docker", ".local"]
    /// Packages that are one library to their app: a folder inside one is the library's own.
    static let libraryPackages: Set<String> = ["photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "imovielibrary",
                                               "fcpbundle", "app"]

    /// Why `path` may not be added, or nil when it may. `real` is the path with its links resolved, checked by the same
    /// rules: /Volumes/Macintosh HD/Users is /Users. `holdsProject` answers from the disk: the folder, a folder above it
    /// or one of its children holds a project (a `.git`).
    public static func refusal(_ path: String, home: String, real: String, saved: [String],
                               holdsProject: (String) -> Bool) -> OwnFolderRefusal? {
        // The disk itself (Finder's "Macintosh HD") comes from the folder picker as "/": too wide, not "no folder".
        guard isPlain(path) || path == "/", isPlain(real) || real == "/" else { return .notAFolder }
        if saved.contains(path) { return .alreadyAdded }
        for p in [path, real] {
            if let why = placeRefusal(p, home: home) { return why }
        }
        return holdsProject(path) || holdsProject(real) ? .project : nil
    }

    /// The rules that read the path alone.
    static func placeRefusal(_ p: String, home: String) -> OwnFolderRefusal? {
        if p == "/" || p == home || home.hasPrefix(p + "/") { return .tooWide }
        if p.hasPrefix("/Volumes/") {
            // An external disk's folder; the disk itself is too wide. The boot disk's link resolves to / above.
            return p.dropFirst("/Volumes/".count).split(separator: "/").count < 2 ? .tooWide : nil
        }
        guard p.hasPrefix(home + "/") else { return .systemPlace }
        let parts = p.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        guard let top = parts.first else { return .tooWide }
        if top == "Library" { return .library }
        if top == "Applications" { return .systemPlace }
        if privateTops.contains(top) { return .privateSettings }
        let projects = home + "/Desktop/Projects"
        if p == projects || p.hasPrefix(projects + "/") { return .project }
        if parts.count == 1, personalTops.contains(top) { return .personal }
        if parts.contains(where: { libraryPackages.contains(($0 as NSString).pathExtension.lowercased()) }) { return .personal }
        for root in DiskRules.roots(home: home) + DiskRules.devCacheRoots(home: home).map(\.path)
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
    public static func isRemovable(_ child: String, saved: [String], home: String, resolve: (String) -> String,
                                   holdsProject: (String) -> Bool) -> Bool {
        guard isPlain(child) else { return false }
        let folder = (child as NSString).deletingLastPathComponent
        guard saved.contains(folder), child.count > folder.count + 1 else { return false }
        return refusal(folder, home: home, real: resolve(folder), saved: [], holdsProject: holdsProject) == nil
    }

    /// The saved list after `path` is added (in the order added), or why it is not.
    public static func adding(_ path: String, to saved: [String], home: String, real: String,
                              holdsProject: (String) -> Bool) -> Result<[String], RefusedFolder> {
        if let why = refusal(path, home: home, real: real, saved: saved, holdsProject: holdsProject) {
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
