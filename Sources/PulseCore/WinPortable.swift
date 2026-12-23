import Foundation

/// Portable programs in Uninstall apps on Windows (T85, owner 2026-12-05, DECISIONS "T85"): a program that was never
/// installed - unzipped into a folder and run from there, as G-Helper is - has no Uninstall entry, so Settings never
/// lists it. Steinra finds its folder two ways: something starts a program in it (a running process, a startup entry, a
/// scheduled task), or it sits right below the home folder, Downloads, Desktop, Documents or a fixed drive's root with a
/// program file at its top (owner's choice: G-Helper's folder in the home folder was started by nothing). A folder an
/// installed program owns, Windows' own and Steinra's never count. The page lists them in their own section after the
/// Store apps; Uninstall… goes straight to the leftovers, since there is no uninstaller to run.
public enum WinPortableRules {
    /// Folders right below the home folder that are Windows' or a profile's own, never a program's (case ignored).
    static let homeOwn: Set<String> = [
        "appdata", "desktop", "documents", "downloads", "music", "pictures", "videos", "onedrive", "contacts",  // not words: folder names
        "favorites", "links", "saved games", "searches", "3d objects", "application data", "cookies", "local settings",  // not words: folder names
        "my documents", "nethood", "printhood", "recent", "sendto", "start menu", "templates", "source", "repos",  // not words: folder names
        "ansel", "intelgraphicsprofiles", "creative cloud files",  // not words: folder names
    ]

    /// Folders right below a drive's root that are Windows' own or hold other programs, never one program's.
    static let rootOwn: Set<String> = [
        "windows", "program files", "program files (x86)", "programdata", "users", "recovery", "perflogs",  // not words: folder names
        "system volume information", "$recycle.bin", "$windows.~bt", "$windows.~ws", "$winreagent", "msocache",  // not words: folder names
        "intel", "amd", "nvidia", "config.msi", "onedrivetemp", "boot", "efi", "documents and settings", "inetpub",  // not words: folder names
        "drivers", "xboxgames", "steamlibrary", "epic games", "games", "esd", "swsetup", "windows.old",  // not words: folder names
    ]

    /// The places whose direct subfolders are looked at: the home folder, then its Downloads, Desktop and Documents as
    /// Windows names them (they may live in OneDrive), then each fixed drive's root (`C:\`), each once.
    public static func bases(home: String, known: [String], drives: [String]) -> [String] {
        var out: [String] = []
        for b in [home] + known + drives where !out.contains(where: { $0.lowercased() == b.lowercased() }) { out.append(b) }
        return out
    }

    /// Whether `folder`, a direct subfolder of one of `bases`, may be a portable program's: a plain path, no dot or
    /// `$` name, not a folder of the profile's or the drive's own, not one T51 or T96 protects, not Steinra's, and never
    /// a base itself (Downloads is the home folder's subfolder and a base of its own).
    public static func mayBeProgramFolder(_ folder: String, below base: String, bases: [String], places p: WinPlaces) -> Bool {
        guard WinDiskRules.isPlainPath(folder), let rest = WinDiskRules.relative(folder, to: base.hasSuffix("\\") ? String(base.dropLast()) : base),
              !rest.isEmpty, !rest.contains("\\"), !rest.hasPrefix("."), !rest.hasPrefix("$") else { return false }
        let name = rest.lowercased()
        if bases.contains(where: { $0.lowercased() == folder.lowercased() }) { return false }
        let isRoot = base.count <= 3
        if (isRoot ? rootOwn : homeOwn).contains(name) { return false }
        // His own folders where they lie now, and OneDrive's: Pictures moved to `D:\Photos` with one .exe in it was listed as that program (T223).
        if name == "onedrive" || name.hasPrefix("onedrive - ") || p.personal.contains(where: { WinUninstallRules.isInside($0, folder) }) { return false }
        if WinUninstallRules.within(folder, p.windows) || WinUninstallRules.isInside(p.ownFolder, folder) { return false }
        return !WinUninstallRules.protectedFolders(p).contains { $0.lowercased() == folder.lowercased() || WinUninstallRules.within($0, folder) }
    }

    /// The folder a started program file belongs to: the top folder below the deepest base or program place (T96's six)
    /// that holds it - `C:\Users\me\GHelper\GHelper.exe` -> `C:\Users\me\GHelper`. nil for a file right inside a base,
    /// in Windows' folder, Steinra's, or a folder neither rule may offer.
    public static func programFolder(of program: String, bases: [String], places p: WinPlaces) -> String? {
        guard WinDiskRules.isPlainPath(program), !WinUninstallRules.within(program, p.windows),
              !WinUninstallRules.within(program, p.ownFolder) else { return nil }
        let roots = WinGoneRules.roots(p)
        let all = (bases.map { $0.hasSuffix("\\") ? String($0.dropLast()) : $0 } + roots).sorted { $0.count > $1.count }
        for base in all {
            guard let rest = WinDiskRules.relative(program, to: base), let first = rest.split(separator: "\\").first,
                  rest.contains("\\") else { continue }
            let folder = base + "\\" + first
            if roots.contains(where: { $0.lowercased() == base.lowercased() }) {
                return WinGoneRules.mayOffer(folder, places: p) ? folder : nil
            }
            return mayBeProgramFolder(folder, below: base, bases: bases, places: p) ? folder : nil
        }
        return nil
    }

    /// Whether an installed program surely owns the folder (lives in it, below it, or goes by its name): such a folder
    /// is that program's, not a portable one. A maker's or a word's match does not count - a portable tool may share a
    /// word with an installed program.
    public static func isOwned(_ folder: String, owners: WinGoneOwners) -> Bool {
        WinGoneRules.owner(folder, owners: owners)?.sure == true
            || owners.folders.contains { WinUninstallRules.isInside($0, folder) || WinUninstallRules.isInside(folder, $0) }
    }

    /// The program file the folder is named for: the one whose name matches the folder's, else one something starts,
    /// else the first by name; nil when the folder holds none at its top.
    public static func mainProgram(folder: String, programs: [String], started: [String]) -> String? {
        let leaf = WinGoneRules.normalized(folder.split(separator: "\\").last.map(String.init) ?? "")
        let sorted = programs.sorted { $0.lowercased() < $1.lowercased() }
        if let named = sorted.first(where: { WinGoneRules.normalized(stem($0)) == leaf }) { return named }
        if let run = started.first(where: { s in sorted.contains { $0.lowercased() == s.lowercased() } }) { return run }
        return sorted.first ?? started.first
    }

    /// The name the list shows: the program's own description from its version resource, else its product name, else
    /// the folder's name (`GHelper` for G-Helper, whose resource says "G-Helper").
    public static func displayName(description: String?, product: String?, folder: String) -> String {
        for n in [description, product] {
            if let t = n?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        }
        return folder.split(separator: "\\").last.map(String.init) ?? folder
    }

    /// The list's entry for a portable program: its folder is its key and its install folder, so T51's pieces, T83's
    /// registrations and the held-file check all work on it as on an installed program's folder.
    public static func entry(folder: String, name: String, publisher: String?, version: String?, bytes: UInt64?) -> WinInstalled {
        WinInstalled(source: .portable, key: folder, name: name, publisher: publisher, version: version,
                     installLocation: folder, estimatedBytes: bytes)
    }

    static func stem(_ path: String) -> String {
        ((path.split(separator: "\\").last.map(String.init) ?? path) as NSString).deletingPathExtension
    }
}
