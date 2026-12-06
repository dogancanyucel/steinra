import Foundation

// T43 leak warning (owner, 2026-11-20, DECISIONS "T43"): one process whose lowest footprint of each clock hour never
// falls for 4 hours and ends at least 1 GB above where it started. Pure rule; Sampler feeds it, Monitor rings it once.

/// One process as the leak rule sees it. `started` and `pid` together name the process: a pid alone is reused by
/// macOS, and a new process under an old pid must start its hours again.
public struct WatchedProcess: Sendable, Equatable {
    public var pid: Int32
    public var started: Date?
    public var path: String
    public var name: String
    public var group: AppGroup
    public var footprint: UInt64

    public init(pid: Int32, started: Date?, path: String, name: String, group: AppGroup, footprint: UInt64) {
        self.pid = pid; self.started = started; self.path = path; self.name = name; self.group = group
        self.footprint = footprint
    }

    /// What the alert log keeps, so the same process never rings twice — not even after Steinra is relaunched. The
    /// start time is part of it; when it was not read, the path stands in (a reused pid is almost never the same path).
    public var leakKey: String {
        let born = started.map { String(Int($0.timeIntervalSince1970)) } ?? "p" + String(Self.stableHash(path), radix: 16)
        return "leak:\(pid):\(born)"
    }

    /// FNV-1a: the same number on every launch (Swift's `hashValue` is seeded per launch), and the log keeps no path.
    static func stableHash(_ s: String) -> UInt64 {
        s.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}

/// A process that grew the way a leak grows.
public struct LeakFinding: Sendable, Equatable {
    public var key: String
    public var pid: Int32
    public var name: String
    public var group: AppGroup
    /// The lowest footprint of the first and of the last hour of the run.
    public var fromBytes: UInt64
    public var toBytes: UInt64
    public var hours: Int
}

public struct LeakWatch: Sendable {
    /// The owner's threshold (2026-11-20): 4 hours, at least 1 GB more. GB is the app's GB (1024³), as every memory
    /// figure Steinra shows.
    public static let hours = 4
    public static let growth: UInt64 = 1_073_741_824
    /// An hour with fewer reads is not an hour of watching (the Mac slept, Steinra was quit): it breaks the run, so
    /// a process is never judged on a few minutes of an hour. Steinra reads every process at least once a minute.
    public static let minReadsPerHour = 30
    /// "Never falls" allows this much: a floor a few megabytes lower is noise, not memory given back.
    public static let slackFraction = 0.03
    public static let slackBytes: UInt64 = 50 * 1_048_576

    struct Floor: Sendable, Equatable { var hour: Int; var bytes: UInt64 }

    struct Track: Sendable {
        var name: String
        var group: AppGroup
        var pid: Int32
        var hour: Int
        var hourMin: UInt64
        var hourReads: Int
        /// The finished hours' floors, oldest first; at most `hours + 1`.
        var floors: [Floor] = []
        var leak: LeakFinding?
    }

    private var tracks: [String: Track] = [:]
    public var watching: Int { tracks.count }

    public init() {}

    /// Takes one read of every process and returns the processes that hold the leak rule now. A process missing from
    /// `processes` has ended and is forgotten. macOS's own processes are not watched (DECISIONS T43).
    public mutating func observe(_ processes: [WatchedProcess], at now: Date) -> [LeakFinding] {
        let hour = Int((now.timeIntervalSince1970 / 3600).rounded(.down))
        var seen: [String: Track] = [:]
        seen.reserveCapacity(processes.count)
        for p in processes where p.group != .system {
            let key = p.leakKey
            var t = tracks[key] ?? Track(name: p.name, group: p.group, pid: p.pid, hour: hour, hourMin: p.footprint, hourReads: 0)
            if t.hour != hour {
                close(&t, key: key)
                t.hour = hour; t.hourMin = p.footprint; t.hourReads = 0
            }
            t.hourMin = min(t.hourMin, p.footprint)
            t.hourReads += 1
            seen[key] = t
        }
        tracks = seen
        return tracks.values.compactMap(\.leak).sorted { $0.toBytes - $0.fromBytes > $1.toBytes - $1.fromBytes }
    }

    /// Ends the track's current hour: its floor counts only when it was watched enough. An hour not watched (too few
    /// reads, or none at all between two reads) is simply missing, and `judge` refuses a run with a hole in it.
    private func close(_ t: inout Track, key: String) {
        if t.hourReads >= Self.minReadsPerHour {
            t.floors.append(Floor(hour: t.hour, bytes: t.hourMin))
            if t.floors.count > Self.hours + 1 { t.floors.removeFirst(t.floors.count - Self.hours - 1) }
        }
        t.leak = Self.judge(t.floors).map {
            LeakFinding(key: key, pid: t.pid, name: t.name, group: t.group, fromBytes: $0.from, toBytes: $0.to, hours: Self.hours)
        }
    }

    /// `hours + 1` floors of back-to-back hours, none lower than the one before by more than the slack, the last at
    /// least `growth` above the first.
    static func judge(_ floors: [Floor]) -> (from: UInt64, to: UInt64)? {
        guard floors.count == hours + 1 else { return nil }
        for (a, b) in zip(floors, floors.dropFirst()) {
            guard b.hour == a.hour + 1 else { return nil }
            let slack = max(slackBytes, UInt64(Double(a.bytes) * slackFraction))
            if b.bytes + slack < a.bytes { return nil }
        }
        let first = floors[0].bytes, last = floors[floors.count - 1].bytes
        return last >= first && last - first >= growth ? (first, last) : nil
    }

    /// The findings that ring now: one alert per process for good (owner, 2026-11-20). `rung` holds every leak key in
    /// the alert log and every one rung since, so neither a long run nor a relaunch rings the same process again.
    public static func toRing(_ findings: [LeakFinding], rung: Set<String>, now: Date) -> [Alert] {
        findings.filter { !rung.contains($0.key) }.map {
            Alert(kind: .leak, key: $0.key, facts: .leak(app: $0.name, fromBytes: $0.fromBytes, toBytes: $0.toBytes, hours: $0.hours),
                  time: now)
        }
    }
}
