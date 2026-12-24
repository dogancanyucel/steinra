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
        Self.appendLine(MinuteLog.line(r), to: minutesDir.appendingPathComponent(day))
    }

    public func append(_ a: Alert) { Self.appendLine(Self.encode(a), to: alertsFile) }

    public func append(_ s: DiskScanRecord) { Self.appendLine(Self.encode(s), to: scansFile) }

    /// Appends one line; a failure is logged (never thrown into the sampler) — a lost minute is a gap in the report,
    /// which the report shows as fewer minutes recorded.
    static func appendLine(_ line: String, to url: URL) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Opened first and made only when the read says it is not there: `fileExists` answers false for a file another
            // program holds (`WholeFile`), and `createFile` replaces what is there - today's minutes or the alert log
            // emptied (T202, G8-8). Held, the open fails and the minute is a logged gap, never a replaced file.
            let h: FileHandle
            do { h = try FileHandle(forUpdating: url) } catch {
                guard WholeFile.read(url) == .missing else { throw error }
                _ = fm.createFile(atPath: url.path, contents: nil)
                h = try FileHandle(forUpdating: url)
            }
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
            log.error("append to \(url.lastPathComponent) failed: \(error.localizedDescription)")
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

    /// Everything the report for the week ending `now` reads: at most ten day files (the report takes the minutes by time).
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
    /// cannot be read is one bad line, so it is not taken for an empty day (`unread` true: never kept in a cache).
    /// Bytes that are not UTF-8 - a line torn mid-letter by a crash or a full disk - cost only their own line: read as a
    /// whole with `String(data:encoding:)`, one such byte made the whole day read as unreadable (T202, G8-2).
    private func readDay(_ name: String) -> (records: [MinuteRecord], badLines: Int, unread: Bool)? {
        let read = WholeFile.read(minutesDir.appendingPathComponent(name))
        if read == .missing { return nil }
        guard case .data(let data) = read else {
            Self.log.error("\(name) could not be read")
            return ([], 1, true)
        }
        let parsed = MinuteLog.parse(String(decoding: data, as: UTF8.self))
        return (parsed.records, parsed.badLines, false)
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
            let day = readDay(name)
            let hours = GroupHistory.hours(day?.records ?? [], calendar: calendar)
            // A day file held or unreadable now is read again next time: cached, an old day's never-changing stamp kept
            // it empty for the rest of the session (T202).
            if day?.unread != true { hourCache[name] = (stamp, hours) }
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
        let cutoff = MinuteLog.keptSince(names, now: now, calendar: calendar)
        for file in [alertsFile, scansFile] {
            guard let (kept, bad) = Self.linesSince(cutoff, in: file) else { continue }
            rewrite(file, kept, dropping: bad)
        }
        return failed
    }

    /// The lines at or after `cutoff`, as they stand, and how many had no time to go by (dropped, logged); nil when none is
    /// older. By the time alone: decoded whole, an alert of a kind a newer Steinra wrote was dropped by an older one the
    /// owner went back to (T202, G7-8).
    static func linesSince(_ cutoff: Date, in url: URL) -> (kept: [String], bad: Int)? {
        struct Stamp: Decodable { var time: Double?; var t: Double? }
        guard case .data(let data) = WholeFile.read(url) else { return nil }
        var kept: [String] = [], bad = 0, old = false
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let stamp = try? JSONDecoder().decode(Stamp.self, from: Data(line.utf8))
            guard let time = stamp?.time ?? stamp?.t else { bad += 1; continue }
            if time < cutoff.timeIntervalSince1970 { old = true } else { kept.append(line + "\n") }
        }
        return old ? (kept, bad) : nil
    }

    private func rewrite(_ url: URL, _ lines: [String], dropping bad: Int) {
        if bad > 0 { Self.log.error("prune \(url.lastPathComponent) dropped \(bad) unreadable lines") }
        do { try AtomicFile.replace(url, with: Data(lines.joined().utf8)) } catch {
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

    /// The last week before `week` a report was saved for ("2026-W52"); nil when there is none. A clock once set ahead leaves the
    /// report of a week that has not come: that one is not offered.
    public func lastReport(before week: String) -> String? {
        ((try? FileManager.default.contentsOfDirectory(atPath: reportsDir.path)) ?? [])
            .filter { $0.wholeMatch(of: /[0-9]{4}-W[0-9]{2}\.md/) != nil }.map { String($0.dropLast(3)) }.filter { $0 < week }.max()
    }

    public func saveReport(_ markdown: String, week: String) throws -> URL {
        try FileManager.default.createDirectory(at: reportsDir, withIntermediateDirectories: true)
        let url = reportURL(week)
        try AtomicFile.replace(url, with: Data(markdown.utf8))
        return url
    }

    public func ticked(_ week: String) -> Set<String> { Set(ticks.current()[week] ?? []) }

    /// One idea ticked or not, on the ticks as the file holds them now: two quick ticks saved as whole sets could land in
    /// either order, and the later one lost the other's (T202, G5-2).
    public func setTick(_ id: String, _ on: Bool, week: String) {
        guard let all = ticks.forUpdate() else {
            Self.log.error("report-ticks.json held: tick not saved")
            return
        }
        var ids = Set(all[week] ?? [])
        if on { ids.insert(id) } else { ids.remove(id) }
        setTicked(ids, week: week)
    }

    /// Saved over only when the file read: `current()` gives the empty list for a held file, and saving it lost every
    /// other week's ticks (T202, G8-4).
    public func setTicked(_ ids: Set<String>, week: String) {
        guard var all = ticks.forUpdate() else {
            Self.log.error("report-ticks.json held: tick not saved")
            return
        }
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

    /// - isRead: false for a file that is there and could not be read.
    struct Lines<T: Sendable>: Sendable { var values: [T] = []; var bad = 0; var isRead = true }

    /// Every line that decodes, and how many did not (a line cut short by a crash or a full disk). A missing file is
    /// no lines at all; a file that exists but cannot be read counts as one bad line, so it is not taken for empty.
    static func decodeLines<T: Decodable & Sendable>(_ url: URL) -> Lines<T> {
        let read = WholeFile.read(url)
        if read == .missing { return Lines() }
        guard case .data(let data) = read else {
            log.error("\(url.lastPathComponent) could not be read")
            return Lines(values: [], bad: 1, isRead: false)
        }
        // Not UTF-8 in a torn line costs that line only (T202, G8-2: one such byte hid every alert, past and future).
        let text = String(decoding: data, as: UTF8.self)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        var out = Lines<T>()
        for line in text.split(whereSeparator: \.isNewline) {
            if let v = try? dec.decode(T.self, from: Data(line.utf8)) { out.values.append(v) } else { out.bad += 1 }
        }
        return out
    }
}
