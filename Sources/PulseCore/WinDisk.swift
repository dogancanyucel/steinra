import Foundation

/// Clean up disk on Windows (T51): which folders may be emptied, what is ticked by default, and the guard every path
/// passes right before it goes to the Recycle Bin. Pure facts in, decisions out, so the rule is tested on both
/// machines; PulseWinProbes reads the folders and moves the files. The owner's rules are the Mac's (2026-11-12): only
/// caches and build leftovers, never project files, to the Recycle Bin where Windows allows it, nothing without a
/// confirmation. What exists on the laptop and why each tick: PLAN.md "T51 Clean up disk on Windows".
public enum WinDiskCategory: String, Sendable, CaseIterable, Identifiable {
    /// T178 (the Mac's T137): the folders the owner added himself (`WinOwnFolders`), one row each; first, since he
    /// asked for them by name. Shown only once a folder is added.
    case ownFolders
    case temp, npm, uv, pip
    /// T176 (the Mac's T135): the download and build caches of developer tools and the Epic Games Launcher's vault, one
    /// row per folder named by its tool (`WinDiskRules.devCacheRoots`).
    case devCaches
    case huggingFace
    /// The models Ollama, Docker, LM Studio, GPT4All and Whisper downloaded, one row per model (T103, `WinAIModels`).
    case aiModels
    /// T179 (the Mac's T140): the emulators (AVDs) Android Studio made in `%USERPROFILE%\.android\avd`, one row each,
    /// each with its installed apps and sign-ins; deleted for good, never ticked by a scan (owner 2026-12-15).
    case androidEmulators
    /// T176 (the Mac's T135): the Android versions Android Studio downloaded for its emulators, one row per image, in
    /// use while an emulator (AVD) names it.
    case androidImages
    /// T176 (the Mac's T135): the Unreal Engine versions the Epic Games Launcher installed, one row per version, in use
    /// while a project names it; removed with the Launcher's own record of it (`DiskFolders.removeEngine`).
    case unrealEngines
    case crashDumps
    /// T176 (the Mac's T129): Unreal's crash reports, one row per crash folder - each engine version's and the Epic
    /// Games Launcher's (16 reports, 19 MB on the laptop, 2026-12-20).
    case crashReports
    /// T256: what closed Claude Code chats left in Claude's temporary folder (`ClaudeTemp`), one row per project (7 GB on the laptop, 2026-12-24).
    case claudeChats
    case steamWebCache, nvidiaShaders, unrealDDC
    /// T97: files of 500 MB or more (`WinLargeFiles`); the owner's own files and programs' files, never ticked.
    case largeFiles
    case recycleBin
    public var id: String { rawValue }

    /// Ticked when not in use (`WinDiskRules.ticked`); never ticked when getting it back is long (shaders, models) or it
    /// is for good. An engine version and an emulator image follow the Mac's T135 (owner 2026-12-15): ticked only when
    /// the use rules say unused - no project or emulator names it, its data not written for weeks.
    public var tickedByDefault: Bool {
        switch self {
        case .temp, .npm, .uv, .pip, .devCaches, .androidImages, .unrealEngines, .crashDumps, .crashReports,
             .steamWebCache: true
        // T178: what lies in a folder the owner added is his; nothing tells whether it is still wanted.
        // T179: an emulator's installed apps and sign-ins do not come back.
        // T256: a closed chat may have left the only copy of something there.
        case .ownFolders, .huggingFace, .aiModels, .androidEmulators, .claudeChats, .nvidiaShaders, .unrealDDC, .largeFiles, .recycleBin: false
        }
    }

    /// The caches their program rebuilds by itself: what the weekly report's cache idea may promise
    /// (`DiskScanRecord(windows:)`, the Mac's `DiskCategory.isRebuiltCache`). An engine version or an image is a long
    /// download, never "a cache".
    public var isRebuiltCache: Bool { [.temp, .npm, .uv, .pip, .crashDumps, .steamWebCache].contains(self) }

    /// Emptying the Recycle Bin and deleting an emulator cannot be undone: each asks a second time. An emulator skips the
    /// Recycle Bin, where its tens of GB would stay on the disk until it is emptied (the Mac's T140, owner 2026-12-15).
    public var permanent: Bool { self == .recycleBin || self == .androidEmulators }

}

/// Why a category is empty, or what to know before ticking in it.
public enum WinDiskNote: Sendable, Equatable {
    case nothingCached
    /// Only Temp: everything in it was changed in the last week, so it may be in use.
    case nothingOldEnough
    /// No Unreal crash folder holds a report (T176).
    case noCrashReports
    /// No emulator in Android Studio's AVD folder (T179).
    case noEmulators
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
    /// The folder an `.ownFolders` row is (T178), as the owner's list holds it: its paths are the children; nil for
    /// every other row.
    public var folder: String?
    /// What the Recycle Bin held at the scan, by the names Windows gives its entries; nil for every other row, and when not all could be read.
    public var inBin: Set<String>?
    public var id: String { category.rawValue + ":" + paths.joined(separator: "|") }

    /// Whether the bin may be emptied on this row's confirmation: nothing is in it that the row did not count. "No more than was asked" let a
    /// bin go that he had emptied himself since and then put one file into: that file was gone for good (T223). Without the names, only a bin
    /// of the very same count and size.
    public func isStillTheBin(entries: Int, bytes now: UInt64, names: Set<String>?) -> Bool {
        guard case .trashEntries(let asked) = label, entries <= asked, now <= bytes ?? 0 else { return false }
        if let inBin, let names { return names.isSubset(of: inBin) }
        return entries == asked && now == bytes
    }

    /// A row's lasting name for its tick: its category and its folder (a row's paths change as entries come and go). A row
    /// that is one thing on the disk is named by its place: two emulators or engines may carry one name, and ticking one
    /// ticked, and deleted, both (T202, G2-11).
    public var tickKey: String {
        if category == .recycleBin { return category.rawValue + ":bin" }
        if [.androidEmulators, .androidImages, .unrealEngines, .aiModels].contains(category), let place = paths.first {
            return category.rawValue + ":" + place.lowercased()
        }
        // What a program still uses stands beside the rest of its project, under the same name (T256).
        if category == .claudeChats, use.fact?.saysItRuns == true, let place = paths.first { return category.rawValue + ":" + place.lowercased() }
        if case .plain(let name) = label { return category.rawValue + ":" + name }
        return id
    }

    /// Whether the row can carry a tick: a large file a running program has open cannot move now (Windows refuses), so
    /// its row shows a lock (T97).
    public var canTick: Bool { large.map { $0.openIn.isEmpty } ?? true }

    public init(category: WinDiskCategory, label: DiskLabel, paths: [String], bytes: UInt64?, ticked: Bool,
                large: WinLargeFile? = nil, use: DiskUse = .unknown, folder: String? = nil) {
        self.category = category; self.label = label; self.paths = paths; self.bytes = bytes; self.ticked = ticked
        self.large = large; self.use = use; self.folder = folder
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
        let ticked = groups.flatMap(\.items).filter { $0.category.isRebuiltCache && isTicked($0) }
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

    /// Temp entries never offered as such, whatever their age: `claude` holds the running Claude sessions' scratchpads, and the emulator's files have their own row (`emulatorTemp`).
    static let tempKept: Set<String> = ["claude", "androidemulator"]
    /// By its name alone, so that nobody walks through it first: Claude's folder, 33,000 files, was read to its end at each scan and then passed over (T260).
    public static func tempIsKept(_ name: String) -> Bool { tempKept.contains(name.lowercased()) }

    /// The roots whose children may go. `local` is `%LOCALAPPDATA%`, `home` is `%USERPROFILE%`, `programData` is
    /// `%ProgramData%`, each without a trailing backslash; the Launcher's vault, the one root outside the owner's folders,
    /// is a root only when `programData` is known. `aiStores`: the model stores read this time, moved ones included
    /// (T109); nil = the defaults. Each engine version's crash folder is a root too, read from the path itself
    /// (`engineCrashes`).
    public static func roots(local: String, home: String, programData: String? = nil,
                             aiStores: WinAIModels.Stores? = nil) -> [(category: WinDiskCategory, path: String)] {
        [(.temp, local + "\\Temp"),
         (.npm, local + "\\npm-cache\\_cacache"),
         (.uv, local + "\\uv\\cache"),
         (.pip, local + "\\pip\\Cache"),
         (.huggingFace, home + "\\.cache\\huggingface\\hub"),
         (.androidImages, androidSystemImages(local: local)),
         (.crashDumps, local + "\\CrashDumps"),
         (.crashReports, launcherCrashes(local: local)),
         (.steamWebCache, local + "\\Steam\\htmlcache"),
         (.nvidiaShaders, local + "\\NVIDIA\\DXCache"),
         (.nvidiaShaders, local + "\\NVIDIA\\GLCache"),
         (.unrealDDC, local + "\\UnrealEngine\\Common\\DerivedDataCache"),
         (.unrealDDC, unrealZen(local: local))]
            + devCacheRoots(local: local, home: home, programData: programData).map { (WinDiskCategory.devCaches, $0.path) }
            // T103: the model stores' folders; their rows are read by `AIModelFolders`, not as one cache each.
            + WinAIModels.roots(local: local, home: home, stores: aiStores).map { (WinDiskCategory.aiModels, $0) }
    }

    /// Whether a Temp entry is offered: old enough by its newest change inside, and not one that is kept. An entry
    /// whose age could not be read (`newestChange` nil) is not offered: unknown is not old.
    public static func tempOffered(name: String, newestChange: Date?, now: Date) -> Bool {
        guard !tempIsKept(name), let newest = newestChange else { return false }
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
                                   programData: String? = nil, aiStores: WinAIModels.Stores? = nil) -> Bool {
        guard isPlainPath(path), isPlainPath(resolved) else { return false }
        // As one thing, and never where a link leads.
        if path.lowercased() == gradleTemp(home: home).lowercased() { return resolved.lowercased() == path.lowercased() }
        // A file right in the emulator's place, never the place itself, and never where a link leads.
        if let file = relative(path, to: emulatorTemp(local: local)) { return !file.contains("\\") && resolved.lowercased() == path.lowercased() }
        let crashes = engineCrashes(of: path, local: local).map { [(category: WinDiskCategory.crashReports, path: $0)] } ?? []
        for root in roots(local: local, home: home, programData: programData, aiStores: aiStores) + crashes {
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

    /// A cache root's fact: one of its programs running (`holders`, by its plain name), else the newest change inside
    /// what the row offers; nil when neither was read. The Recycle Bin's rows are already deleted (`inTheTrash`).
    public static func useFact(_ category: WinDiskCategory, root: String = "", newest: Date?, running: Set<String>) -> DiskUseFact? {
        if category == .recycleBin { return .inTheTrash }
        if let program = holders(category, root: root).first(where: running.contains) { return .running(program) }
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

    /// Whether the cache's tool hard-links its files into projects (uv by default on Windows, pnpm always): removing the
    /// cache frees only the files no project holds (T202, G2-6). An environment uv made in a chat's folder is the other end of such links (T256).
    public static func hardLinks(_ category: WinDiskCategory, root: String) -> Bool {
        category == .uv || category == .claudeChats || (category == .devCaches && root.lowercased().hasSuffix("\\pnpm\\store"))
    }

    /// The ticks after a clean-up: a row that went is no longer ticked; one that failed stays, to be tried again. A
    /// Your folders row is kept even emptied, under the same key, so its tick stayed: days later a clean-up of another
    /// row took the folder's new contents too, which the owner had not ticked (T202, G2-4).
    public static func ticksAfterCleanUp(_ ticked: Set<String>, cleaned: [WinDiskItem], failed: Set<String>) -> Set<String> {
        ticked.subtracting(cleaned.map(\.tickKey).filter { !failed.contains($0) })
    }

    /// The ticks after a category is scanned again (the Mac's `DiskRules.ticks`, T206). A row seen before keeps the owner's own tick
    /// or untick; only a new one takes the scan's. A tick the scan had set goes when the scan would not set it any more (in use by
    /// now), and the Recycle Bin keeps its tick only while it holds the same: after a clean-up it holds what was just moved there,
    /// and the next press would have emptied that for good.
    /// - seen: each row as it was last read, by its `tickKey`.
    public static func ticks(_ ticked: Set<String>, rescanned g: WinDiskGroup, seen: [String: WinDiskItem]) -> Set<String> {
        var out = ticked
        for i in g.items {
            guard let was = seen[i.tickKey] else { if i.ticked { out.insert(i.tickKey) }; continue }
            let changed = i.category == .recycleBin && (was.label != i.label || was.bytes != i.bytes)
            if changed || (was.ticked && !i.ticked) { out.remove(i.tickKey) }
        }
        return out
    }

    /// The rows as each was last read, after a category is scanned again: one that is gone is a new row when it comes back (the Mac's `ticks(before:)`). Kept for
    /// as long as Steinra ran, a cache cleaned once was never ticked by itself again (T223, B11). A category that could not be read says nothing of what is gone.
    public static func seen(_ before: [String: WinDiskItem], rescanned g: WinDiskGroup) -> [String: WinDiskItem] {
        var out = g.note?.unread == true ? before : before.filter { $0.value.category != g.category }
        for item in g.items { out[item.tickKey] = item }
        return out
    }

    /// `DiskUseRules.lastChange`, one rule for both systems.
    public static func lastChange(_ newest: Date?, unread: Bool, now: Date) -> Date? { DiskUseRules.lastChange(newest, unread: unread, now: now) }

    /// The rows as each was last read, after a clean-up: one that went is a new row when it is back (T223, B11). What stayed is the old one still: a bin that was
    /// not emptied loses its tick by what it held, or the next press took for good what this one has just moved into it.
    public static func seenAfterCleanUp(_ seen: [String: WinDiskItem], cleaned: [WinDiskItem], failed: Set<String>) -> [String: WinDiskItem] {
        let went = Set(cleaned.map(\.tickKey)).subtracting(failed)
        return seen.filter { !went.contains($0.key) }
    }

    /// `DiskUseRules.isUsedSince`, one rule for both systems.
    public static func isUsedSince(_ said: DiskUseFact?, now: DiskUseFact?) -> Bool { DiskUseRules.isUsedSince(said, now: now) }

    /// The large files that lie in none of his own folders (Your folders), whose rows count what is in them (the Mac's `OldFiles.outside`).
    public static func outside(_ own: [String], _ items: [WinDiskItem]) -> [WinDiskItem] {
        items.filter { file in !own.contains { folder in file.paths.contains { relative($0, to: folder.hasSuffix("\\") ? String(folder.dropLast()) : folder) != nil } } }
    }

    /// The rows Clean up selected asks about a second time (T177, the Mac's T136: rows in use may go too, after a
    /// question naming why each is in use). An unknown use is not asked: it is never ticked by itself and its row
    /// already says it could not be read.
    public static func inUse(_ items: [WinDiskItem]) -> [WinDiskItem] {
        items.filter { DiskUseRules.side($0.use.state) == .inUse }
    }

    /// The sizes on each side of the page's split (an unknown size stays unknown).
    public static func split(_ items: [WinDiskItem]) -> [DiskUseSide: [UInt64?]] {
        Dictionary(grouping: items, by: { DiskUseRules.side($0.use.state) }).mapValues { $0.map(\.bytes) }
    }
}
