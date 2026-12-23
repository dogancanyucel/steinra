import Foundation

/// Leftovers of apps already deleted (T49; owner, 2026-11-20: "does it leave dirty files like Windows … let it delete
/// those too"). Dragging an app to the Trash leaves its folders in ~/Library, each named after its bundle id. This file
/// decides which names are an app's id, which app still owns them and how sure the guess is; it touches nothing.
/// Measured on the owner's Mac (2026-11-20): 45 such names, 3.3 GB — and the two biggest were not leftovers (Docker's
/// install cache, Docker being installed; SwiftPM's cache, written that day), so nothing is ticked on a guess.
public struct Orphan: Sendable, Identifiable, Hashable {
    /// Why the guess is or is not sure. Only `.likely` starts ticked.
    public enum Reason: Sendable, Hashable {
        /// No installed app shares its vendor, and nothing wrote to it for `OrphanRules.quietDays`.
        case likely
        /// Something wrote to it within `OrphanRules.quietDays`: a tool or a helper still uses it.
        case recentlyWritten(days: Int)
        /// An installed app has the same vendor (`com.docker.install` beside Docker): it may still be that app's.
        case vendorInstalled(app: String)
        /// A program runs from one of its folders now, or an interpreter runs a script of it.
        case running(String)
        /// Something launchd starts names one of its folders: an app dragged to the Trash leaves such a job behind, and its helper runs on (T237).
        case startedBy(String)
        /// Nothing here shows that the name was ever an app's: settings, a cache or a support folder alone, which a command-line
        /// tool or a part of an app that is installed leaves too. `com.android.Emulator`'s settings, three months old, were
        /// ticked beside six living emulators, DataGrip's `jetbrains.db.csat` beside DataGrip (T206).
        case unproven
    }

    /// The bundle id the pieces are named after.
    public var bundleID: String
    public var pieces: [Leftover]
    public var reason: Reason
    public var lastWritten: Date
    public var id: String { bundleID }
    public var tickedByDefault: Bool { reason == .likely }

    /// The page's three sections (owner, 2026-11-20, option A: "three coloured sections"): not used, check first, in
    /// use. In use is locked: shown for its size, never ticked, never moved.
    public enum Section: Int, Sendable, CaseIterable, Comparable {
        case unused, check, inUse
        public static func < (a: Section, b: Section) -> Bool { a.rawValue < b.rawValue }
    }
    public var section: Section {
        switch reason {
        case .likely: .unused
        case .vendorInstalled, .unproven, .running, .startedBy: .check
        case .recentlyWritten: .inUse
        }
    }
    public var canTick: Bool { section != .inUse }
    /// Its row names who works in it.
    var isWorkedIn: Bool { switch reason { case .running, .startedBy: true; default: false } }
    /// Whether he was told, before he ticked it, that something works in it; a list that could not be read this time says nothing new of one he was not sure of either.
    public func saysItIsUsed(_ user: Reason) -> Bool {
        switch (reason, user) {
        case (.running, _), (.startedBy, _), (.vendorInstalled, .unproven), (.unproven, .unproven): true
        default: false
        }
    }
    public init(bundleID: String, pieces: [Leftover], reason: Reason, lastWritten: Date) {
        self.bundleID = bundleID; self.pieces = pieces; self.reason = reason; self.lastWritten = lastWritten
    }
}

public enum OrphanRules {
    /// A name written to within this many days is still in use by something, whatever its app.
    public static let quietDays = 30

    /// The ticks on the list read after a removal: his own stay where a tick may stand; one only the scan had set goes when the scan
    /// would not set it any more, "Check first" by now (T206).
    public static func ticks(_ ticked: Set<String>, before: [Orphan], now: [Orphan]) -> Set<String> {
        let setByTheScan = Set(before.filter(\.tickedByDefault).map(\.id))
        // Set before he could read that something works in it: his next press moved the folder of a program that had begun meanwhile (T239).
        let told = Set(before.filter(\.isWorkedIn).map(\.id))
        return ticked.intersection(now.filter { $0.canTick && ($0.tickedByDefault || !setByTheScan.contains($0.id)) && (!$0.isWorkedIn || told.contains($0.id)) }.map(\.id))
    }

    /// The folders of ~/Library whose entries are named by bundle id, and what such an entry is. Only the owner's own
    /// Library: everything here goes to the Trash without a password (the system's /Library is the Uninstall page's).
    public static func folders(home: String) -> [(path: String, kind: Leftover.Kind)] {
        let lib = home + "/Library"
        return [(lib + "/Application Support", .support), (lib + "/Caches", .cache), (lib + "/Preferences", .preferences),
                (lib + "/Containers", .container), (lib + "/Group Containers", .groupContainer),
                (lib + "/Saved Application State", .state), (lib + "/HTTPStorages", .webData), (lib + "/WebKit", .webData),
                (lib + "/Cookies", .webData), (lib + "/Logs", .logs), (lib + "/Application Scripts", .other)]
    }

    /// The bundle id an entry is named after, or nil when the name is not one. `com.x.app.plist`,
    /// `com.x.app.savedState`, `com.x.app.binarycookies`, `group.com.x.app` and `TEAMID1234.com.x.app` all name
    /// `com.x.app`. An id has three or more parts, each starting with a letter: a folder named after a version
    /// (`github-copilot-git-2.53.0-4`) or a word (`Google`) is not one.
    public static func bundleID(entry: String, kind: Leftover.Kind) -> String? {
        var id = entry
        if kind == .preferences {
            guard id.hasSuffix(".plist") else { return nil }
            id = String(id.dropLast(".plist".count))
        }
        for suffix in [".savedState", ".binarycookies"] where id.hasSuffix(suffix) { id = String(id.dropLast(suffix.count)) }
        if let dot = id.firstIndex(of: "."), id.distance(from: id.startIndex, to: dot) == 10,
           id[..<dot].allSatisfy({ ($0.isUppercase || $0.isNumber) && $0.isASCII }) {
            id = String(id[id.index(after: dot)...])   // a team prefix: Apple's team ids are ten capitals and digits
        }
        if id.hasPrefix("group.") { id = String(id.dropFirst("group.".count)) }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ part in
            part.first.map { $0.isLetter && $0.isASCII } == true
                && part.allSatisfy { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") && $0.isASCII }
        }) else { return nil }
        return id
    }

    /// macOS's own names (`com.apple.Safari`, `group.com.apple.notes`, `developer.apple.wwdc`,
    /// `groups.com.apple.podcasts`) are never offered: many belong to system parts that have no app to be "installed",
    /// and macOS writes them back. "apple" is looked for in the first three parts: the first build looked in two and
    /// offered — ticked — Podcasts' `groups.com.apple.podcasts` (seen in the installed app, 2026-11-20).
    public static func isApple(_ id: String) -> Bool {
        id.split(separator: ".").prefix(3).contains { $0.lowercased() == "apple" }
    }

    /// The ids that would own an entry: the id itself, then each shorter one down to three parts. An app's extension,
    /// helper or updater carries the app's id with more after it (`net.whatsapp.WhatsApp.ServiceExtension`,
    /// `com.microsoft.VSCode.ShipIt`); without this every installed app's extensions were offered (measured: 32 of 176).
    public static func ownerCandidates(_ id: String) -> [String] {
        let parts = id.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return [] }
        return (3...parts.count).reversed().map { parts.prefix($0).joined(separator: ".") }
    }

    /// The first two parts, lowercased: `com.docker`, `com.microsoft`. A vendor-wide name (`com.microsoft.office`)
    /// is owned by no single app id, so this is how it is told from a dead app's.
    public static func vendor(_ id: String) -> String {
        id.split(separator: ".").prefix(2).joined(separator: ".").lowercased()
    }

    /// The folders only an app gets: macOS makes its container, its groups' folders, its scripts folder and its saved windows.
    static let appProof: Set<Leftover.Kind> = [.container, .groupContainer, .state, .other]

    /// How sure the guess is. A name still written to says the most, so it wins over a vendor match.
    /// - vendorApps: an installed app's name by its vendor; - kinds: what the name's pieces are. - user: who works in its folders (`Uses.user(of:)`).
    /// - isWhole: false when one of its folders could not be listed, so `lastWritten` is only the folder's own: with "access data from other apps" refused, every
    ///   old container was "not used", and ticked (the laptop's T223, C1; T242).
    public static func reason(for id: String, lastWritten: Date, isWhole: Bool = true, now: Date, vendorApps: [String: String], kinds: Set<Leftover.Kind>,
                              user: Orphan.Reason? = nil) -> Orphan.Reason {
        let days = Int(now.timeIntervalSince(lastWritten) / 86_400)
        if days < quietDays { return .recentlyWritten(days: max(days, 0)) }
        if let user { return user }
        if let app = vendorApps[vendor(id)] { return .vendorInstalled(app: app) }
        guard isWhole, lastWritten > .distantPast else { return .unproven }  // its dates could not be read
        return kinds.isDisjoint(with: appProof) ? .unproven : .likely
    }

    /// Who works in a folder: what runs on this Mac and what launchd starts, each with the texts that name files (a program's path, its words, its working folder; every word
    /// of a job's list). By its dates alone a helper that runs quietly for months was "not used", and ticked (the laptop's c15eb2a7, T237).
    public struct Uses: Sendable, Equatable {
        /// nil when the process list could not be read.
        public var running: [String: Set<String>]?
        public var jobs: [String: Set<String>]
        private let home: String
        /// - home: what "~" and "$HOME" mean in a job's command line; put in once here, not again for each of some forty names.
        public init(running: [String: Set<String>]?, jobs: [String: Set<String>], home: String) {
            let home = Self.bare(home)
            func plain(_ texts: Set<String>) -> Set<String> { Set(texts.lazy.filter { $0.contains("/") }.map { Self.plain($0, home: home) }) }
            self.running = running?.mapValues(plain)
            self.jobs = jobs.mapValues(plain)
            self.home = home
        }

        private static func bare(_ text: String) -> String { text.filter { $0 != "\"" && $0 != "'" && $0 != "\\" } }
        /// A path as it is compared: without a shell's quotes and backslashes; macOS's disks do not tell upper from lower case. The folder's too: a home on "Anna's SSD" kept its
        /// apostrophe there and lost it in every text, and no helper was found (T240).
        private static func plain(_ text: String, home: String) -> String {
            bare(text).replacing("${HOME}", with: home).replacing("$HOME", with: home).replacing("~/", with: home + "/").lowercased()
        }

        public func user(of folders: [String]) -> Orphan.Reason? {
            let folders = Set(folders.map { Self.plain($0, home: home) })
            func names(_ texts: Set<String>) -> Bool { texts.contains { text in folders.contains { OrphanRules.names(text, $0) } } }
            // Not read is not "nobody": nothing is ticked by itself then.
            guard let running else { return .unproven }
            if let name = running.filter({ names($0.value) }).keys.min() { return .running(name) }
            return jobs.filter { names($0.value) }.keys.min().map { .startedBy($0) }
        }
    }

    /// Whether a path or a command line names this folder or something in it. `com.x.app` is not named by `com.x.app.helper`.
    static func names(_ text: String, _ folder: String) -> Bool {
        var from = text.startIndex
        while let hit = text.range(of: folder, range: from..<text.endIndex) {
            guard hit.upperBound < text.endIndex, text[hit.upperBound].isLetter || text[hit.upperBound].isNumber || "._-".contains(text[hit.upperBound]) else { return true }
            from = hit.upperBound
        }
        return false
    }

    /// An entry's name without the suffix its folder adds: what an app's app-group entitlement names
    /// (`group.com.facebook.family`, `UBF8T346G9.com.microsoft.oneauth`).
    public static func rawName(entry: String) -> String {
        for suffix in [".plist", ".savedState", ".binarycookies"] where entry.hasSuffix(suffix) { return String(entry.dropLast(suffix.count)) }
        return entry
    }

    /// Entries gathered by the id they are named after; an id whose app is installed (`isOwned`), an app group an
    /// installed app's signature claims (`ownedGroups`), an Apple name and Steinra's own id are dropped. A group's
    /// owner is not in its name: WhatsApp holds `group.com.facebook.family`, Shortcuts `group.is.workflow.shortcuts` —
    /// the first build offered both as unused (seen on the installed list, 2026-11-20). Pieces stay in the folders'
    /// order, ids come back sorted.
    public static func group(_ entries: [(path: String, kind: Leftover.Kind)], isOwned: (String) -> Bool,
                             ownedGroups: Set<String> = []) -> [(id: String, pieces: [Leftover])] {
        var byID: [String: [Leftover]] = [:]
        var owned: [String: Bool] = [:]
        for e in entries {
            let name = (e.path as NSString).lastPathComponent
            guard let id = bundleID(entry: name, kind: e.kind), !isApple(id), id != ThisApp.bundleID,
                  !ownedGroups.contains(rawName(entry: name)) else { continue }
            let mine = owned[id] ?? ownerCandidates(id).contains(where: isOwned)
            owned[id] = mine
            if !mine { byID[id, default: []].append(Leftover(kind: e.kind, path: e.path, match: .name)) }
        }
        return byID.keys.sorted { $0.lowercased() < $1.lowercased() }.map { ($0, byID[$0]!) }
    }
}
