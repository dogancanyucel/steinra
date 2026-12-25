import Foundation

// The weekly report's memory (PLAN.md "Architecture"): one line per minute, one JSONL file per day, 35 days kept.
// The in-memory ring buffers cover 24 h and die with Pulse; this is what survives a week and a relaunch.

/// One minute, aggregated. Every field is optional: a read that failed all minute is absent, never zero —
/// 0 GB of swap and "swap was not read" must stay different in the report.
public struct MinuteRecord: Codable, Sendable, Equatable {
    /// Start of the minute, seconds since 1970.
    public var t: Double
    /// Memory used (GB): mean and max over the minute.
    public var mem: Double?
    public var memMax: Double?
    /// Swap used (GB), max.
    public var swap: Double?
    /// Worst pressure seen (PressureLevel raw: 1 normal, 2 warning, 3 critical); nil when it was never read.
    public var press: Int?
    public var cpu: Double?
    public var gpu: Double?
    /// Startup disk free and total (decimal GB), the last reading of the minute.
    public var diskFree: Double?
    public var diskTotal: Double?
    /// `diskFree` is what a program could write then (T299). Absent: with what macOS could purge besides, as on every line before 2026-12-25; and on Windows, which
    /// has no such number.
    public var diskNow: Bool?
    /// RAM per app group (GB, AppGroup raw value), when the processes were read this minute.
    public var groups: [String: Double]?
    /// Battery health (System Settings' Maximum Capacity, %) and cycle count, the last reading of the minute; absent on
    /// a Mac without a battery and in lines written before T32 (2026-11-18). Two short fields, about 25 bytes a line.
    public var batHealth: Double?
    public var cycles: Int?
    /// T94: the hottest SoC die read this minute (°C); absent when no die was read and in lines written before
    /// 2026-12-05. One short field, about 12 bytes a line.
    public var tMax: Double?

    public init(t: Double) { self.t = t }
}

/// Collects readings and hands back the finished minute when the next one starts.
public struct MinuteAggregator: Sendable {
    private var minute: Double?
    private var mem: [Double] = [], swap: [Double] = [], cpu: [Double] = [], gpu: [Double] = []
    private var press: Int?
    private var diskFree: Double?, diskTotal: Double?, diskNow: Bool?
    private var groups: [String: Double]?
    private var batHealth: Double?, cycles: Int?
    private var tMax: Double?

    public init() {}

    public struct Reading: Sendable {
        public var time: Date
        public var memGB: Double?, swapGB: Double?, pressure: PressureLevel, cpu: Double?, gpu: Double?
        public var diskFreeGB: Double?, diskTotalGB: Double?, diskNow: Bool?
        public var groups: [String: Double]?
        public var batteryHealth: Double?, cycles: Int?
        /// The hottest SoC die (°C); nil when unread.
        public var socC: Double?
        public init(time: Date, memGB: Double?, swapGB: Double?, pressure: PressureLevel, cpu: Double?, gpu: Double?,
                    diskFreeGB: Double?, diskTotalGB: Double?, groups: [String: Double]?,
                    batteryHealth: Double? = nil, cycles: Int? = nil, socC: Double? = nil, diskNow: Bool? = nil) {
            self.time = time; self.memGB = memGB; self.swapGB = swapGB; self.pressure = pressure; self.cpu = cpu
            self.gpu = gpu; self.diskFreeGB = diskFreeGB; self.diskTotalGB = diskTotalGB; self.groups = groups
            self.batteryHealth = batteryHealth; self.cycles = cycles; self.socC = socC; self.diskNow = diskNow
        }
    }

    /// Returns the previous minute's record when `r` falls into a new minute; nil otherwise.
    public mutating func add(_ r: Reading) -> MinuteRecord? {
        let m = (r.time.timeIntervalSince1970 / 60).rounded(.down) * 60
        var done: MinuteRecord?
        if let current = minute, current != m { done = flush() }
        minute = m
        if let v = r.memGB { mem.append(v) }
        if let v = r.swapGB { swap.append(v) }
        if let v = r.cpu { cpu.append(v) }
        if let v = r.gpu { gpu.append(v) }
        if r.pressure != .unknown { press = max(press ?? 0, r.pressure.rawValue) }
        if let v = r.diskFreeGB { diskFree = v; diskNow = r.diskNow }
        if let v = r.diskTotalGB { diskTotal = v }
        if let g = r.groups { groups = g }  // the last read of the minute
        if let v = r.batteryHealth { batHealth = v }
        if let v = r.cycles { cycles = v }
        if let v = r.socC { tMax = max(tMax ?? v, v) }
        return done
    }

    /// Closes the minute in progress; nil when nothing was added. `add` calls it when a new minute starts. Not called
    /// at quit, on purpose: the minute in progress (at most 59 s) is lost then. Flushing it would need the main thread
    /// to wait on the store while quitting, and after a quick relaunch the report keeps the later line of that minute
    /// anyway (WeeklyReportBuilder: one record per minute) — the wait would buy nothing on an install.
    public mutating func flush() -> MinuteRecord? {
        guard let m = minute else { return nil }
        func mean(_ a: [Double]) -> Double? { a.isEmpty ? nil : Self.round(a.reduce(0, +) / Double(a.count)) }
        var rec = MinuteRecord(t: m)
        rec.mem = mean(mem)
        rec.memMax = mem.max().map(Self.round)
        rec.swap = swap.max().map(Self.round)
        rec.press = press
        rec.cpu = mean(cpu)
        rec.gpu = mean(gpu)
        rec.diskFree = diskFree.map(Self.round)
        rec.diskTotal = diskTotal.map(Self.round)
        rec.diskNow = diskNow
        rec.groups = groups?.mapValues(Self.round)
        rec.batHealth = batHealth.map(Self.round)
        rec.cycles = cycles
        rec.tMax = tMax.map(Self.round)
        self = MinuteAggregator()
        return rec
    }

    /// Two decimals keep a line near 250 bytes (≈ 360 KB a day) without losing anything the report shows.
    static func round(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}

public enum MinuteLog {
    public static let keepDays = 35

    /// The calendar every day key uses: Gregorian, in `calendar`'s time zone. A Mac set to the Buddhist calendar
    /// (year 2569 for 2026) would otherwise name today's file "2569-…", the 35-day prune would read every "2026-…"
    /// file as older and delete the log.
    public static func dayCalendar(_ calendar: Calendar) -> Calendar {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        return g
    }

    /// "2026-11-13.jsonl" in the Mac's own time zone, so a day's file matches the owner's day.
    public static func fileName(for date: Date, calendar: Calendar = .current) -> String {
        let c = dayCalendar(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d.jsonl", c.year!, c.month!, c.day!)
    }

    /// Encoding fails only on a NaN or an infinity, which no reading can be: CPU is nil without ticks to compare,
    /// battery health needs a design capacity above 0, temperatures outside 0–130 °C are dropped. Were one to slip in,
    /// the empty line is skipped on reading — a missing minute, never a wrong one.
    public static func line(_ r: MinuteRecord) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return String(decoding: (try? enc.encode(r)) ?? Data(), as: UTF8.self) + "\n"
    }

    /// Lines that do not decode (a write cut off by a crash) are skipped and counted, never read as an empty minute.
    public static func parse(_ text: String) -> (records: [MinuteRecord], badLines: Int) {
        let dec = JSONDecoder()
        var out: [MinuteRecord] = [], bad = 0
        for line in text.split(whereSeparator: \.isNewline) where !line.isEmpty {
            if let r = try? dec.decode(MinuteRecord.self, from: Data(line.utf8)) { out.append(r) } else { bad += 1 }
        }
        return (out, bad)
    }

    /// File names (of the "yyyy-MM-dd.jsonl" form) older than `keepDays` before `now`, never one of the newest `keepDays` + 1:
    /// a clock set forward (by hand, a bad clock source) makes every day written so far old, and the prune removed them for
    /// good, which setting the clock back did not bring back (T202; past the first wrong midnight again until T206). So a
    /// Mac used now and then keeps 36 days of use, one used daily 35 days. Anything else in the folder is not ours to judge
    /// and is never returned.
    public static func expired(_ names: [String], now: Date, keepDays: Int = keepDays, calendar: Calendar = .current) -> [String] {
        let calendar = dayCalendar(calendar)
        guard let cutoff = calendar.date(byAdding: .day, value: -keepDays, to: calendar.startOfDay(for: now)) else { return [] }
        let keep = fileName(for: cutoff, calendar: calendar)
        return names.filter(isDayFile).sorted().dropLast(keepDays + 1).filter { $0 < keep }
    }

    /// From when the alert and scan logs keep their lines: `keepDays` back, or the oldest day file kept when that is earlier,
    /// so that a clock set forward empties neither log.
    public static func keptSince(_ names: [String], now: Date, calendar: Calendar = .current) -> Date {
        let calendar = dayCalendar(calendar), cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
        let gone = Set(expired(names, now: now, calendar: calendar))
        guard let oldest = names.filter({ isDayFile($0) && !gone.contains($0) }).min(), let start = dayStart(oldest, calendar: calendar) else { return cutoff }
        return min(cutoff, start)
    }

    /// The start of a day file's day; nil for a name that is no date.
    static func dayStart(_ name: String, calendar: Calendar) -> Date? {
        let parts = name.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The day files that may hold minutes of [from, to], oldest first: one day more on each side, since a file is named in
    /// the time zone of the minute it was written in, and after a flight west the last hours stand in "tomorrow's" file
    /// (T206). The readers take the minutes by their time.
    public static func files(from: Date, to: Date, calendar: Calendar = .current) -> [String] {
        let calendar = dayCalendar(calendar)
        guard var d = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: from)),
              let last = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)) else { return [] }
        var out: [String] = []
        while d <= last {
            out.append(fileName(for: d, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 1, to: d) else { break }
            d = next
        }
        return out
    }

    static func isDayFile(_ n: String) -> Bool {
        n.count == 16 && n.hasSuffix(".jsonl") && n.prefix(10).allSatisfy { $0.isNumber || $0 == "-" }
    }
}
