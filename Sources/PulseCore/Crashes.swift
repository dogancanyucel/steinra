import Foundation

/// Steinra's own crashes (T81; owner, 2026-11-27: their own sidebar page, Steinra only — DECISIONS.md). Steinra has no
/// network and no reporter, so the reports macOS itself writes to `~/Library/Logs/DiagnosticReports` are the only
/// place a crash is known. macOS keeps them about a week (oldest seen 2026-11-20 on 2026-11-27), so Steinra keeps its
/// own list of what it found; this type is the pure part: which report is ours, what of it is kept, the merged list.
public enum Crashes {
    /// Which part of Steinra crashed.
    public enum Part: String, Codable, Sendable, CaseIterable {
        case app, widget, helper
    }

    public struct Record: Codable, Sendable, Equatable, Identifiable {
        /// macOS's `incident_id`: the same crash is never counted twice when its report is read again.
        public let id: String
        public let date: Date
        public let part: Part
        /// "0.1.0 (585)", or nil when the report gives none.
        public let version: String?
        /// "EXC_BREAKPOINT (SIGTRAP)": the exception macOS names, kept as macOS writes it (a maintainer searches it).
        public let kind: String?
        /// The report's file name (process and time, nothing personal), to show it in Finder while macOS keeps it.
        public let file: String

        public init(id: String, date: Date, part: Part, version: String?, kind: String?, file: String) {
            self.id = id; self.date = date; self.part = part; self.version = version; self.kind = kind; self.file = file
        }
    }

    /// What Steinra stores: the crashes it has seen, since when it has looked, and up to when the owner has seen them.
    public struct Log: Codable, Sendable, Equatable {
        public var records: [Record]
        /// The first time Steinra read the folder: an empty list means "none since then", never "none ever".
        public var watchingSince: Date?
        /// The incidents the owner has seen on the page; any other puts a dot on the sidebar icon. By incident, not by
        /// date: a report macOS writes late (or one found in `Retired`) may carry an earlier time than one already seen.
        public var seen: [String]?

        public init(records: [Record] = [], watchingSince: Date? = nil, seen: [String]? = nil) {
            self.records = records; self.watchingSince = watchingSince; self.seen = seen
        }

        public static let empty = Log()
    }

    /// The list stays bounded: a Steinra crashing at every launch for months must not grow the file without end.
    public static let kept = 200

    /// The folder's names worth opening: every part's process name starts with the app's name (Steinra,
    /// SteinraWidgets, steinra). The name alone never decides — another app may share it (the cancelled iPhone app,
    /// run in the simulator, wrote `Steinra-2026-11-22-002517.ips` on the owner's Mac).
    public static func mightBeOurs(fileName: String) -> Bool {
        let n = fileName.lowercased()
        return n.hasPrefix(ThisApp.name.lowercased()) && n.hasSuffix(".ips")
    }

    /// One report, read from its text: line one is a JSON header, the rest one JSON body. nil when it is not a crash
    /// of this Steinra (another bundle ID, a hang or other report type, a report cut short).
    public static func parse(_ text: String, fileName: String) -> Record? {
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let header = object(parts[0]),
              header["bug_type"] as? String == crashType,
              let id = header["incident_id"] as? String, !id.isEmpty,
              let stamp = header["timestamp"] as? String, let date = timestamp(stamp),
              let body = object(parts[1])
        else { return nil }
        guard let part = part(bundleID: header["bundleID"] as? String, procPath: body["procPath"] as? String) else { return nil }
        return Record(id: id, date: date, part: part, version: version(body["bundleInfo"] as? [String: Any]),
                      kind: kind(body["exception"] as? [String: Any]), file: fileName)
    }

    /// The stored list with the reports just found: one record per incident, newest first, at most `kept`.
    public static func merge(_ log: Log, found: [Record], now: Date) -> Log {
        var byID = Dictionary(log.records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for r in found where byID[r.id] == nil { byID[r.id] = r }
        let records = byID.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        return Log(records: Array(records.prefix(kept)), watchingSince: log.watchingSince ?? now, seen: log.seen)
    }

    /// Crashes listed that the owner has not seen on the page.
    public static func unseen(_ log: Log) -> Int {
        let seen = Set(log.seen ?? [])
        return log.records.filter { !seen.contains($0.id) }.count
    }

    /// The page was opened: every crash listed now counts as seen.
    public static func markSeen(_ log: Log) -> Log {
        var l = log
        l.seen = l.records.map(\.id).sorted()
        return l
    }

    /// The one line Report a bug adds to GitHub's form (English: it is read by the maintainer, not shown in the app).
    public static func reportLine(_ r: Record, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm ZZZZZ"
        return [f.string(from: r.date), r.version, r.part.rawValue, r.kind, "incident " + r.id]
            .compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - Inside

    /// macOS's report type for a crash; hangs (298), spins and others are not crashes.
    static let crashType = "309"  // not words: macOS's report type

    static func part(bundleID: String?, procPath: String?) -> Part? {
        switch bundleID {
        case ThisApp.bundleID: return .app
        case ThisApp.bundleID + ".widgets": return .widget
        case nil, "":
            // The helper is a command-line tool with no bundle ID; only its place inside an app bundle named for
            // Steinra makes it ours (the `~/.local/bin/steinra` link resolves to it).
            guard let path = procPath, path.hasSuffix("/" + ThisApp.name + ".app/Contents/Helpers/" + ThisApp.name.lowercased())
            else { return nil }
            return .helper
        default: return nil
        }
    }

    static func version(_ info: [String: Any]?) -> String? {
        guard let short = info?["CFBundleShortVersionString"] as? String, !short.isEmpty else { return nil }
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }

    static func kind(_ exception: [String: Any]?) -> String? {
        guard let type = exception?["type"] as? String, !type.isEmpty else { return nil }
        guard let signal = exception?["signal"] as? String, !signal.isEmpty else { return type }
        return "\(type) (\(signal))"
    }

    /// "2026-11-22 00:25:17.00 +0100", the header's own shape.
    static func timestamp(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss.SS Z", "yyyy-MM-dd HH:mm:ss Z"] {  // not words: the header's date shapes
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    static func object(_ s: Substring) -> [String: Any]? {
        guard let data = s.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
