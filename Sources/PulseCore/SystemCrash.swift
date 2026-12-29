import Foundation

/// The whole computer crashed and is up again, as Windows itself writes it down when it starts (T361; owner, 2026-12-28: tell me). That morning a blue screen took what six chats ran; Windows
/// said nothing of it, and three agents searched its log for the cause one after the other.
public struct SystemCrash: Codable, Sendable, Equatable {
    /// When it was up again: the record's own time.
    public var back: Date
    /// The last look of the Steinra that ran until then; nil where none did.
    public var last: Date?
    /// The stop code, "0x116", and the driver the system suspects, "nvlddmkm.sys"; nil where it names none.
    public var stop: String?, driver: String?
    /// The gate's jobs of that last look.
    public var jobs: [String]
    public init(back: Date, last: Date? = nil, stop: String? = nil, driver: String? = nil, jobs: [String] = []) {
        self.back = back; self.last = last; self.stop = stop; self.driver = driver; self.jobs = jobs
    }

    /// When it went down, as near as anybody knows.
    public var at: Date { last ?? back }
    /// Told to him once, by this key in the alerts' log, and only while it is news: a Steinra first opened two days later says nothing.
    public var key: String { "crash-\(Int(back.timeIntervalSince1970))" }
    public static let news: TimeInterval = 86_400
    /// So long after the return each agent finds in `steinra status` why its job is gone.
    public static let forAgents: TimeInterval = 3_600
    public func isForAgents(at now: Date) -> Bool { back.isWithin(Self.forAgents, of: now) }
    /// A state older than this before the return was no last word: Steinra had not run up to the crash.
    static let lastLook: TimeInterval = 1_800

    /// - events: what `WinCrashes.systemQuery` finds, in any order: 1001 with the stop code, and 1019 with the driver where Windows suspects one. A computer that lost its power has neither.
    /// - before: the state the Steinra before this one left.
    public static func latest(_ events: [WinCrashes.Event], before: GateState?, now: Date) -> SystemCrash? {
        guard let stop = events.filter({ $0.id == 1001 && $0.time.isWithin(news, of: now) }).max(by: { $0.time < $1.time }) else { return nil }
        let driver = events.first { $0.id == 1019 && abs($0.time.timeIntervalSince(stop.time)) < 60 }?.data["SuspectedDriver"].flatMap(fileName)
        return crash(back: stop.time, stop: stop.data["param1"].flatMap(code), driver: driver, before: before)
    }

    /// The Mac's half (T352): the same of macOS's own reports of a kernel panic, which it writes as it comes up again.
    public static func latest(panics: [MacPanic], before: GateState?, now: Date) -> SystemCrash? {
        let latest = panics.filter { $0.time.isWithin(news, of: now) }.sorted { $0.time > $1.time }
        guard var first = latest.first else { return nil }
        // One panic can leave two reports, a short one and the whole one, some moments apart: by the earlier of them it is one crash, whichever a start finds.
        for one in latest.dropFirst() where first.time.timeIntervalSince(one.time) < Self.sameCrash { first = MacPanic(time: one.time, driver: first.driver ?? one.driver) }
        return crash(back: first.time, stop: nil, driver: first.driver, before: before)
    }

    static let sameCrash: TimeInterval = 300

    private static func crash(back: Date, stop: String?, driver: String?, before: GateState?) -> SystemCrash {
        // Opened anew within the hour, by an install: the one before it knew the jobs.
        if let told = before?.crash, abs(told.back.timeIntervalSince(back)) < 1 { return told }
        let state = before.flatMap { s in s.closedBy == nil && s.time < back && back.timeIntervalSince(s.time) < lastLook ? s : nil }
        return SystemCrash(back: back, last: state?.time, stop: stop, driver: driver, jobs: state?.running.map(\.name) ?? [])
    }

    /// "0x00000116 (0xffffa609f1102050, …)" -> "0x116".
    static func code(_ text: String) -> String? {
        guard text.hasPrefix("0x"), let n = UInt32(text.dropFirst(2).prefix { $0.isHexDigit }, radix: 16) else { return nil }
        return "0x" + String(n, radix: 16, uppercase: true)
    }

    /// The log's word, shown to him and to agents: a file's plain name, or nothing.
    static func fileName(_ text: String) -> String? {
        (4...64).contains(text.count) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) } ? text : nil
    }
}
