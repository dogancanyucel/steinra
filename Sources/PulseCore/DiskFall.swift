import Foundation

/// The disk on its way to full (T299; owner, 2026-12-25: My jobs tells him of it, and holds or pauses no job for it). That night 43 GB went in six minutes and
/// came back in one: macOS's store of crash symbols wrote itself anew until nothing was left. `AlertEngine`'s lines had been told of by then, hours before.
/// Fed the free space of each look; pure.
public struct DiskFall: Sendable, Equatable {
    public struct Filling: Sendable, Equatable {
        public var free: UInt64
        /// What went in these last seconds, a minute at the most.
        public var lost: UInt64, seconds: TimeInterval
        /// Bytes a second.
        public var pace: Double { Double(lost) / max(seconds, 1) }
        /// Until nothing is left at that pace.
        public var left: TimeInterval { Double(free) / max(pace, 1) }
        public init(free: UInt64, lost: UInt64, seconds: TimeInterval) { self.free = free; self.lost = lost; self.seconds = seconds }
    }

    /// It is told of when nothing would be left within this time.
    public static let soon: TimeInterval = 600
    /// At the pace of each of two such stretches in a row: a big copy that has ended is no fall.
    static let stretch: TimeInterval = 15
    /// Less than this in both together is a build's, which gives it back.
    static let least: UInt64 = 1_500_000_000
    /// It is over when the last minute's pace would take this long, or nothing went.
    public static let calm: TimeInterval = 1200
    static let window: TimeInterval = 60
    /// Two looks further apart had a sleep between them, or a clock set forward: what lies before says nothing of the pace.
    static let maxGap: TimeInterval = 20

    private struct Look: Sendable, Equatable { var at: Date, free: UInt64 }
    private var looks: [Look] = []
    /// When what goes now began to go.
    private var since: Date?
    /// nil while it is not filling up.
    public private(set) var filling: Filling?

    public init() {}

    /// - free: nil when it could not be read, which is no news.
    public mutating func take(_ free: UInt64?, at now: Date) {
        guard let free else { return }
        // A look later than now: the clock was set back.
        if let last = looks.last, !(0...Self.maxGap).contains(now.timeIntervalSince(last.at)) { looks = []; (filling, since) = (nil, nil) }
        looks.append(Look(at: now, free: free))
        // One look older than the window stays, for the pace of a whole minute.
        while looks.count > 2, now.timeIntervalSince(looks[1].at) >= Self.window { looks.removeFirst() }
        func gone(from a: Look) -> Filling { Filling(free: free, lost: a.free > free ? a.free - free : 0, seconds: now.timeIntervalSince(a.at)) }
        if let since {
            let minute = gone(from: looks.first { $0.at >= since } ?? looks[0])
            if minute.lost > 0, minute.left <= Self.calm { filling = minute } else { (filling, self.since) = (nil, nil) }
        } else if let middle = look(before: now - Self.stretch), let start = look(before: middle.at - Self.stretch), start.free > middle.free, middle.free > free,
                  start.free - free >= Self.least,
                  [(start, middle), (middle, Look(at: now, free: free))].allSatisfy({ a, b in
                      Filling(free: free, lost: a.free - b.free, seconds: b.at.timeIntervalSince(a.at)).left <= Self.soon
                  }) {
            // The calm before it reaches into the first stretch and says nothing of its pace: with it the one notice there is promised twice the time (T308). It began at the
            // earliest look since which it went as fast (95 %) as since any later one.
            let from = looks.filter { (start.at...middle.at).contains($0.at) }, fastest = from.map { gone(from: $0).pace }.max() ?? 0
            let began = from.first { gone(from: $0).pace >= 0.95 * fastest } ?? start
            (filling, since) = (gone(from: began), began.at)
        }
    }

    /// The last look at or before that moment.
    private func look(before moment: Date) -> Look? { looks.last { $0.at <= moment } }
}

/// Who writes while the disk fills up.
public enum DiskWriter: Codable, Sendable, Equatable {
    /// What one chat's programs wrote, or one program that is nobody's, in the last minute.
    case program(name: String, of: String?, bytes: UInt64)
    /// No program that runs now wrote that much: it is macOS itself, which does not show what its own services write, or one that has ended.
    case nobodySeen
    /// macOS itself, moving to the SSD what does not fit in the memory (T304): `bytes` in the last minute. The renders of 2026-12-25 04:50 took 12 GB of the disk so, and it was put down to nobody.
    case memory(bytes: UInt64)

    /// nil where that is under half of what went: then a program is looked for.
    public static func swap(_ grown: UInt64, filling: DiskFall.Filling) -> DiskWriter? {
        grown >= SwapWatch.least && Double(grown) >= 0.5 * Double(filling.lost) ? .memory(bytes: grown) : nil
    }
}

/// Which earlier reads of the process list are kept, and which one who writes is held against: one rule for both systems (T308 on Windows, T319 on the Mac).
public enum EarlierLooks {
    /// Kept half a minute apart, and compared with once this old: over two seconds one burst is everything.
    public static let apart: TimeInterval = 30, least: TimeInterval = 10

    /// The looks with a new one, when it is time for one; two of them.
    public static func with<L>(_ looks: [L], at now: Date, time: (L) -> Date, new: () -> L) -> [L] {
        guard !(looks.last.map(time)?.isWithin(apart, of: now) ?? false) else { return looks }
        // One that lies ahead: the clock was set back.
        return looks.filter { time($0) < now }.suffix(1) + [new()]
    }

    /// The newest that is old enough, else the oldest there is; and the one before it.
    public static func pair<L>(_ looks: [L], now: Date, time: (L) -> Date) -> (before: L, older: L?)? {
        guard let before = looks.last(where: { now.timeIntervalSince(time($0)) >= least }) ?? looks.first else { return nil }
        return (before, looks.first { time($0) < time(before) })
    }
}

public enum DiskWriters {
    /// Who wrote less than this share of what went is not named for it.
    static let share = 0.25
    /// Programs that wrote less are left out, and this many of the others are asked whose they are: that reads files.
    static let least: UInt64 = 20 << 20, asked = 24

    /// What each process had written at an earlier read of the list.
    public struct Before: Sendable, Equatable {
        public var at: Date, written: [JobKey: UInt64]
        public init(_ rows: [ProcessRow], at: Date) {
            self.at = at
            written = Dictionary(rows.map { (JobKey($0), $0.written) }, uniquingKeysWith: { a, _ in a })
        }
        /// What it has written since: all of it when it began after this read, nothing when nobody knows.
        func since(_ r: ProcessRow) -> UInt64 {
            let was = written[JobKey(r)] ?? (r.started.map { $0 >= at } == true ? 0 : r.written)
            return r.written > was ? r.written - was : 0
        }
    }

    /// - before: nil when there was no earlier read: then nobody can say, and neither does this. - older: the read before that one, for how much it was in the last minute.
    /// - name: what the program is called. - owner: the chat each of these works for, by pid.
    public static func biggest(_ rows: [ProcessRow], before: Before?, older: Before? = nil, now: Date, filling: DiskFall.Filling, name: (ProcessRow) -> String,
                               owner: ([Int32]) -> [Int32: String]) -> DiskWriter? {
        guard let before, case let interval = now.timeIntervalSince(before.at), interval >= 1 else { return nil }
        let wrote = rows.map { (row: $0, bytes: before.since($0)) }.filter { $0.bytes >= least }.sorted { $0.bytes > $1.bytes }.prefix(asked)
        let whose = owner(wrote.map(\.row.pid))
        var sums: [String: (name: String, of: String?, bytes: UInt64, minute: Double)] = [:]
        for w in wrote {
            let of = whose[w.row.pid], called = name(w.row), key = of.map { "chat " + $0 } ?? "program " + called
            // The first of a chat's is its biggest.
            let sum = sums[key] ?? (called, of, 0, 0)
            sums[key] = (sum.name, sum.of, sum.bytes + w.bytes, sum.minute + lastMinute(w.row, now: now, before: before, older: older))
        }
        // The read may be older than the fall: what was written since is held whole against what went.
        guard let top = sums.values.max(by: { ($0.bytes, $1.name) < ($1.bytes, $0.name) }), Double(top.bytes) * max(1, filling.seconds / interval) >= share * Double(filling.lost) else { return .nobodySeen }
        return .program(name: top.name, of: top.of, bytes: UInt64(top.minute))
    }

    /// What it wrote in the last minute. Between two reads as if at one pace; further back than the older one it is what was seen, never made up: a program that had begun 43 s before was
    /// said to have written 17.5 GB, and 12.5 were all it had (T308). Held against one read alone, the pace since then, and no more than it has written in its life.
    static func lastMinute(_ r: ProcessRow, now: Date, before: Before, older: Before?) -> Double {
        let minute = DiskFall.window, age = r.started.map { now.timeIntervalSince($0) } ?? .infinity
        func seen(_ b: Before) -> (seconds: TimeInterval, bytes: Double) { (max(min(now.timeIntervalSince(b.at), age), 1), Double(b.since(r))) }
        let near = seen(before)
        guard near.seconds < minute, let far = older.map(seen), far.seconds > near.seconds, far.bytes >= near.bytes else { return min(near.bytes * minute / near.seconds, Double(r.written)) }
        return far.seconds <= minute ? far.bytes : near.bytes + (far.bytes - near.bytes) * (minute - near.seconds) / (far.seconds - near.seconds)
    }
}
