import Foundation

/// Clean up disk on Windows (T51): which folders may be emptied, what is ticked by default, and the guard every path
/// passes right before it goes to the Recycle Bin. Pure facts in, decisions out, so the rule is tested on both
/// machines; PulseWinProbes reads the folders and moves the files. The owner's rules are the Mac's (2026-11-12): only
/// caches and build leftovers, never project files, to the Recycle Bin where Windows allows it, nothing without a
/// confirmation. What exists on the laptop and why each tick: PLAN.md "T51 Clean up disk on Windows".
public enum WinDiskCategory: String, Sendable, CaseIterable, Identifiable {
    case temp, npm, uv, pip, huggingFace
    /// The models Ollama, Docker, LM Studio, GPT4All and Whisper downloaded, one row per model (T103, `WinAIModels`).
    case aiModels
    case crashDumps, steamWebCache, nvidiaShaders, unrealDDC
    /// T97: files of 500 MB or more (`WinLargeFiles`); the owner's own files and programs' files, never ticked.
    case largeFiles
    case recycleBin
    public var id: String { rawValue }

    /// Ticked when the loss is only time; unticked when getting it back is long (shaders, models) or it is for good.
    public var tickedByDefault: Bool {
        switch self {
        case .temp, .npm, .uv, .pip, .crashDumps, .steamWebCache: true
        case .huggingFace, .aiModels, .nvidiaShaders, .unrealDDC, .largeFiles, .recycleBin: false
        }
    }

    /// Emptying the Recycle Bin cannot be undone: it asks a second time.
    public var permanent: Bool { self == .recycleBin }

    /// The program whose cache it is, as `WinProgram.plainName`: while it runs, its row is unticked and the note says
    /// so, since a cache in use is rebuilt at once or its files are locked.
    public var program: String? {
        switch self {
        case .steamWebCache: "steam"
        case .unrealDDC: "unrealeditor"
        default: nil
        }
    }
}

/// Why a category is empty, or what to know before ticking in it.
public enum WinDiskNote: Sendable, Equatable {
    case nothingCached
    /// Only Temp: everything in it was changed in the last week, so it may be in use.
    case nothingOldEnough
    /// The program the cache belongs to is running (`WinDiskCategory.program`).
    case programOpen(String)
    /// A folder of the category exists but could not be listed: what it holds is unknown, not zero.
    case folderUnread
    case recycleBinEmpty
    /// Which large-files scan the section holds (T97): what it walked.
    case largeFiles(OldFiles.Depth)
    /// Windows gave no answer about the Recycle Bin.
    case recycleBinUnread

    public var unread: Bool { self == .folderUnread || self == .recycleBinUnread }

    /// Something to know before ticking, drawn as a warning; the rest only say why a section is empty.
    public var isWarning: Bool {
        if case .programOpen = self { return true }
        return unread
    }
}

public struct WinDiskItem: Sendable, Equatable, Identifiable {
    public var category: WinDiskCategory
    /// What the row shows: a folder name, or the Recycle Bin's count (`DiskLabel.trashEntries`).
    public var label: DiskLabel
    /// What removing it touches: every child of a cache root, or Temp's old entries (the root itself stays). Empty for
    /// the Recycle Bin, which Windows empties itself.
    public var paths: [String]
    /// nil = not measured.
    public var bytes: UInt64?
    public var ticked: Bool
    /// The large file a `.largeFiles` row is (T97); nil for every other row.
    public var large: WinLargeFile?
    /// Whether it is still in use, from one fact read at the scan (T103, the Mac's T73 91d20df).
    public var use: DiskUse
    public var id: String { category.rawValue + ":" + paths.joined(separator: "|") }

    /// A row's lasting name for its tick: its category and its folder (a row's paths change as entries come and go).
    public var tickKey: String {
        if category == .recycleBin { return category.rawValue + ":bin" }
        if case .plain(let name) = label { return category.rawValue + ":" + name }
        return id
    }

    /// Whether the row can carry a tick: a large file a running program has open cannot move now (Windows refuses), so
    /// its row shows a lock (T97).
    public var canTick: Bool { large.map { $0.openIn.isEmpty } ?? true }

    public init(category: WinDiskCategory, label: DiskLabel, paths: [String], bytes: UInt64?, ticked: Bool,
                large: WinLargeFile? = nil, use: DiskUse = .unknown) {
        self.category = category; self.label = label; self.paths = paths; self.bytes = bytes; self.ticked = ticked
        self.large = large; self.use = use
    }
}

public struct WinDiskGroup: Sendable, Equatable {
    public var category: WinDiskCategory
    public var items: [WinDiskItem]
    public var note: WinDiskNote?

    public init(category: WinDiskCategory, items: [WinDiskItem], note: WinDiskNote? = nil) {
        self.category = category; self.items = items; self.note = note
    }

    /// nil when the category could not be read or a size is unknown, so a total never pretends to be complete (the
    /// Mac's `DiskGroup.bytes`: an unread Trash once summed to "Zero KB").
    public var bytes: UInt64? {
        if note?.unread == true { return nil }
        return items.reduce(Optional<UInt64>(0)) { acc, i in acc.flatMap { a in i.bytes.map { a + $0 } } }
    }
}

extension DiskScanRecord {
    /// A finished Windows scan as the weekly report keeps it (the Mac's `DiskView.recordScan`): bytes per category with
    /// a known size (an unread one is absent, never 0), and what is ticked among the rows ticked by default - the part
    /// the report's cache idea can promise. `isTicked` is the page's tick, which the owner may have changed.
    public init(windows groups: [WinDiskGroup], isTicked: (WinDiskItem) -> Bool, at t: Double) {
        var bytes: [String: UInt64] = [:]
        for g in groups { if let b = g.bytes { bytes[g.category.rawValue] = b } }
        let ticked = groups.flatMap(\.items).filter { $0.category.tickedByDefault && isTicked($0) }
            .reduce(UInt64(0)) { $0 + ($1.bytes ?? 0) }
        self.init(t: t, bytes: bytes, tickedBytes: ticked)
    }
}

public enum WinDiskRules {
    /// A Temp entry is offered only when nothing in it changed for this long: an installer or a running program may
    /// still use a younger one. The age is the entry's newest change inside, so one fresh file keeps a whole folder:
    /// on the laptop 2026-11-22, 91 MB of 6,570 MB passed it, as the 3,945 MB Visual Studio download folder held a
    /// file changed 4.3 days before (counted file by file, 4,520 MB was older than a week).
    public static let tempMinimumAge: TimeInterval = 7 * 86_400

    /// Temp entries never offered, whatever their age: `claude` holds the running Claude sessions' scratchpads.
    static let tempKept: Set<String> = ["claude"]

    /// The roots whose children may go. `local` is `%LOCALAPPDATA%`, `home` is `%USERPROFILE%`, both without a
    /// trailing backslash. `aiStores`: the model stores read this time, moved ones included (T109); nil = the defaults.
    public static func roots(local: String, home: String,
                             aiStores: WinAIModels.Stores? = nil) -> [(category: WinDiskCategory, path: String)] {
        [(.temp, local + "\\Temp"),
         (.npm, local + "\\npm-cache\\_cacache"),
         (.uv, local + "\\uv\\cache"),
         (.pip, local + "\\pip\\Cache"),
         (.huggingFace, home + "\\.cache\\huggingface\\hub"),
         (.crashDumps, local + "\\CrashDumps"),
         (.steamWebCache, local + "\\Steam\\htmlcache"),
         (.nvidiaShaders, local + "\\NVIDIA\\DXCache"),
         (.nvidiaShaders, local + "\\NVIDIA\\GLCache"),
         (.unrealDDC, local + "\\UnrealEngine\\Common\\DerivedDataCache")]
            // T103: the model stores' folders; their rows are read by `AIModelFolders`, not as one cache each.
            + WinAIModels.roots(local: local, home: home, stores: aiStores).map { (WinDiskCategory.aiModels, $0) }
    }

    /// Whether a Temp entry is offered: old enough by its newest change inside, and not one that is kept. An entry
    /// whose age could not be read (`newestChange` nil) is not offered: unknown is not old.
    public static func tempOffered(name: String, newestChange: Date?, now: Date) -> Bool {
        guard !tempKept.contains(name.lowercased()), let newest = newestChange else { return false }
        return now.timeIntervalSince(newest) >= tempMinimumAge
    }

    /// A drive path in its plain form, `C:\a\b`: no forward slash, no doubled or trailing backslash, no `.` or `..`
    /// part, no `\\?\` or network prefix, no character Windows forbids in a name. Anything else could name a root
    /// itself, or a place outside it, once Windows normalises it.
    public static func isPlainPath(_ path: String) -> Bool {
        let u = Array(path.unicodeScalars)
        guard u.count > 3, u[0].properties.isAlphabetic, u[0].isASCII, u[1] == ":", u[2] == "\\" else { return false }
        let rest = String(path.dropFirst(3))
        guard !rest.isEmpty, !rest.hasSuffix("\\"), !rest.contains("\\\\"),
              !rest.contains(where: { "/:*?\"<>|".contains($0) || $0.asciiValue.map { $0 < 32 } == true }) else { return false }
        let parts = rest.split(separator: "\\", omittingEmptySubsequences: false)
        // Windows drops trailing dots and spaces from a name, so "Temp." and "Temp " would be Temp itself.
        return parts.allSatisfy { part in !part.isEmpty && part != "." && part != ".." && !part.hasSuffix(".") && !part.hasSuffix(" ") }
    }

    /// The guard every path passes right before it is moved: a plain path strictly inside one root, and its final path
    /// (`resolved`, what Windows reaches after links and junctions) inside the same root, so a junction in a cache
    /// pointing at Documents is refused. In Temp, never inside a kept entry. Windows compares paths without case.
    public static func isRemovable(_ path: String, resolved: String, local: String, home: String,
                                   aiStores: WinAIModels.Stores? = nil) -> Bool {
        guard isPlainPath(path), isPlainPath(resolved) else { return false }
        for root in roots(local: local, home: home, aiStores: aiStores) {
            guard let inside = relative(path, to: root.path), let real = relative(resolved, to: root.path) else { continue }
            if root.category == .temp {
                let first = { (r: String) in String(r.split(separator: "\\").first ?? "").lowercased() }
                if tempKept.contains(first(inside)) || tempKept.contains(first(real)) { return false }
            }
            return true
        }
        return false
    }

    /// The part of `path` below `root`, or nil when it is not strictly inside.
    static func relative(_ path: String, to root: String) -> String? {
        // The prefix is cut from the path itself and only then compared: lowercasing first can change a string's
        // length ("İ"), which would cut the remainder in the wrong place.
        let r = root + "\\"
        guard path.count > r.count, path.prefix(r.count).lowercased() == r.lowercased() else { return nil }
        return String(path.dropFirst(r.count))
    }

    /// The tick a row gets (T103, the Mac's T73: ticks follow "not in use"): a category ticked by default, and only
    /// while the row is not in use - its program not running, its cache not written for `DiskUseRules.notUsedDays`.
    /// Shaders, Unreal's cache, models, large files and the Recycle Bin stay unticked whatever their use (their own
    /// reasons: `tickedByDefault`).
    public static func ticked(_ category: WinDiskCategory, use: DiskUse) -> Bool {
        category.tickedByDefault && DiskUseRules.side(use.state) == .notInUse
    }

    /// A cache root's fact: its program running (its plain name), else the newest change inside what the row offers;
    /// nil when neither was read. The Recycle Bin's rows are already deleted (`inTheTrash`).
    public static func useFact(_ category: WinDiskCategory, newest: Date?, running: Set<String>) -> DiskUseFact? {
        if category == .recycleBin { return .inTheTrash }
        if let program = category.program, running.contains(program) { return .running(program) }
        return newest.map(DiskUseFact.used)
    }

    /// The rows of a section, longest unused first, the larger first within a state (the Mac's `DiskUseRules.ordered`).
    public static func ordered(_ items: [WinDiskItem]) -> [WinDiskItem] {
        items.enumerated().sorted { a, b in
            let ra = DiskUseRules.rank(a.element.use.state), rb = DiskUseRules.rank(b.element.use.state)
            if ra != rb { return ra < rb }
            let sa = a.element.bytes ?? 0, sb = b.element.bytes ?? 0
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }

    /// The rows Clean up selected takes and the Selected tile counts: ticked by the owner and still tickable. A large
    /// file ticked before a scan found it open (T113) keeps its tick key but is not taken - its row shows a lock, and
    /// the confirmation must not name what the page shows locked.
    public static func selected(_ items: [WinDiskItem], ticked: Set<String>) -> [WinDiskItem] {
        items.filter { $0.canTick && ticked.contains($0.tickKey) }
    }

    /// The sizes on each side of the page's split (an unknown size stays unknown).
    public static func split(_ items: [WinDiskItem]) -> [DiskUseSide: [UInt64?]] {
        Dictionary(grouping: items, by: { DiskUseRules.side($0.use.state) }).mapValues { $0.map(\.bytes) }
    }
}
