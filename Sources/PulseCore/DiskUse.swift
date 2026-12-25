import Foundation

/// T73 (owner 2026-11-22, DECISIONS): every disk cleanup row says whether it is still in use, from one fact read at the
/// scan, and the default ticks follow that instead of the category alone. Before this a scan said "179 GB found, 77 GB
/// selected" and no row said which of them was still used. This file turns facts into a state; it reads nothing.
public enum DiskUseFact: Sendable, Hashable {
    // What it belongs to is gone.
    /// A DerivedData folder whose project (the workspace Xcode wrote into its info.plist) is no longer on the disk.
    case projectGone
    /// A simulator whose runtime is no longer installed.
    case runtimeGone
    /// A device support folder for an OS version no paired device runs.
    case noDeviceRunsIt
    /// The Hugging Face hub's shared files no downloaded model links to.
    case noModelUsesThem
    /// Already in the Trash.
    case inTheTrash
    /// An empty folder (an `Archives/<date>` folder whose archives went).
    case emptyFolder
    /// T135: an Android system image no emulator (AVD) names.
    case noEmulatorUsesIt
    /// T256: what chats of a project left in Claude's temporary folder, while none of that project runs; when it was last used.
    case chatsClosed(Date)

    // In use now, whatever the dates say.
    /// The app that fills this cache runs now (its name).
    case running(String)
    case simulatorRunning
    /// A paired device runs exactly this version (the device's name).
    case deviceRunsIt(String)
    /// The newest archive of its app: the one its crash reports are read with.
    case newestArchive(Date)
    /// T135: the emulators (AVDs) that run this Android system image, by name.
    case emulatorsUseIt([String])
    /// T135: the Unreal projects made with this engine version, by name.
    case projectsUseIt([String])
    /// T256: what earlier conversations of a project left there, while these chats of it run: they may come back to it.
    case chatsOpen([String], Date)

    // Dated: in use while the date is recent, not used after `DiskUseRules.notUsedDays`.
    /// DerivedData: the last build of its project (Xcode's LastAccessedDate).
    case built(Date)
    /// A simulator's last start.
    case started(Date)
    /// A simulator never started since it was made (the date it was made).
    case neverStarted(Date)
    /// A model's files were last read (loaded).
    case loaded(Date)
    /// A cache was last written, or its app last opened, whichever is newer.
    case used(Date)
    /// One of the owner's old files was last opened, read or changed.
    case opened(Date)
    /// An older archive of its app.
    case archived(Date)
    /// A render folder's FINISHED file was written.
    case finished(Date)

    /// The row said that it runs now, and so did the question he answered.
    public var saysItRuns: Bool {
        switch self {
        case .running, .simulatorRunning: true
        default: false
        }
    }

    /// The date the fact carries, when it carries one.
    public var date: Date? {
        switch self {
        case .newestArchive(let d), .built(let d), .started(let d), .neverStarted(let d), .loaded(let d), .used(let d),
             .opened(let d), .archived(let d), .finished(let d), .chatsClosed(let d), .chatsOpen(_, let d): d
        default: nil
        }
    }
}

public enum DiskUseState: Sendable, Hashable {
    /// What it belongs to is gone: its project, its runtime, every device that ran this version.
    case leftover
    /// Not used for `days` days, at least `DiskUseRules.notUsedDays`.
    case notUsed(days: Int)
    /// No fact could be read: unknown is never "not used".
    case unknown
    case inUse
}

/// A row's use: the fact read at the scan and the state it gives.
public struct DiskUse: Sendable, Hashable {
    public var fact: DiskUseFact?
    public var state: DiskUseState
    public init(_ fact: DiskUseFact?, now: Date) {
        self.fact = fact; self.state = DiskUseRules.state(fact, now: now)
    }
    public static let unknown = DiskUse(nil, now: .distantPast)
}

/// A question Clean up disk asks after its first confirmation (`DiskUseRules.asksAfterFirst`).
public enum DiskAsk: Sendable, Hashable {
    case inUse, permanent
}

/// The three parts the page's total is split into.
public enum DiskUseSide: Sendable, Hashable, CaseIterable {
    case notInUse, inUse, unknown
}

public enum DiskUseRules {
    /// The owner's bands (2026-11-22: "14, 30, 90, 120 days, all of them"), longest first. Below the shortest a row is
    /// in use.
    public static let bands = [120, 90, 30, 14]
    public static var notUsedDays: Int { bands.last! }

    public static func state(_ fact: DiskUseFact?, now: Date) -> DiskUseState {
        guard let fact else { return .unknown }
        switch fact {
        case .projectGone, .runtimeGone, .noDeviceRunsIt, .noModelUsesThem, .inTheTrash, .emptyFolder, .noEmulatorUsesIt, .chatsClosed:
            return .leftover
        case .running, .simulatorRunning, .deviceRunsIt, .newestArchive, .emulatorsUseIt, .projectsUseIt, .chatsOpen: return .inUse
        default:
            // A date in the future (a clock set back, a copied file) is not a reason to call it unused.
            guard let d = fact.date else { return .unknown }
            let days = Int(now.timeIntervalSince(d) / 86_400)
            return days >= notUsedDays ? .notUsed(days: days) : .inUse
        }
    }

    /// The band a row's chip names: the longest the days reach. nil below the shortest.
    public static func band(_ days: Int) -> Int? { bands.first { days >= $0 } }

    public static func side(_ s: DiskUseState) -> DiskUseSide {
        switch s {
        case .leftover, .notUsed: .notInUse
        case .inUse: .inUse
        case .unknown: .unknown
        }
    }

    /// The sizes on each side of the split, for `DiskWords.total` (an unknown size stays unknown).
    public static func split(_ items: [DiskItem]) -> [DiskUseSide: [UInt64?]] {
        Dictionary(grouping: items, by: { side($0.use.state) }).mapValues { $0.map(\.bytes) }
    }

    /// Ticked after a scan (owner 2026-11-22: leftovers and what is not used). Never ticked, whatever their state: the
    /// owner's own files and renders, archives (their debug symbols cannot be made again), snapshots and the Trash
    /// (deleted for good); a simulator only when its runtime is gone, since deleting one is for good and it may hold a
    /// sample install for store screenshots; a local AI model; and never a row carrying a warning.
    public static func ticked(_ c: DiskCategory, _ use: DiskUse, warning: DiskWarning? = nil) -> Bool {
        guard warning == nil else { return false }
        switch c {
        // A local AI model (T72) is a long download to get back (gemma4:26b, 18.6 GB): the owner ticks it himself.
        // T137: what lies in a folder the owner added is his; nothing tells whether it is still wanted.
        // T140: an emulator holds its installed apps and sign-ins, which do not come back (owner 2026-12-15: never ticked).
        // T256: a closed chat may have left the only copy of something there. Asked on 2026-12-23, two chats of four found one: a finished film, a saved game.
        // T306: macOS's crash symbols are macOS's own, and deleting them is for good.
        case .archives, .oldFiles, .renders, .snapshots, .trash, .aiModels, .ownFolders, .androidEmulators, .claudeChats, .crashSymbols: return false
        case .simulators: return use.state == .leftover
        // T135 (owner 2026-12-15: unticked unless the use rules say unused): an engine version is ticked only when no
        // project names it and its own data folder was not written for weeks; it goes to the Trash, not for good.
        case .derivedData, .deviceSupport, .huggingFace, .pip, .npm, .homebrew, .appCaches, .crashReports,
             .androidImages, .unrealEngines, .devCaches, .libraryCaches:
            return side(use.state) == .notInUse
        }
    }

    /// The newest change a look saw, where it says anything. One that could not list everything may have missed a newer one: only a change that is recent by itself counts
    /// then, or a cache read in part was "not used" and ticked (T223, B10; on the Mac T242).
    public static func lastChange(_ newest: Date?, unread: Bool, now: Date) -> Date? {
        guard unread, let newest else { return newest }
        return now.timeIntervalSince(newest) < Double(notUsedDays) * 86_400 ? newest : nil
    }

    /// Whether a section's sizes still stand when its rows go: what went is counted by them. The page keeps a list for days, and a cache its own tool had emptied meanwhile was
    /// "5 GB moved to the Trash" (T242).
    /// - readAt: nil when nobody said.
    public static func sizesStand(readAt: Date?, now: Date) -> Bool { readAt?.isWithin(600, of: now) ?? true }

    /// Whether a row may not go on what it said any more: something uses it by now, or nobody can say, and the row did not say that. The scan and the move ask the same
    /// facts; the move had only asked what it found, and dropped "could not be read" (T223, B4; on the Mac T242).
    public static func isUsedSince(_ said: DiskUseFact?, now: DiskUseFact?) -> Bool {
        func uses(_ fact: DiskUseFact?) -> Bool { switch fact { case .projectsUseIt?, .emulatorsUseIt?: true; default: false } }
        if uses(said) { return false }
        return uses(now) || (now == nil && said != nil)
    }

    /// The questions after the first confirmation, in order (T136, owner 2026-12-15: rows in use may go too). The ticked
    /// rows still in use are asked about again, each named with why it is in use, before the rows that cannot go to
    /// the Trash; a row both in use and permanent (a booted simulator) is named in both. An unknown use is not asked:
    /// it is never ticked by itself and its row already says it could not be read.
    public static func asksAfterFirst(_ chosen: [DiskItem]) -> [DiskAsk] {
        var asks: [DiskAsk] = []
        if !inUse(chosen).isEmpty { asks.append(.inUse) }
        if chosen.contains(where: { $0.category.permanent }) { asks.append(.permanent) }
        return asks
    }

    /// The question after `ask`, nil when it was the last (then the rows go).
    public static func ask(after ask: DiskAsk, _ asks: [DiskAsk]) -> DiskAsk? {
        guard let i = asks.firstIndex(of: ask), i + 1 < asks.count else { return nil }
        return asks[i + 1]
    }

    public static func inUse(_ items: [DiskItem]) -> [DiskItem] { items.filter { side($0.use.state) == .inUse } }

    /// Where a state sorts: leftovers, then not used by days (longest first), then unknown, then in use. Windows' rows
    /// sort by it too (T103).
    public static func rank(_ s: DiskUseState) -> (Int, Int) {
        switch s {
        case .leftover: (0, 0)
        case .notUsed(let d): (1, -d)
        case .unknown: (2, 0)
        case .inUse: (3, 0)
        }
    }

    /// A section's rows, longest unused first (owner 2026-11-22: "sort from the longest unused"): leftovers, then not
    /// used by days, then unknown, then in use; the larger first within each.
    public static func ordered(_ items: [DiskItem]) -> [DiskItem] {
        items.enumerated().sorted { a, b in
            let ra = rank(a.element.use.state), rb = rank(b.element.use.state)
            if ra != rb { return ra < rb }
            let sa = a.element.bytes ?? 0, sb = b.element.bytes ?? 0
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: facts from what the probe read

    /// A DerivedData folder: its project gone → leftover; otherwise its last build. `workspace` is info.plist's
    /// WorkspacePath (nil for Xcode's shared folders, which have none, and they fall back to `changed`). A project on a
    /// disk that is not mounted is unknown, never gone.
    public static func derivedData(workspace: String?, lastBuilt: Date?, changed: Date?,
                                   exists: (String) -> Bool) -> DiskUseFact? {
        guard let workspace, !workspace.isEmpty else { return changed.map(DiskUseFact.used) }
        if exists(workspace) { return lastBuilt.map(DiskUseFact.built) ?? changed.map(DiskUseFact.used) }
        return isOnAbsentDisk(workspace, exists: exists) ? nil : .projectGone
    }

    /// Whether a path lies on a disk that is not connected now: what is there is unknown, never gone.
    public static func isOnAbsentDisk(_ path: String, exists: (String) -> Bool) -> Bool {
        let parts = path.split(separator: "/")
        return parts.first == "Volumes" && parts.count > 1 && !exists("/Volumes/" + parts[1])
    }

    /// A simulator: booted → in use; runtime gone → leftover, which only the list of runtimes can say: a simulator is as
    /// "unavailable" while its runtime is being verified or an older Xcode is selected, and it was ticked to be deleted for good
    /// with its apps (T206); otherwise its last start (the newer of simctl's
    /// lastBootedAt and the boot's own syslog.pid — simctl leaves lastBootedAt out for most devices, measured
    /// 2026-11-22: 36 of 36), and never started → the date it was made.
    /// - runtimes: every runtime there is (`DiskRules.runtimeIDs`); nil when that list was not read.
    public static func simulator(_ s: DiskRules.Simulator, bootFile: Date?, made: Date?, runtimes: Set<String>?) -> DiskUseFact? {
        if s.booted { return .simulatorRunning }
        if !s.available { return runtimes.map { $0.contains(s.runtimeID) } == false ? .runtimeGone : nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let simctl = s.lastBooted.flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        if let last = [simctl, bootFile].compactMap({ $0 }).max() { return .started(last) }
        return made.map(DiskUseFact.neverStarted)
    }

    /// Xcode archives: per app (bundle id), the newest is in use, the others dated by when they were made. An archive
    /// whose plist could not be read is unknown.
    public static func archives(_ list: [(id: String, bundleID: String?, made: Date?)]) -> [String: DiskUseFact] {
        var newest: [String: Date] = [:]
        for a in list { if let b = a.bundleID, let d = a.made, d > newest[b] ?? .distantPast { newest[b] = d } }
        var out: [String: DiskUseFact] = [:]
        for a in list {
            guard let b = a.bundleID, let d = a.made else { continue }
            out[a.id] = d == newest[b] ? .newestArchive(d) : .archived(d)
        }
        return out
    }

    /// A paired device as `xcrun devicectl list devices --json-output` lists it.
    public struct Device: Sendable, Equatable {
        public var name: String
        /// "iOS", "watchOS"…, as the device support folders are named.
        public var platform: String
        /// "iPhone18,5"
        public var model: String
        /// "27.2.1"; "" when devicectl does not say.
        public var version: String
        public init(name: String, platform: String, model: String, version: String) {
            self.name = name; self.platform = platform; self.model = model; self.version = version
        }
    }

    /// devicectl's JSON (`result.devices`); nil when it is not that shape, so the device support rows read unknown.
    public static func devices(json: Data) -> [Device]? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let list = (root["result"] as? [String: Any])?["devices"] as? [[String: Any]] else { return nil }
        return list.compactMap { d in
            let p = d["deviceProperties"] as? [String: Any] ?? [:], h = d["hardwareProperties"] as? [String: Any] ?? [:]
            // Neither a version nor a model: nothing any folder could be matched with.
            guard let platform = h["platform"] as? String, p["osVersionNumber"] is String || h["productType"] is String else { return nil }
            let version = p["osVersionNumber"] as? String ?? ""
            return Device(name: p["name"] as? String ?? h["marketingName"] as? String ?? "?", platform: platform,
                          model: h["productType"] as? String ?? "", version: version)
        }
    }

    /// A device support folder, "<model> <version> (<build>)" or "<version> (<build>)", under `<platform> DeviceSupport`:
    /// in use while a paired device of that platform (and model, when the name has one) runs exactly that version;
    /// otherwise a leftover — Xcode needs only the version a device runs now. Before T73 the newest folder per model
    /// was kept: on 2026-11-22 the owner's iPhone ran 27.2.1 and the kept folder was 27.0.1. `devices` nil (devicectl
    /// unread) → unknown.
    public static func deviceSupport(_ folder: String, platform: String, devices: [Device]?) -> DiskUseFact? {
        guard let devices else { return nil }
        let words = folder.split(separator: " ")
        guard let v = words.firstIndex(where: { $0.first?.isNumber == true && $0.contains(".") }) else { return nil }
        let model = words[..<v].joined(separator: " "), version = String(words[v])
        let match = devices.first { $0.platform == platform && $0.version == version && (model.isEmpty || $0.model == model) }
        if let match { return .deviceRunsIt(match.name) }
        // A paired device whose version is not known may be the one that runs it.
        let unsure = devices.contains { $0.platform == platform && $0.version.isEmpty && (model.isEmpty || $0.model == model) }
        return unsure ? nil : .noDeviceRunsIt
    }
}
