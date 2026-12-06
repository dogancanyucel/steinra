import Foundation
import os
import PulseCore

/// Moves what the app kept under its working name's bundle ID (`ThisApp.legacyBundleID`) to its own, once, before
/// anything is written (owner, 2026-11-14: the bundle ID became `com.dogancanyucel.steinra`). History, alerts, scans,
/// reports and paused-job records live in one Application Support folder; the theme lives in the defaults domain.
public enum LegacyData {
    public enum Outcome: Equatable, Sendable {
        case nothingToMove      // no old folder: a new install, or already moved
        case moved
        case keptBoth           // both folders exist: never merged or overwritten — the old one stays for the owner
        case failed(Refusal)    // the old folder is untouched
    }

    static let log = Logger(subsystem: ThisApp.bundleID, category: "files")

    /// A rename, not a copy: on one volume it is all-or-nothing, so a failure leaves the old folder whole.
    public static func moveFolder(from old: URL, to new: URL, fileManager fm: FileManager = .default) -> Outcome {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: old.path, isDirectory: &isDir), isDir.boolValue else { return .nothingToMove }
        if fm.fileExists(atPath: new.path) { return .keptBoth }
        do {
            try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: old, to: new)
            return .moved
        } catch {
            return .failed(Refusal(error))
        }
    }

    /// Copies `keys` the new domain does not have yet; a value the user set under the new name always wins.
    /// Returns the keys copied.
    @discardableResult
    public static func copyDefaults(_ keys: [String], from old: [String: Any], into new: UserDefaults) -> [String] {
        keys.filter { old[$0] != nil && new.object(forKey: $0) == nil }.map { key in
            new.set(old[key], forKey: key)
            return key
        }
    }

    /// Runs both moves for this Mac's real locations. Called first thing at launch, before the sampler can create
    /// the new folder (which would turn a move into `keptBoth`).
    public static func migrate(defaultsKeys: [String]) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let outcome = moveFolder(from: support.appendingPathComponent(ThisApp.legacyBundleID),
                                 to: support.appendingPathComponent(ThisApp.bundleID))
        switch outcome {
        case .nothingToMove: break
        case .moved: log.notice("legacy data folder moved")
        case .keptBoth: log.notice("legacy data folder left in place: the new one already exists")
        case .failed(let why): log.error("legacy data folder not moved: \(String(describing: why), privacy: .public)")
        }
        if let old = UserDefaults(suiteName: ThisApp.legacyBundleID)?.dictionaryRepresentation() {
            let copied = copyDefaults(defaultsKeys, from: old, into: .standard)
            if !copied.isEmpty { log.notice("legacy settings copied: \(copied.count)") }
        }
    }
}
