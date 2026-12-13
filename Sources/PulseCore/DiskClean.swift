import Foundation

/// M4 disk cleanup (owner's first message, feature 5): only these categories, never project files, never a render folder
/// without a `FINISHED` file; everything to the Trash where macOS allows it. This file decides WHAT may go; it touches
/// nothing.
public enum DiskCategory: String, Sendable, CaseIterable, Identifiable {
    case derivedData, archives, simulators, deviceSupport, huggingFace
    /// The models Ollama, Docker, LM Studio, GPT4All and Whisper downloaded (T72, `AIModels`), beside Hugging Face's.
    case aiModels
    case pip, npm, homebrew, appCaches, renders, snapshots, trash
    /// The owner's own large files nothing has opened for months (T45): last, apart from the caches and builds.
    case oldFiles
    public var id: String { rawValue }

    // The category's name, what it is and what deleting it costs are words: PulseText writes them (`DiskWords`).

    // What is ticked after a scan follows each row's use, not the category alone: `DiskUseRules.ticked` (T73).

    /// The caches the tool or app rebuilds by itself — the ones the weekly report's cleanup idea names (`ideaCachesWhat`).
    public var isRebuiltCache: Bool { [.derivedData, .pip, .npm, .homebrew, .appCaches].contains(self) }

    /// Removal that cannot go to the Trash — asks a second time.
    public var permanent: Bool { self == .simulators || self == .snapshots || self == .trash }
}

public struct DiskItem: Sendable, Equatable, Identifiable, Hashable {
    public var category: DiskCategory
    /// A path; for a simulator its UDID; for a snapshot its date name.
    public var target: String
    public var label: DiskLabel
    /// What removing it touches: the item's own path, or every child of a cache root (the root itself stays).
    /// Empty for a simulator and a snapshot, which are removed by `simctl` / `tmutil` through `target`.
    public var paths: [String]
    /// nil = not measured (a snapshot's size is not public).
    public var bytes: UInt64?
    public var ticked: Bool
    public var warning: DiskWarning?
    /// Whether it is still in use, and the fact that says so (T73).
    public var use: DiskUse
    public var id: String { category.rawValue + ":" + target }
    public init(category: DiskCategory, target: String, label: DiskLabel, paths: [String], bytes: UInt64?, ticked: Bool,
                warning: DiskWarning? = nil, use: DiskUse = .unknown) {
        self.category = category; self.target = target; self.label = label; self.paths = paths; self.bytes = bytes
        self.ticked = ticked; self.warning = warning; self.use = use
    }
}

/// What a row is called, as facts; PulseText writes the words (shared-brain §8: a data layer returns facts). A name
/// from the disk — a folder, a model, a cache path — is `.plain`, and so is a string literal (tests write rows so).
public enum DiskLabel: Sendable, Hashable, ExpressibleByStringLiteral {
    case plain(String)
    /// An `Archives/<date>` folder holding no archive.
    case emptyArchiveDay(String)
    case simulator(name: String, runtime: String, runtimeMissing: Bool)
    /// A local Time Machine snapshot, by its date name.
    case snapshot(String)
    /// The Trash as one row: how many entries it holds.
    case trashEntries(Int)
    /// The hub's shared files no downloaded model links to any more, as one row: how many there are.
    case huggingFaceUnused(Int)
    /// One of the owner's old large files (T45): its path as the page shows it (~/…). When it was last touched is the
    /// row's use line (`DiskUseFact.opened`, T73), not the label.
    case oldFile(path: String)
    public init(stringLiteral value: String) { self = .plain(value) }
}

/// What to know before ticking a row.
public enum DiskWarning: Sendable, Hashable {
    /// TRELLIS weights: the owner's picture-to-3D pipeline runs on them, and getting them back is a long download.
    case pictureTo3D
}

/// Why a category is empty, or what to know before ticking in it (`DiskGroup.note`).
public enum DiskNote: Sendable, Hashable {
    case xcodeOpen, nothingCached, noSimulators, simulatorsUnread, snapshotsUnread, noSnapshots, snapshotSizesUnknown
    case trashPrivate, trashEmpty, noFinishedRenders
    /// A folder of the category exists but could not be listed (permissions): what it holds is unknown.
    case folderUnread
    /// Which old-files scan the section holds (T45): what it walked and how old a file must be.
    case oldFiles(OldFiles.Depth)

    /// The category could not be read, wholly or in part: its size is unknown, not zero.
    public var unread: Bool { [.simulatorsUnread, .snapshotsUnread, .trashPrivate, .folderUnread].contains(self) }
}

/// Why one row was not removed (`DiskProbe.remove`), as facts.
public enum DiskProblem: Sendable, Equatable {
    case notASimulator, notASnapshot
    case notInTheTrash(String), outsideTheSafeFolders(String)
    /// An old file opened, read or changed (or no longer a plain large file) between the scan and the click.
    case touchedSinceTheScan(String)
    /// macOS or a tool said no.
    case refused(Refusal)
}

public struct DiskFailure: Sendable, Equatable {
    public var label: DiskLabel
    public var problems: [DiskProblem]
    public init(label: DiskLabel, problems: [DiskProblem]) { self.label = label; self.problems = problems }
}

public enum DiskRules {
    /// Folders whose children may be moved to the Trash by the disk cleanup — never the folder itself, never anything
    /// outside. Project folders appear only through `renders`, and only for a folder holding `FINISHED`.
    /// `aiStores`: the AI model stores read this time, moved ones included (T124); nil = the defaults.
    public static func roots(home: String, aiStores: AIModels.Stores? = nil) -> [String] {
        let dev = home + "/Library/Developer"
        return [dev + "/Xcode/DerivedData", dev + "/Xcode/Archives", dev + "/Xcode/iOS DeviceSupport",
                dev + "/Xcode/watchOS DeviceSupport", dev + "/Xcode/macOS DeviceSupport", dev + "/Xcode/tvOS DeviceSupport",
                home + "/.cache/huggingface/hub", home + "/Library/Caches/pip", home + "/.npm/_cacache",
                home + "/Library/Caches/Homebrew", home + "/Library/Caches/org.blenderfoundation.blender",
                home + "/Library/Application Support/Epic/UnrealEngine/Common/DerivedDataCache",
                home + "/Library/Caches/com.epicgames.UnrealEngine"] + AIModels.roots(home: home, stores: aiStores)
    }

    /// The guard every path passes right before it is moved. A render folder is allowed only under ~/Desktop/Projects,
    /// only with its `FINISHED` file, and never the project folder itself (it must sit at least two levels below it).
    public static func isRemovable(_ path: String, home: String, hasFinishedFile: (String) -> Bool,
                                   aiStores: AIModels.Stores? = nil,
                                   resolve: (String) -> String = { ($0 as NSString).resolvingSymlinksInPath }) -> Bool {
        // Only plain absolute paths: "root//" or "root/" would name the root itself once something normalises them.
        guard path.hasPrefix("/"), !path.contains("//"), !path.hasSuffix("/"),
              !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return false }
        let real = resolve(path)
        for root in roots(home: home, aiStores: aiStores) {
            let r = root + "/"
            if path.hasPrefix(r), path.count > r.count, real.hasPrefix(r) || real.hasPrefix(resolve(root) + "/") { return true }
        }
        let projects = home + "/Desktop/Projects/"
        if path.hasPrefix(projects), real.hasPrefix(projects) {
            // Both the written and the real path must sit two levels down: a link at Film/out pointing to the Game
            // project folder is two levels deep only as written.
            func depth(_ p: String) -> Int { p.dropFirst(projects.count).split(separator: "/").count }
            return depth(path) >= 2 && depth(real) >= 2 && hasFinishedFile(path)
        }
        return false
    }

    /// After an archive went to the Trash: its `Archives/<date>` folder, when nothing but `.DS_Store` is left in it
    /// (`left` lists what remains, `.DS_Store` already dropped). Xcode never removes these, so without this every
    /// cleanup left a row of empty date folders (owner 2026-11-14, T17). Any other parent, or one still holding
    /// something, → nil.
    public static func emptiedArchiveDay(of archive: String, home: String, left: [String]) -> String? {
        let day = (archive as NSString).deletingLastPathComponent
        let archives = home + "/Library/Developer/Xcode/Archives"
        guard (day as NSString).deletingLastPathComponent == archives, day.count > archives.count + 1,
              left.allSatisfy({ ($0 as NSString).lastPathComponent == ".DS_Store" }) else { return nil }
        return day
    }

    /// Emptying the Trash erases only its direct children — never ~/.Trash itself, never something reached through it.
    public static func isTrashChild(_ path: String, home: String) -> Bool {
        let trash = home + "/.Trash/"
        guard path.hasPrefix(trash), !path.contains("//"), !path.hasSuffix("/") else { return false }
        let name = path.dropFirst(trash.count)
        return !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    /// `tmutil deletelocalsnapshots` takes the date only in this shape; anything else never reaches a command line.
    public static func isSnapshotDate(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.map(\.count) == [4, 2, 2, 6] && parts.allSatisfy { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    /// "models--Qwen--Qwen2.5-0.5B-Instruct" → "Qwen/Qwen2.5-0.5B-Instruct"; other cache entries → nil.
    public static func huggingFaceName(_ dir: String) -> String? {
        for prefix in ["models--", "datasets--", "spaces--"] where dir.hasPrefix(prefix) {
            return dir.dropFirst(prefix.count).replacingOccurrences(of: "--", with: "/")
        }
        return nil
    }

    /// The hub's shared store, `hub/blobs/<2 hex>/<sha256>` (marked by `.huggingface-shared-blobs`): newer
    /// huggingface_hub keeps each large file once there and links a model's `blobs/<sha>` and `snapshots/…` to it. Measured
    /// 2026-11-21: Qwen's folder held 11 MB and linked to its 988 MB weights there, so its row read 11 MB and moving
    /// it to the Trash left the 988 MB behind. Given each model folder's shared files (what its links resolve to),
    /// this returns the ones only that model links to — they go with it; one another model also links to stays,
    /// since taking it would break that model. Ollama's and Docker's blobs follow the same rule (T72).
    public static func ownShared(_ links: [String: Set<String>]) -> [String: [String]] {
        var users: [String: Int] = [:]
        for set in links.values { for f in set { users[f, default: 0] += 1 } }
        return links.mapValues { $0.filter { users[$0] == 1 }.sorted() }
    }

    /// The shared store's files no model links to any more, one group per file they belong to (the file, its `.refs`,
    /// its `.lock`), each sorted. They are left when a model folder went without its shared files — removed by hand, or by
    /// Steinra before T45 — and nothing lists them, so they sit there unseen (measured 2026-11-21: nine `.refs`/`.lock`
    /// pairs of TRELLIS models no longer downloaded). A group with a `.incomplete` file or any file changed in the last
    /// day is a download in progress and stays. `files` are the store's files (not its hidden marker); `changed` gives
    /// each one's last change.
    public static func huggingFaceUnused(_ files: [String], linked: Set<String>, changed: (String) -> Date?,
                                         now: Date) -> [[String]] {
        func base(_ f: String) -> String {
            for s in [".refs", ".lock", ".incomplete"] where f.hasSuffix(s) { return String(f.dropLast(s.count)) }
            return f
        }
        let groups = Dictionary(grouping: files.filter { !($0 as NSString).lastPathComponent.hasPrefix(".") }, by: base)
        return groups.filter { b, fs in
            !linked.contains(b) && !fs.contains { $0.hasSuffix(".incomplete") }
                && fs.allSatisfy { f in changed(f).map { now.timeIntervalSince($0) > 86_400 } ?? false }
        }
        .values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// TRELLIS weights are what the owner's picture-to-3D pipeline runs on; downloading them again takes long.
    public static func huggingFaceWarning(_ name: String) -> DiskWarning? {
        name.localizedCaseInsensitiveContains("trellis") ? .pictureTo3D : nil
    }

    /// "Turquoise-aftmaatipfbbzrbjbdiahsafdszy" → "Turquoise": Xcode adds a dash and 28 lowercase letters to each
    /// project's folder. Shared folders (ModuleCache.noindex …) have no hash and keep their name.
    public static func derivedDataName(_ dir: String) -> String {
        guard let dash = dir.lastIndex(of: "-") else { return dir }
        let hash = dir[dir.index(after: dash)...]
        guard hash.count == 28, hash.allSatisfy({ $0 >= "a" && $0 <= "z" }), dash > dir.startIndex else { return dir }
        return String(dir[..<dash])
    }

    /// `tmutil listlocalsnapshots /` lines: "com.apple.TimeMachine.2026-11-12-010203.local" → its date "2026-11-12-010203".
    public static func snapshotDates(_ text: String) -> [String] {
        text.split(separator: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("com.apple.TimeMachine."), t.hasSuffix(".local") else { return nil }
            let date = t.dropFirst("com.apple.TimeMachine.".count).dropLast(".local".count)
            return isSnapshotDate(String(date)) ? String(date) : nil
        }
    }

    public struct Simulator: Sendable, Equatable {
        public var udid: String
        public var name: String
        public var runtime: String
        public var available: Bool
        public var dataPath: String
        public var lastBooted: String?
        public var booted: Bool = false
    }

    /// `xcrun simctl list devices -j`.
    public static func simulators(json: Data) -> [Simulator] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let devices = root["devices"] as? [String: [[String: Any]]] else { return [] }
        return devices.flatMap { runtime, list in
            list.compactMap { d in
                guard let udid = d["udid"] as? String, UUID(uuidString: udid) != nil else { return nil }
                let rt = runtimeName(runtime)
                return Simulator(udid: udid, name: d["name"] as? String ?? "?", runtime: rt,
                                 available: d["isAvailable"] as? Bool ?? false, dataPath: d["dataPath"] as? String ?? "",
                                 lastBooted: d["lastBootedAt"] as? String, booted: d["state"] as? String == "Booted")
            }
        }
        .sorted { ($0.runtime, $0.name) < ($1.runtime, $1.name) }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-18-2" → "iOS 18.2".
    static func runtimeName(_ id: String) -> String {
        let parts = (id.split(separator: ".").last.map(String.init) ?? id).split(separator: "-")
        guard let os = parts.first else { return id }
        return parts.count > 1 ? os + " " + parts.dropFirst().joined(separator: ".") : String(os)
    }

    /// The ticks after a category is scanned again (Scan again, or the rescan after a removal): an item seen before
    /// keeps the owner's tick or untick; only a new item takes the category's default. Re-ticking by default put a
    /// DerivedData folder the owner had unticked back into the next "Clean up selected".
    public static func ticks(_ ticked: Set<String>, rescanned g: DiskGroup, seenBefore: Set<String>) -> Set<String> {
        var out = ticked.subtracting(seenBefore)
        for i in g.items where seenBefore.contains(i.id) ? ticked.contains(i.id) : i.ticked { out.insert(i.id) }
        return out
    }
}

/// One category's scan result. `note` says why it is empty or what to know before ticking (Xcode open, Trash hidden).
public struct DiskGroup: Sendable, Equatable {
    public var category: DiskCategory
    public var items: [DiskItem]
    public var note: DiskNote?
    public init(category: DiskCategory, items: [DiskItem], note: DiskNote? = nil) {
        self.category = category; self.items = items; self.note = note
    }
    /// nil when any item's size is unknown (snapshots), or the category could not be read (a private Trash, simctl or
    /// tmutil silent), so a total never pretends to be complete. An unread category once summed to 0: its section said
    /// "Zero KB" and the weekly scan record held 0, so the next readable scan showed the Trash "grown" by all it held.
    public var bytes: UInt64? {
        if note?.unread == true { return nil }
        return items.reduce(Optional<UInt64>(0)) { acc, i in acc.flatMap { a in i.bytes.map { a + $0 } } }
    }
}
