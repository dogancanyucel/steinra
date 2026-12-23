import Foundation

/// T181 (the Mac's T138 b195ce1d, its Port: windows): every byte of the system drive in a row - Windows, the programs,
/// the owner's user folder and AppData, the folders at the drive's root, other accounts and the system files - measured
/// on his press. Pure: which entry counts as which row, how small rows fold, what no folder shows. It removes nothing;
/// a row says what frees it. Measured without administrator rights, so a folder Windows refuses leaves its row a floor
/// (`partly`); 246 such folders on the laptop, 189 of them in ProgramData (2026-12-21).

/// The rows that are no folder of the owner's: Windows' own files at the root and what no folder shows.
public enum WinDrivePart: String, Sendable, CaseIterable {
    /// `pagefile.sys`: virtual memory (13.5 GB on the laptop, 2026-12-21).
    case pagefile
    /// `hiberfil.sys`: memory written out to hibernate and for fast startup (6.8 GB).
    case hiberfil
    /// `swapfile.sys`: Store apps' memory (0.3 GB).
    case swapfile
    /// `$Recycle.Bin`: every account's deleted files on this drive.
    case recycleBin
    /// Any other file at the drive's root (`DumpStack.log.tmp`).
    case otherFiles
    /// The drive's used size minus everything measured: restore points, the file system's records, cloud files and
    /// folders closed to Steinra.
    case unattributed
}

public enum WinDriveRow: Sendable, Hashable {
    /// `C:\Windows`, each hard-linked file once (WinSxS and System32 share 10 GB of names, 2026-12-21).
    case windows
    case programFiles, programFilesX86, programData
    /// One entry of the owner's user folder, by name; AppData's entries are `.appData`.
    case home(String)
    /// One entry of `AppData\Local`, `AppData\Roaming` or `AppData\LocalLow`, as `Local\Name`.
    case appData(String)
    /// One folder at the drive's root that no other row names (`C:\Projects`).
    case root(String)
    /// Every other account's folder, Public and Default.
    case otherAccounts
    case system(WinDrivePart)
    /// The user folder's, AppData's or the root's entries under `WinDriveRules.minimumRow`, and files lying directly in
    /// those folders.
    case otherHome, otherAppData, otherRoot
}

public enum WinDriveGroup: String, Sendable, CaseIterable {
    case windows, programs, home, appData, rootFolders, otherAccounts, systemFiles
}

/// A walk's result: bytes per row, and which rows hold a folder Windows refused.
public struct WinDriveMeasure: Sendable, Equatable {
    public var bytes: [WinDriveRow: UInt64]
    /// Rows with a folder that could not be opened without administrator rights: their size is a floor.
    public var partly: Set<WinDriveRow>
    public var files: Int
    public var seconds: Double
    public init(bytes: [WinDriveRow: UInt64], partly: Set<WinDriveRow> = [], files: Int = 0, seconds: Double = 0) {
        self.bytes = bytes; self.partly = partly; self.files = files; self.seconds = seconds
    }
}

public struct WinDriveLine: Sendable, Equatable, Identifiable {
    public var row: WinDriveRow
    public var bytes: UInt64
    public var partly: Bool
    /// The folder or file the row is, for its words; nil for rows that are no single one.
    public var path: String?
    public var id: String { "\(row)" }
}

public struct WinDriveSection: Sendable, Equatable, Identifiable {
    public var group: WinDriveGroup
    public var lines: [WinDriveLine]
    public var id: String { group.rawValue }
    public var bytes: UInt64 { lines.reduce(0) { $0 + $1.bytes } }
}

public enum WinDriveRules {
    /// User folder, AppData and root entries smaller than this fold into one Other row each (the Mac's 1 GB).
    public static let minimumRow: UInt64 = 1_000_000_000
    /// AppData's three folders, whose entries are rows of their own.
    static let appDataFolders = ["Local", "Roaming", "LocalLow"]

    /// The row an entry at `path` counts toward; `parent` is its folder's row. Called only for entries of
    /// `decisionFolders`; anything deeper inherits its folder's row. Windows' paths ignore case.
    /// `drive` is the root without its backslash (`C:`), `profile` the owner's user folder.
    public static func row(of path: String, isFolder: Bool, parent: WinDriveRow, drive: String, profile: String) -> WinDriveRow {
        let p = path.lowercased(), d = drive.lowercased(), home = profile.lowercased()
        if p.hasPrefix(home + "\\") {
            let rest = String(path.dropFirst(profile.count + 1))
            let parts = rest.split(separator: "\\", omittingEmptySubsequences: false).map(String.init)
            let inAppData = parts[0].lowercased() == "appdata"
            if parts.count == 1 {
                // AppData itself: its entries decide; a file lying in the user folder joins its Other row.
                if inAppData { return .otherAppData }
                return isFolder ? .home(parts[0]) : .otherHome
            }
            if inAppData {
                if parts.count == 2 { return .otherAppData }
                if parts.count == 3, appDataFolders.contains(where: { $0.lowercased() == parts[1].lowercased() }) {
                    return isFolder ? .appData(parts[1] + "\\" + parts[2]) : .otherAppData
                }
            }
            return parent
        }
        if p == home { return .otherHome }
        if p.hasPrefix(d + "\\users\\") { return .otherAccounts }
        let rootPrefix = d + "\\"
        guard p.hasPrefix(rootPrefix), !p.dropFirst(rootPrefix.count).contains("\\") else { return parent }
        let name = String(path.dropFirst(rootPrefix.count))
        switch name.lowercased() {
        case "windows": return .windows
        case "program files": return .programFiles  // not words: Windows' folder name
        case "program files (x86)": return .programFilesX86  // not words: Windows' folder name
        case "programdata": return .programData
        case "$recycle.bin": return .system(.recycleBin)
        case "pagefile.sys": return .system(.pagefile)
        case "hiberfil.sys": return .system(.hiberfil)
        case "swapfile.sys": return .system(.swapfile)
        case "users": return .otherAccounts
        default: return isFolder ? .root(name) : .system(.otherFiles)
        }
    }

    /// The folders whose entries may start a new row: the root, Users, the user folder, AppData and its three folders.
    /// Everything inside any other folder keeps that folder's row, so the walk asks `row` for few entries.
    public static func decisionFolders(drive: String, profile: String) -> Set<String> {
        var out: Set<String> = [drive.lowercased() + "\\", drive.lowercased() + "\\users", profile.lowercased(),
                                profile.lowercased() + "\\appdata"]
        for f in appDataFolders { out.insert(profile.lowercased() + "\\appdata\\" + f.lowercased()) }
        // The user folder's own parent, when it is not under Users (a moved profile).
        var p = profile.lowercased()
        while let cut = p.lastIndex(of: "\\"), p.distance(from: p.startIndex, to: cut) > 2 { p = String(p[..<cut]); out.insert(p) }
        return out
    }

    /// The drive's used size minus everything measured.
    public static func remainder(used: UInt64, measure m: WinDriveMeasure) -> UInt64 {
        let measured = m.bytes.values.reduce(UInt64(0), +)
        return used > measured ? used - measured : 0
    }

    /// The view's sections in the page's order. User folder, AppData and root entries under `minimum` fold into one
    /// Other row each; the system files are sorted by size.
    public static func sections(capacity: UInt64, free: UInt64, measure m: WinDriveMeasure, drive: String, profile: String,
                                minimum: UInt64 = minimumRow) -> [WinDriveSection] {
        let used = capacity > free ? capacity - free : 0
        func line(_ r: WinDriveRow, path: String?) -> WinDriveLine {
            WinDriveLine(row: r, bytes: m.bytes[r] ?? 0, partly: m.partly.contains(r), path: path)
        }
        func folded(_ rows: [(WinDriveRow, String)], other: WinDriveRow) -> [WinDriveLine] {
            let all = rows.map { line($0.0, path: $0.1) }
            let big = all.filter { $0.bytes >= minimum }.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
            let small = all.filter { $0.bytes < minimum }
            let rest = small.reduce(UInt64(0)) { $0 + $1.bytes } + (m.bytes[other] ?? 0)
            guard rest > 0 else { return big }
            return big + [WinDriveLine(row: other, bytes: rest, partly: small.contains { $0.partly } || m.partly.contains(other), path: nil)]
        }
        let keys = Set(m.bytes.keys).union(m.partly)
        let homeRows = keys.compactMap { r -> (WinDriveRow, String)? in
            if case .home(let n) = r { return (r, profile + "\\" + n) } else { return nil }
        }
        let appRows = keys.compactMap { r -> (WinDriveRow, String)? in
            if case .appData(let n) = r { return (r, profile + "\\AppData\\" + n) } else { return nil }
        }
        let rootRows = keys.compactMap { r -> (WinDriveRow, String)? in
            if case .root(let n) = r { return (r, drive + "\\" + n) } else { return nil }
        }
        let files: [WinDrivePart: String] = [.pagefile: "pagefile.sys", .hiberfil: "hiberfil.sys", .swapfile: "swapfile.sys",
                                             .recycleBin: "$Recycle.Bin"]
        let system = WinDrivePart.allCases.compactMap { part -> WinDriveLine? in
            if part == .unattributed {
                return WinDriveLine(row: .system(.unattributed), bytes: remainder(used: used, measure: m), partly: false, path: nil)
            }
            // A file Windows does not keep here (no hibernation, no pagefile on this drive) is no row.
            guard m.bytes[.system(part)] != nil || m.partly.contains(.system(part)) else { return nil }
            return line(.system(part), path: files[part].map { drive + "\\" + $0 })
        }
        let sections = [
            WinDriveSection(group: .windows, lines: [line(.windows, path: drive + "\\Windows")]),
            WinDriveSection(group: .programs, lines: [line(.programFiles, path: drive + "\\Program Files"),  // not words: Windows' folder names
                                                      line(.programFilesX86, path: drive + "\\Program Files (x86)"),  // not words: Windows' folder name
                                                      line(.programData, path: drive + "\\ProgramData")]
                .filter { m.bytes[$0.row] != nil || $0.partly }),
            WinDriveSection(group: .home, lines: folded(homeRows, other: .otherHome)),
            WinDriveSection(group: .appData, lines: folded(appRows, other: .otherAppData)),
            WinDriveSection(group: .rootFolders, lines: folded(rootRows, other: .otherRoot)),
            WinDriveSection(group: .otherAccounts, lines: m.bytes[.otherAccounts] == nil && !m.partly.contains(.otherAccounts)
                ? [] : [line(.otherAccounts, path: drive + "\\Users")]),
            WinDriveSection(group: .systemFiles, lines: system.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }),
        ]
        return sections.filter { !$0.lines.isEmpty }
    }
}
