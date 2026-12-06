import Foundation
import PulseCore

/// What Pulse remembers for the weekly report, under `~/Library/Application Support/<ThisApp.bundleID>/` on the Mac and
/// `%LOCALAPPDATA%\Steinra` on Windows (its `base`, T51): `minutes/<yyyy-MM-dd>.jsonl` (one line a minute),
/// `alerts.jsonl`, `disk-scans.jsonl`, `reports/<week>.md` and `report-ticks.json`. All local — nothing leaves the
/// machine. An actor, so the once-a-minute append never runs on the main thread and two writers never interleave a line.
public actor ActivityStore {
    public let base: URL
    /// The calendar of each call, not of the store's birth: a laptop that changes time zone while Steinra runs for days
    /// names its day files in the new zone (T113 part 10; Windows re-reads the zone on its change broadcast, the Mac by
    /// itself), where a calendar kept from launch named them in the old zone until a restart.
    private let calendarNow: @Sendable () -> Calendar
    private var calendar: Calendar { calendarNow() }
    static let log = StoreLog(category: "activity")

    /// - calendar: a fixed calendar (tests); nil follows `Calendar.current` at every call.
    public init(base: URL = StoredJSON<Int>.supportURL(""), calendar: Calendar? = nil) {
        self.base = base
        if let calendar { self.calendarNow = { calendar } } else { self.calendarNow = { Calendar.current } }
    }

    init(base: URL, calendarNow: @escaping @Sendable () -> Calendar) {
        self.base = base
        self.calendarNow = calendarNow
    }

    var minutesDir: URL { base.appendingPathComponent("minutes") }
    var alertsFile: URL { base.appendingPathComponent("alerts.jsonl") }
    var scansFile: URL { base.appendingPathComponent("disk-scans.jsonl") }
    public var reportsDir: URL { base.appendingPathComponent("reports") }
    var ticks: StoredJSON<[String: [String]]> { StoredJSON(url: base.appendingPathComponent("report-ticks.json"), fresh: [:]) }

    // MARK: writing

    public func append(_ r: MinuteRecord) {
        let day = MinuteLog.fileName(for: Date(timeIntervalSince1970: r.t), calendar: calendar)
        appendLine(MinuteLog.line(r), to: minutesDir.appendingPathComponent(day))
    }

    public func append(_ a: Alert) { appendLine(Self.encode(a), to: alertsFile) }

    public func append(_ s: DiskScanRecord) { appendLine(Self.encode(s), to: scansFile) }

    /// Appends one line; a failure is logged (never thrown into the sampler) — a lost minute is a gap in the report,
    /// which the report shows as fewer minutes recorded.
    private func appendLine(_ line: String, to url: URL) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Its result is not needed: FileHandle below throws if the file is still not there.
            if !fm.fileExists(atPath: url.path) { _ = fm.createFile(atPath: url.path, contents: nil) }
            let h = try FileHandle(forUpdating: url)
            defer { try? h.close() }
            // A crash or a full disk can leave the last line without its newline; the next line would be glued onto
            // it and lost with it. Start on a fresh line instead, so one bad line costs one.
            let end = try h.seekToEnd()
            var bytes = Data(line.utf8)
            if end > 0 {
                try h.seek(toOffset: end - 1)
                if try h.read(upToCount: 1) != Data("\n".utf8) { bytes.insert(UInt8(ascii: "\n"), at: 0) }
                try h.seekToEnd()
            }
            try h.write(contentsOf: bytes)
        } catch {
            Self.log.error("append to \(url.lastPathComponent) failed: \(error.localizedDescription)")
        }
    }

    // MARK: reading

    public struct Week: Sendable {
        public var records: [MinuteRecord]
        /// Lines of the minute, alert and scan logs that could not be read — counted, so the report says so.
        public var badLines: Int
        public var alerts: [Alert]
        public var scans: [DiskScanRecord]
        /// Of `badLines`, those in the scan log: a half-written scan line is a scan that exists but cannot be read,
        /// not "no scan saved yet".
        public var badScanLines: Int
    }

    /// Everything the report for the week ending `now` reads: 7–8 day files (≈ 10,000 lines at most).
    public func week(ending now: Date) -> Week {
        let from = now.addingTimeInterval(-Double(WeeklyReport.windowDays) * 86_400)
        var recs: [MinuteRecord] = [], bad = 0
        for name in MinuteLog.files(from: from, to: now, calendar: calendar) {
            guard let p = readDay(name) else { continue }
            recs += p.records
            bad += p.badLines
        }
        let a: Lines<Alert> = Self.decodeLines(alertsFile), sc: Lines<DiskScanRecord> = Self.decodeLines(scansFile)
        return Week(records: recs, badLines: bad + a.bad + sc.bad, alerts: a.values, scans: sc.values, badScanLines: sc.bad)
    }

    /// One day file's minutes; nil when the file does not exist (a day Steinra did not run). A file that exists but
    /// cannot be read is one bad line, so it is not taken for an empty day.
    private func readDay(_ name: String) -> (records: [MinuteRecord], badLines: Int)? {
        let read = WholeFile.read(minutesDir.appendingPathComponent(name))
        if read == .missing { return nil }
        guard case .data(let data) = read, let text = String(data: data, encoding: .utf8) else {
            Self.log.error("\(name) could not be read")
            return ([], 1)
        }
        return MinuteLog.parse(text)
    }

    /// Folded hours per day file, with the file's size and modification date when it was read (T41).
    private var hourCache: [String: (stamp: [Double], hours: [GroupHour])] = [:]

    /// RAM per app group in clock hours, for the day files covering [from, to] (T41). A day file is decoded again only
    /// when its size or modification date changed: today's grows every minute, yesterday's may get one more line just
    /// after midnight, older ones never change — so History open on 35 days decodes ~50,000 lines once (measured
    /// 0.39–0.42 s, 2026-11-20) and only today's file afterwards. Records are folded file by file, so no more than one
    /// day's lines are held at a time; the cache keeps ~24 hours × 8 groups per day.
    public func groupHours(from: Date, to: Date) -> [GroupHour] {
        let names = MinuteLog.files(from: from, to: to, calendar: calendar)
        var out: [GroupHour] = []
        for name in names {
            let url = minutesDir.appendingPathComponent(name)
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else {
                hourCache[name] = nil  // gone (pruned, or never written)
                continue
            }
            let stamp = [Double(v.fileSize ?? -1), v.contentModificationDate?.timeIntervalSince1970 ?? -1]
            if let hit = hourCache[name], hit.stamp == stamp { out += hit.hours; continue }
            let hours = GroupHistory.hours(readDay(name)?.records ?? [], calendar: calendar)
            hourCache[name] = (stamp, hours)
            out += hours
        }
        // Days past the log's keep are pruned from disk; their folded hours go too, so the cache stays bounded.
        for gone in MinuteLog.expired(Array(hourCache.keys), now: to, calendar: calendar) { hourCache[gone] = nil }
        return out
    }

    public func alerts() -> [Alert] { (Self.decodeLines(alertsFile) as Lines<Alert>).values }

    // MARK: retention

    /// Day files older than 35 days go; the alert and scan logs keep their last 35 days. Run once a day. Returns how
    /// many old day files could not be removed (logged; tried again the next day) — they used to be ignored silently.
    @discardableResult
    public func prune(now: Date) -> Int {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: minutesDir.path)) ?? []
        var failed = 0
        for n in MinuteLog.expired(names, now: now, calendar: calendar) {
            do { try fm.removeItem(at: minutesDir.appendingPathComponent(n)) } catch {
                failed += 1
                Self.log.error("prune \(n) failed: \(error.localizedDescription)")
            }
        }
        let cutoff = now.addingTimeInterval(-Double(MinuteLog.keepDays) * 86_400)
        // A rewrite keeps only lines it can read; the unreadable ones it drops are logged, not lost without a word.
        let a: Lines<Alert> = Self.decodeLines(alertsFile)
        if a.values.contains(where: { $0.time < cutoff }) {
            rewrite(alertsFile, a.values.filter { $0.time >= cutoff }.map(Self.encode), dropping: a.bad)
        }
        let s: Lines<DiskScanRecord> = Self.decodeLines(scansFile)
        if s.values.contains(where: { $0.t < cutoff.timeIntervalSince1970 }) {
            rewrite(scansFile, s.values.filter { $0.t >= cutoff.timeIntervalSince1970 }.map(Self.encode), dropping: s.bad)
        }
        return failed
    }

    private func rewrite(_ url: URL, _ lines: [String], dropping bad: Int) {
        if bad > 0 { Self.log.error("prune \(url.lastPathComponent) dropped \(bad) unreadable lines") }
        do { try Data(lines.joined().utf8).write(to: url, options: .atomic) } catch {
            Self.log.error("prune \(url.lastPathComponent) failed: \(error.localizedDescription)")
        }
    }

    // MARK: reports and ticks

    public func reportURL(_ week: String) -> URL { reportsDir.appendingPathComponent(week + ".md") }

    /// Whether the week's file exists — saved at or after `since` when given (`WeeklyReport.automaticDue`).
    public func hasReport(_ week: String, savedSince since: Date? = nil) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: reportURL(week).path) else { return false }
        guard let since else { return true }
        return (attrs[.modificationDate] as? Date).map { $0 >= since } ?? false
    }

    public func saveReport(_ markdown: String, week: String) throws -> URL {
        try FileManager.default.createDirectory(at: reportsDir, withIntermediateDirectories: true)
        let url = reportURL(week)
        try Data(markdown.utf8).write(to: url, options: .atomic)
        return url
    }

    public func ticked(_ week: String) -> Set<String> { Set(ticks.current()[week] ?? []) }

    public func setTicked(_ ids: Set<String>, week: String) {
        var all = ticks.current()
        all[week] = ids.sorted()
        do { try ticks.save(all) } catch {
            Self.log.error("report-ticks.json not saved: \(error.localizedDescription)")
        }
    }

    // MARK: lines

    static func encode<T: Encodable>(_ v: T) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        enc.dateEncodingStrategy = .secondsSince1970
        return String(decoding: (try? enc.encode(v)) ?? Data(), as: UTF8.self) + "\n"
    }

    struct Lines<T: Sendable>: Sendable { var values: [T] = []; var bad = 0 }

    /// Every line that decodes, and how many did not (a line cut short by a crash or a full disk). A missing file is
    /// no lines at all; a file that exists but cannot be read counts as one bad line, so it is not taken for empty.
    static func decodeLines<T: Decodable & Sendable>(_ url: URL) -> Lines<T> {
        let read = WholeFile.read(url)
        if read == .missing { return Lines() }
        guard case .data(let data) = read, let text = String(data: data, encoding: .utf8) else {
            log.error("\(url.lastPathComponent) could not be read")
            return Lines(values: [], bad: 1)
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        var out = Lines<T>()
        for line in text.split(whereSeparator: \.isNewline) {
            if let v = try? dec.decode(T.self, from: Data(line.utf8)) { out.values.append(v) } else { out.bad += 1 }
        }
        return out
    }
}
