import Foundation

/// Clean up disk's large files on Windows (T97, owner 2026-11-29 and 2026-12-05, DECISIONS "T97"), the Mac's T45 twin:
/// Scan's quick look lists the files of `OldFiles.minimumBytes` or more in Downloads, Desktop, Documents and Videos not
/// opened for 3 months; Deep scan walks every fixed drive, program folders and AppData included, and lists every such
/// file, old or not, each saying what uses it. Nothing is locked by rule: a program's own file is Check first with the
/// program's name; only a file a running program has open is In use (Windows refuses the move). This file decides;
/// PulseWinProbes walks, asks Windows who has a file open and moves.
public struct WinLargeFile: Sendable, Equatable, Hashable, Identifiable {
    public var path: String
    public var bytes: UInt64
    /// The newest of the last access, the last write and the creation: a file is never old while any is recent (the
    /// Mac's `OldFiles.lastTouched`). nil = none could be read.
    public var touched: Date?
    /// The installed program whose file it is: `sure` when it lives in that program's folder or one named like it,
    /// not sure for a folder named like its maker or a word of its name.
    public var owner: Owner?
    /// Running programs that have it open, as Windows names them; empty when none was seen.
    public var openIn: [String]
    /// Windows would not say which programs have it open (T108): Check first, never Not used.
    public var openUnread: Bool
    public var id: String { path.lowercased() }

    /// Windows' list of what is installed could not be read whole, and no program it does hold owns the file: whose it is is not known, so Check first (T223).
    public var ownerUnread = false

    public struct Owner: Sendable, Equatable, Hashable {
        public var app: String
        public var sure: Bool
        /// Settings lists the program, so Uninstall apps has a row for it; a hidden component has none, nor a Store app under its package's name.
        public var isListed: Bool
        public init(app: String, sure: Bool, isListed: Bool = true) { self.app = app; self.sure = sure; self.isListed = isListed }
    }

    public init(path: String, bytes: UInt64, touched: Date?, owner: Owner? = nil, openIn: [String] = [], openUnread: Bool = false) {
        self.path = path; self.bytes = bytes; self.touched = touched; self.owner = owner; self.openIn = openIn
        self.openUnread = openUnread
    }
}

public enum WinLargeFiles {
    /// The quick scan's folders as the page names them: the Mac's Downloads, Desktop, Documents and Movies.
    public static let quickFolders = ["Downloads", "Desktop", "Documents", "Videos"]  // not words: folder names

    /// Top-level folders of a drive never walked: Windows' own, the Recycle Bin, restore points, recovery and an
    /// earlier Windows (Windows' own cleanup removes that). A `$` folder is always Windows' own.
    static let driveSkipped: Set<String> = ["system volume information", "recovery", "config.msi", "windows.old",  // not words: folder names
                                            "perflogs", "msocache", "boot", "efi", "documents and settings"]  // not words: folder names

    /// Where a scan starts: the quick folders, or every fixed drive's root (`drives` as `C:\`).
    public static func roots(_ depth: OldFiles.Depth, places p: WinPlaces, drives: [String]) -> [String] {
        switch depth {
        case .quick: outermost([p.folders.downloads, p.folders.desktop, p.folders.documents, p.folders.videos])
        case .deep: drives
        }
    }

    /// Each folder once, and none that lies in another: with his Videos in Documents, or Downloads on the Desktop, their files stood in the list twice.
    static func outermost(_ folders: [String]) -> [String] {
        folders.indices.filter { i in
            !folders.indices.contains { j in
                j != i && WinUninstallRules.isInside(folders[i], folders[j]) && (j < i || !WinUninstallRules.isInside(folders[j], folders[i]))
            }
        }.map { folders[$0] }
    }

    /// A folder the walk does not enter: Windows' own folder, a drive's system folders, Windows' own folders in the
    /// program places (`Windows Defender`, `WindowsApps`, `ProgramData\Microsoft\Windows`), Clean up disk's own cache
    /// roots (their categories offer them), the projects folder (the Mac's rule) and Steinra's own folder.
    public static func isSkipped(_ folder: String, places p: WinPlaces) -> Bool {
        if WinUninstallRules.isInside(folder, p.windows) || WinUninstallRules.isInside(folder, p.ownFolder) { return true }
        for base in [p.programFiles, p.programFilesX86, p.programData, p.programData + "\\Microsoft"]  // not words: a folder name
        where WinUninstallRules.within(folder, base) && folder.split(separator: "\\").count == base.split(separator: "\\").count + 1 {
            if folder.split(separator: "\\").last?.lowercased().hasPrefix("windows") == true { return true }  // not words: a name's start
        }
        if WinUninstallRules.isInside(folder, p.folders.desktop + "\\Projects") { return true }  // not words: a folder name
        for root in WinDiskRules.roots(local: p.local, home: p.home) where WinUninstallRules.isInside(folder, root.path) { return true }
        let parts = folder.split(separator: "\\")
        if parts.count == 2, let name = parts.last?.lowercased() { return name.hasPrefix("$") || driveSkipped.contains(name) }
        return false
    }

    /// Whether a found file is listed: every one in a deep scan, only the old ones in the quick scan.
    public static func listed(_ f: WinLargeFile, depth: OldFiles.Depth, now: Date) -> Bool {
        depth == .deep || OldFiles.isOld(f.touched, depth: .quick, now: now)
    }

    /// The Mac's three sections: open in a running program is In use (it cannot be moved now); a program's own file,
    /// a recent one, one whose date cannot be read and one Windows would not say is open are Check first; an old file
    /// nobody owns is Not used.
    public static func section(_ f: WinLargeFile, depth: OldFiles.Depth, now: Date) -> Orphan.Section {
        if !f.openIn.isEmpty { return .inUse }
        if f.owner != nil || f.ownerUnread || f.openUnread { return .check }
        return OldFiles.isOld(f.touched, depth: depth, now: now) ? .unused : .check
    }

    /// The installed program a file belongs to: one living in a folder above it, else the program that owns its
    /// top-level folder in the six program places (`WinGoneRules.owner`). A shared folder (`Microsoft`, `NVIDIA
    /// Corporation`, `Packages`) says nothing, so the folder below it is asked instead.
    public static func owner(_ path: String, owners: WinGoneOwners, places p: WinPlaces) -> WinLargeFile.Owner? {
        if let home = owners.homes.filter({ WinUninstallRules.isInside(path, $0.key) }).max(by: { $0.key.count < $1.key.count }), !home.value.isEmpty {
            return .init(app: home.value, sure: true)
        }
        let roots = WinGoneRules.roots(p) + [p.local + "\\Packages"]  // not words: a folder name
        guard let root = roots.filter({ WinUninstallRules.within(path, $0) }).max(by: { $0.count < $1.count }) else { return nil }
        let below = path.split(separator: "\\").dropFirst(root.split(separator: "\\").count).dropLast().map(String.init)
        var folder = root
        for name in below.prefix(3) {
            folder += "\\" + name
            let lower = name.lowercased()
            if WinGoneRules.windowsNames.contains(lower) || lower == "microsoft" { continue }  // not words: a folder name
            guard let found = WinGoneRules.owner(folder, owners: owners), !found.app.isEmpty else { return nil }
            return .init(app: found.app, sure: found.sure)
        }
        return nil
    }

    /// The guard a path passes right before it is moved: a plain path to a file at least one folder below a drive's
    /// root, reached as written (no link or junction on the way: `resolved` is Windows' final path), inside one of the
    /// scan's roots and in no skipped folder. That it is still the same large, untouched file is the caller's check.
    /// - offered: what another section offers and removes by its own rules: a tick here took a model's weights or an emulator's disk alone (T223, B3).
    public static func isRemovable(_ path: String, resolved: String, depth: OldFiles.Depth, places p: WinPlaces, drives: [String], offered: [String] = []) -> Bool {
        guard !offered.contains(where: { WinUninstallRules.isInside(path, $0) }) else { return false }
        guard WinDiskRules.isPlainPath(path), path.split(separator: "\\").count >= 3,
              path.lowercased() == resolved.lowercased() else { return false }
        guard roots(depth, places: p, drives: drives).contains(where: { WinUninstallRules.within(path, $0) || isDriveRoot($0, of: path) }) else { return false }
        var folder = path
        while let cut = folder.range(of: "\\", options: .backwards), folder.split(separator: "\\").count > 1 {
            folder = String(folder[..<cut.lowerBound])
            if folder.count > 2, isSkipped(folder, places: p) { return false }
        }
        return true
    }

    /// A large file's fact (T103): open in a running program, else when it was last opened, read or changed.
    public static func useFact(_ f: WinLargeFile) -> DiskUseFact? {
        f.openIn.first.map(DiskUseFact.running) ?? f.touched.map(DiskUseFact.opened)
    }

    /// The section of rows a scan gives: Not used first, then Check first, then In use, largest first in each; never
    /// ticked. `unread`: a root of the scan could not be listed, so what it holds is unknown.
    public static func group(_ files: [WinLargeFile], depth: OldFiles.Depth, unread: Bool, now: Date) -> WinDiskGroup {
        let items = files.filter { listed($0, depth: depth, now: now) }
            .sorted { (section($0, depth: depth, now: now), -Double($0.bytes)) < (section($1, depth: depth, now: now), -Double($1.bytes)) }
            .map { WinDiskItem(category: .largeFiles, label: .plain($0.path), paths: [$0.path], bytes: $0.bytes, ticked: false,
                               large: $0, use: DiskUse(useFact($0), now: now)) }
        return WinDiskGroup(category: .largeFiles, items: items, note: unread ? .folderUnread : .largeFiles(depth))
    }

    static func isDriveRoot(_ root: String, of path: String) -> Bool {
        root.count == 3 && root.hasSuffix(":\\") && path.lowercased().hasPrefix(root.lowercased())
    }

    /// Still the file the scan listed, right before it moves: the same size class, not touched since (two seconds'
    /// slack for the clock's step), and for the quick scan still old.
    public static func unchanged(scanned: WinLargeFile, nowTouched: Date?, nowBytes: UInt64, depth: OldFiles.Depth, now: Date) -> Bool {
        guard nowBytes >= OldFiles.minimumBytes else { return false }
        switch (scanned.touched, nowTouched) {
        case (let a?, let b?): if b.timeIntervalSince(a) > 2 { return false }
        case (nil, nil): break
        default: return false
        }
        return depth == .deep || OldFiles.isOld(nowTouched, depth: .quick, now: now)
    }
}
