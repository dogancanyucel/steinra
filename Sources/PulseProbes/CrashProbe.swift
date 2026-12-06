import Foundation
import os
import PulseCore

/// Reads T81's crash reports and keeps Steinra's own list of them (`crashes.json`). Run at launch and when the Crashes
/// page opens, never on a timer: a crash of the app itself can only be seen by the next launch anyway. An actor, so
/// a launch read and the page's "seen" never write the file over each other.
public actor CrashProbe {
    public static let shared = CrashProbe(store: StoredJSON(url: StoredJSON<Crashes.Log>.supportURL("crashes.json"),
                                                            fresh: Crashes.Log.empty))
    let store: StoredJSON<Crashes.Log>

    public init(store: StoredJSON<Crashes.Log>) { self.store = store }

    static var log: Logger { Logger(subsystem: ThisApp.bundleID, category: "crashes") }

    /// Where macOS writes a user's crash reports; `Retired` holds the ones it has sent or set aside.
    public static func folders(home: String = NSHomeDirectory()) -> [URL] {
        let reports = URL(fileURLWithPath: home).appendingPathComponent("Library/Logs/DiagnosticReports")
        return [reports, reports.appendingPathComponent("Retired")]
    }

    /// The crashes of this Steinra in the folders, or nil when the main folder cannot be listed — then nothing is
    /// known, which is not the same as no crash. A missing `Retired` is normal and adds nothing.
    public static func found(in folders: [URL]) -> [Crashes.Record]? {
        var records: [Crashes.Record] = []
        for (i, folder) in folders.enumerated() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
                if i == 0 { return nil } else { continue }
            }
            for name in names where Crashes.mightBeOurs(fileName: name) {
                // Only files whose name starts with Steinra's are opened: on the owner's Mac 3 of 65 (2026-11-27).
                guard let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8),
                      let r = Crashes.parse(text, fileName: name) else { continue }
                records.append(r)
            }
        }
        return records
    }

    /// Reads the folders, adds what is new to the stored list and saves it. When the folder cannot be read the stored
    /// list comes back unchanged with `readable` false: the page must say the reports were not readable.
    public func refresh(folders: [URL] = CrashProbe.folders(), now: Date = Date()) -> (log: Crashes.Log, readable: Bool) {
        let old = store.current()
        guard let found = Self.found(in: folders) else {
            Self.log.error("crash reports folder unreadable")
            return (old, false)
        }
        let merged = Crashes.merge(old, found: found, now: now)
        if merged != old {
            let known = Set(old.records.map(\.id))
            let added = Set(found.map(\.id)).subtracting(known).count
            Self.log.notice("crashes: \(added, privacy: .public) new, \(merged.records.count, privacy: .public) kept")
            do { try store.save(merged) } catch {
                Self.log.error("crashes.json not saved: \(error.localizedDescription, privacy: .public)")
            }
        }
        return (merged, true)
    }

    /// The page was opened: what it lists counts as seen, so the sidebar dot goes.
    public func markSeen() -> Crashes.Log {
        let old = store.current()
        let seen = Crashes.markSeen(old)
        if seen != old {
            do { try store.save(seen) } catch {
                Self.log.error("crashes.json not saved: \(error.localizedDescription, privacy: .public)")
            }
        }
        return seen
    }

    /// The report file, while macOS still keeps it.
    public static func reportURL(_ r: Crashes.Record, folders: [URL] = folders()) -> URL? {
        folders.map { $0.appendingPathComponent(r.file) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
