import Foundation
import PulseCore

/// macOS's own reports of a kernel panic (T352). Read where they lie, never changed; the folder is open to an administrator's account, and to another it is closed: nothing is said then.
public enum PanicProbe {
    public static let folder = "/Library/Logs/DiagnosticReports"
    /// The trace stands in the first kilobytes; behind it comes a list of every program that ran, megabytes long.
    static let head = 256 << 10

    /// Those written within the last day; nil when the folder cannot be read.
    public static func recent(in folder: String = PanicProbe.folder, now: Date = Date()) -> [MacPanic]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return nil }
        return names.filter(MacPanic.isReport).compactMap { name in
            let path = folder + "/" + name
            guard let written = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date, written.isWithin(SystemCrash.news, of: now),
                  let file = FileHandle(forReadingAtPath: path) else { return nil }
            defer { try? file.close() }
            return (try? file.read(upToCount: head)).flatMap { MacPanic(report: String(decoding: $0, as: UTF8.self)) }
        }
    }
}
