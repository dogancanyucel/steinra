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
        case .vendorInstalled: .check
        case .recentlyWritten: .inUse
        }
    }
    public var canTick: Bool { section != .inUse }
    public init(bundleID: String, pieces: [Leftover], reason: Reason, lastWritten: Date) {
        self.bundleID = bundleID; self.pieces = pieces; self.reason = reason; self.lastWritten = lastWritten
    }
}

public enum OrphanRules {
    /// A name written to within this many days is still in use by something, whatever its app.
    public static let quietDays = 30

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

    /// How sure the guess is. A name still written to says the most, so it wins over a vendor match.
    /// `vendorApps`: an installed app's name by its vendor.
    public static func reason(for id: String, lastWritten: Date, now: Date, vendorApps: [String: String]) -> Orphan.Reason {
        let days = Int(now.timeIntervalSince(lastWritten) / 86_400)
        if days < quietDays { return .recentlyWritten(days: max(days, 0)) }
        if let app = vendorApps[vendor(id)] { return .vendorInstalled(app: app) }
        return .likely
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
