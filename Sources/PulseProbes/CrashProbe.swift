import Foundation
import os
import PulseCore
import PulseStore

/// Reads T81's crash reports and keeps Steinra's own list of them (`crashes.json`). Run at launch and when the Crashes
/// page opens, never on a timer: a crash of the app itself can only be seen by the next launch anyway. An actor, so
/// the folder reads of a launch and of the page never run at once; the file itself is `CrashFile`'s.
public actor CrashProbe {
    public static let shared = CrashProbe(store: StoredJSON(url: StoredJSON<Crashes.Log>.supportURL("crashes.json"),
                                                            fresh: Crashes.Log.empty))
    let file: CrashFile

    public init(store: StoredJSON<Crashes.Log>) { self.file = CrashFile(store: store) }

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

    /// Reads the folders, adds what is new to the stored list and, when the page shows it (`thenSeen`), marks the list
    /// seen; one read of the file and one save (`CrashFile`). The list returned is the one to show even when the save
    /// fails. When the folder cannot be read the stored list comes back with `readable` false: the page must say the
    /// reports were not readable.
    public func refresh(folders: [URL] = CrashProbe.folders(), thenSeen: Bool = false,
                        now: Date = Date()) -> (log: Crashes.Log, readable: Bool) {
        let found = Self.found(in: folders)
        if found == nil { Self.log.error("crash reports folder unreadable") }
        let r = file.update(found: found, thenSeen: thenSeen, now: now)
        if r.added > 0 {
            Self.log.notice("crashes: \(r.added, privacy: .public) new, \(r.log.records.count, privacy: .public) kept")
        }
        if let e = r.saveError {
            Self.log.error("crashes.json not saved: \(e.localizedDescription, privacy: .public)")
        }
        return (r.log, r.readable)
    }

    /// The report file, while macOS still keeps it.
    public static func reportURL(_ r: Crashes.Record, folders: [URL] = folders()) -> URL? {
        folders.map { $0.appendingPathComponent(r.file) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
