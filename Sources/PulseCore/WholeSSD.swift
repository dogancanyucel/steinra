import Foundation

/// T138 (owner 2026-12-15: the whole SSD, macOS and System Data included): every byte of the startup SSD put in a row -
/// macOS's sealed volumes, the apps, the owner's folders, the folders all users share and System Data split into what
/// holds it - measured on his press. Pure: which folder counts as which row, what stays unattributed, what is closed
/// without Full Disk Access. It removes nothing: System Data is freed only by macOS's own tools, which Clean up disk's
/// sections already run (tmutil, simctl), so a row says what frees it instead of offering a tick.

/// What holds System Data, the space macOS's Storage settings names but does not split.
public enum SSDPart: String, Sendable, CaseIterable {
    /// `/private/var/vm/sleepimage`: memory written out before deep sleep (16 GB here, 2026-12-15).
    case sleepImage
    /// The VM volume's swap files, read from its volume size, not walked.
    case swap
    /// `/private/var/folders`, `/private/tmp`, `/private/var/tmp`: cleared by macOS at restart.
    case tempFiles
    /// Simulator runtimes Xcode downloaded (`AssetsV2/com_apple_MobileAsset_*SimulatorRuntime`, 51 GB here) and
    /// CoreSimulator's own caches: Clean up disk's Simulators section removes old runtimes (T134).
    case simulatorRuntimes
    /// The rest of the data volume's `/System`: voices, dictionaries, documentation, update files macOS downloaded.
    case appleDownloads
    /// `/Library`: support files apps installed for every user.
    case sharedLibrary
    /// `/private/var/db`, `/private/var/log`: macOS's databases and logs.
    case systemRecords
    /// `/opt`, `/usr` (`/usr/local` on the data volume): Homebrew and other command-line tools.
    case devTools
    /// Everything else outside the home folders.
    case otherSystem
    /// The data volume's used size minus all that was measured: local snapshots, the Spotlight index, file-system
    /// records, folders closed to Steinra (27 GB here, 2026-12-15).
    case unattributed
}

/// One row of the whole-SSD view.
public enum SSDRow: Sendable, Hashable {
    /// macOS's sealed system volume and its startup volumes (Preboot, Update, Recovery).
    case macOS
    case applications
    /// One entry of the owner's home folder, by name; `Library` holds only its own folder, its entries are `.library`.
    case home(String)
    /// One entry of `~/Library`, by name.
    case library(String)
    /// `/Users/Shared` and every other home folder.
    case shared
    case system(SSDPart)
    /// The home's or the Library's entries under `SSDRules.minimumRow`, as one row each.
    case otherHome, otherLibrary
}

public enum SSDGroup: String, Sendable, CaseIterable {
    case macOS, applications, home, library, shared, systemData
}

/// The startup SSD's sizes, read from its volumes (no walk, instant).
public struct SSDVolume: Sendable, Equatable {
    /// The APFS container every volume shares.
    public var capacity: UInt64
    public var free: UInt64
    /// The data volume's used size: everything but macOS and swap.
    public var dataUsed: UInt64
    /// The VM volume's used size: swap.
    public var swapUsed: UInt64
    /// What macOS frees by itself when it needs room (purgeable); nil when macOS does not say.
    public var purgeable: UInt64?
    public init(capacity: UInt64, free: UInt64, dataUsed: UInt64, swapUsed: UInt64, purgeable: UInt64?) {
        self.capacity = capacity; self.free = free; self.dataUsed = dataUsed; self.swapUsed = swapUsed; self.purgeable = purgeable
    }
    public var used: UInt64 { capacity > free ? capacity - free : 0 }
    /// macOS's volumes: every used byte that is neither data nor swap (system, Preboot, Update, Recovery).
    public var macOS: UInt64 {
        let other = dataUsed + swapUsed
        return used > other ? used - other : 0
    }
}

/// A walk's result: bytes per row, and which rows could not be read whole.
public struct SSDMeasure: Sendable, Equatable {
    public var bytes: [SSDRow: UInt64]
    /// Rows left closed: Full Disk Access is off and opening them would make macOS ask, or deny.
    public var needsAccess: Set<SSDRow>
    /// Rows with a folder that could not be opened: their size is a floor.
    public var partly: Set<SSDRow>
    public var files: Int
    public var seconds: Double
    public init(bytes: [SSDRow: UInt64], needsAccess: Set<SSDRow> = [], partly: Set<SSDRow> = [], files: Int = 0, seconds: Double = 0) {
        self.bytes = bytes; self.needsAccess = needsAccess; self.partly = partly; self.files = files; self.seconds = seconds
    }
}

public struct SSDLine: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable { case measured, partly, needsAccess }
    public var row: SSDRow
    /// nil = not measured (closed without Full Disk Access).
    public var bytes: UInt64?
    public var state: State
    /// The folder Finder shows for the row; nil for rows that are no single folder.
    public var path: String?
    public var id: String { "\(row)" }
}

public struct SSDSection: Sendable, Equatable, Identifiable {
    public var group: SSDGroup
    public var lines: [SSDLine]
    public var id: String { group.rawValue }
    /// nil when a line is not measured, so a total never pretends to be complete.
    public var bytes: UInt64? {
        lines.reduce(Optional<UInt64>(0)) { acc, l in acc.flatMap { a in l.bytes.map { a + $0 } } }
    }
}

public enum SSDRules {
    /// The data volume, where every walked path lives; `/Applications`, `/Users`, `/Library`, `/private` are firmlinks to it.
    public static let dataRoot = "/System/Volumes/Data"
    /// Home and Library entries smaller than this fold into one Other row each (rows of 1 GB or more: 14 of 60 here).
    public static let minimumRow: UInt64 = 1_000_000_000

    /// Folders that are their own System Data part, data-volume paths; a folder inside one is counted by the deepest.
    static let systemFolders: [(String, SSDPart)] = [
        ("/Library/Developer/CoreSimulator", .simulatorRuntimes),
        ("/System", .appleDownloads),
        ("/private/var/vm", .sleepImage),
        ("/private/var/folders", .tempFiles), ("/private/tmp", .tempFiles), ("/private/var/tmp", .tempFiles),
        ("/private/var/db", .systemRecords), ("/private/var/log", .systemRecords),
        ("/Library", .sharedLibrary),
        ("/opt", .devTools), ("/usr", .devTools),
    ]
    static let assets = "/System/Library/AssetsV2/com_apple_MobileAsset_"

    /// The row an entry at `path` (data-volume spelling, `/Users/me/Desktop`) counts toward; `parent` is its folder's.
    /// Called only for entries of `decisionFolders`; anything deeper inherits its folder's row.
    public static func row(of path: String, parent: SSDRow, home: String) -> SSDRow {
        if path == "/Applications" { return .applications }
        if path.hasPrefix(home + "/") {
            let rest = path.dropFirst(home.count + 1)
            if !rest.contains("/") { return .home(String(rest)) }
            let lib = "Library/"
            if rest.hasPrefix(lib), !rest.dropFirst(lib.count).contains("/") { return .library(String(rest.dropFirst(lib.count))) }
            return parent
        }
        if path == home { return .otherHome }
        if path.hasPrefix("/Users/") { return .shared }
        if path.hasPrefix(assets), path.hasSuffix("SimulatorRuntime") { return .system(.simulatorRuntimes) }
        if let part = systemFolders.first(where: { $0.0 == path })?.1 { return .system(part) }
        return parent
    }

    /// The folders whose entries may start a new row: every folder above a row's own folder, and the home and its
    /// Library. Everything inside any other folder keeps that folder's row, so the walk asks `row` for few entries.
    public static func decisionFolders(home: String) -> Set<String> {
        var out: Set<String> = ["/", "/Users", home, home + "/Library", "/System/Library/AssetsV2"]
        for path in systemFolders.map(\.0) + [home, "/Applications"] {
            var p = path
            while let cut = p.lastIndex(of: "/"), cut > p.startIndex {
                p = String(p[..<cut]); out.insert(p)
            }
        }
        return out
    }

    /// Folders the walk leaves closed without Full Disk Access: those macOS asks the owner about (`closedFolders`; Library holds
    /// Contacts, Calendars, Mail and other apps' data) and the temporary folders, which hold sandboxed apps' data. Their rows
    /// read "needs Full Disk Access", never a size.
    public static func closed(home: String, fullDiskAccess: Bool, granted: Set<String> = []) -> Set<String> {
        fullDiskAccess ? [] : Set(closedFolders(granted: granted).map { home + "/" + $0 } + ["/private/var/folders"])
    }

    /// The home's folders that stay closed without it, in the order the page names them.
    /// - granted: those macOS lets Steinra open already: he answered yes when a scan first opened one. The page said they were closed, and
    ///   left their sizes unknown (T206).
    public static func closedFolders(granted: Set<String>) -> [String] {
        ["Library", "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"].filter { !granted.contains($0) }
    }

    /// Cloud folders, never opened even with Full Disk Access: listing one makes its cloud app fetch from the network
    /// (Steinra makes no network call, CLAUDE.md money rules). What they hold locally stays unattributed.
    public static func cloud(home: String) -> Set<String> {
        [home + "/Library/CloudStorage", home + "/Library/Mobile Documents"]
    }

    /// The data volume's used size minus everything measured: what no folder shows, and with Full Disk Access off the
    /// closed folders as well.
    public static func remainder(volume: SSDVolume, measure m: SSDMeasure) -> UInt64 {
        let measured = m.bytes.values.reduce(UInt64(0), +)
        return volume.dataUsed > measured ? volume.dataUsed - measured : 0
    }

    /// The view's sections, in the order the page shows them. Home and Library entries under `minimumRow` fold into
    /// one Other row each; a closed one always shows, since its size is what the owner cannot see.
    public static func sections(volume: SSDVolume, measure m: SSDMeasure, home: String,
                                minimum: UInt64 = minimumRow) -> [SSDSection] {
        func line(_ r: SSDRow, path: String?) -> SSDLine {
            // One of a row's folders closed and others measured: a floor. Shown without a size, 75 GB of temporary files stood in no row while
            // the remainder left them out as measured: 920 of 995 GB (T206).
            if m.needsAccess.contains(r) {
                return (m.bytes[r] ?? 0) > 0 ? SSDLine(row: r, bytes: m.bytes[r], state: .partly, path: path) : SSDLine(row: r, bytes: nil, state: .needsAccess, path: path)
            }
            return SSDLine(row: r, bytes: m.bytes[r] ?? 0, state: m.partly.contains(r) ? .partly : .measured, path: path)
        }
        func folded(_ rows: [(SSDRow, String)], other: SSDRow) -> [SSDLine] {
            let all = rows.map { line($0.0, path: $0.1) }
            let big = all.filter { $0.state == .needsAccess || ($0.bytes ?? 0) >= minimum }
                .sorted { ($0.bytes ?? .max, $1.id) > ($1.bytes ?? .max, $0.id) }
            let small = all.filter { $0.state != .needsAccess && ($0.bytes ?? 0) < minimum }
            let rest = small.reduce(UInt64(0)) { $0 + ($1.bytes ?? 0) } + (m.bytes[other] ?? 0)
            guard rest > 0 else { return big }
            return big + [SSDLine(row: other, bytes: rest, state: small.contains { $0.state == .partly } ? .partly : .measured, path: nil)]
        }
        let homeRows = Set(m.bytes.keys).union(m.needsAccess).compactMap { r -> (SSDRow, String)? in
            if case .home(let n) = r { return (r, home + "/" + n) } else { return nil }
        }
        let libraryRows = Set(m.bytes.keys).union(m.needsAccess).compactMap { r -> (SSDRow, String)? in
            if case .library(let n) = r { return (r, home + "/Library/" + n) } else { return nil }
        }
        // ~/Library's own folder entry is a few KB; shown as its own row only when it stands for the closed Library.
        let homeShown = homeRows.filter { $0.0 != .home("Library") || m.needsAccess.contains(.home("Library")) }
        var system: [SSDLine] = []
        for part in SSDPart.allCases {
            switch part {
            case .swap: system.append(SSDLine(row: .system(.swap), bytes: volume.swapUsed, state: .measured, path: nil))
            case .unattributed:
                // With folders closed, the remainder holds them too and cannot be split: it is no System Data size (it
                // put 341 GB of the owner's Library, Desktop and Documents into System Data, 2026-12-15).
                system.append(m.needsAccess.isEmpty
                    ? SSDLine(row: .system(.unattributed), bytes: remainder(volume: volume, measure: m), state: .measured, path: nil)
                    : SSDLine(row: .system(.unattributed), bytes: nil, state: .needsAccess, path: nil))
            default: system.append(line(.system(part), path: nil))
            }
        }
        let sections = [
            SSDSection(group: .macOS, lines: [SSDLine(row: .macOS, bytes: volume.macOS, state: .measured, path: nil)]),
            SSDSection(group: .applications, lines: [line(.applications, path: "/Applications")]),
            SSDSection(group: .home, lines: folded(homeShown, other: .otherHome)),
            SSDSection(group: .library, lines: folded(libraryRows, other: .otherLibrary)),
            SSDSection(group: .shared, lines: [line(.shared, path: "/Users/Shared")]),
            SSDSection(group: .systemData, lines: system.sorted { ($0.bytes ?? .max) > ($1.bytes ?? .max) }),
        ]
        return sections.filter { !$0.lines.isEmpty }
    }
}
