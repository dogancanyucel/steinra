import Foundation

// Stuck crash reporters (owner, 2026-12-13): an unattended crash reporter left behind by a program that ended spins at
// ~97 % of a core and never ends (Unreal's CrashReportClient after a Sinew cook ran 2 d 5.5 h at 98 %, and Steinra said
// nothing). Pure rule; Sampler feeds it the process list it already reads every minute, Monitor rings it once per
// process and "Why is it slow?" offers its Quit behind a confirmation. Nothing is ever quit by itself (hard rule).

/// A crash reporter that has held at least half a core since `since`, with nobody left to report to.
public struct StuckFinding: Sendable, Equatable {
    /// What the alert log keeps, so the same process never rings twice (`stuck:<pid>:<start>`).
    public var key: String
    /// pid and start together: the Quit reaches only this process, never one that took its pid later.
    public var process: JobKey
    public var name: String
    /// Its average share of one core since `since`, in percent of one core (98 = 98 % of a core).
    public var percent: Int
    public var since: Date
}

public struct StuckWatch: Sendable {
    /// The reporters known to spin when left unattended, by executable name: Unreal's for games and for the editor.
    public static let reporters: Set<String> = ["CrashReportClient", "CrashReportClientEditor"]  // not words: executable names
    /// Half a core, held for 15 minutes: a reporter at work sends its report in seconds and ends.
    public static let busyShare = 0.5
    public static let minutes = 15
    /// Two reads further apart than this (the Mac slept, Steinra was quit) say nothing about the time between: the
    /// stretch starts again.
    public static let maxGap: TimeInterval = 300

    struct Track: Sendable {
        var name: String
        var process: JobKey
        var lastNanos: UInt64
        var lastTime: Date
        /// When the current busy stretch began, and the reporter's CPU time then; nil while not busy.
        var since: Date?
        var sinceNanos: UInt64 = 0
    }

    private var tracks: [String: Track] = [:]

    public init() {}

    /// Takes one read of every process and returns the reporters stuck now. Only the owner's own processes whose
    /// parent is gone (launchd adopted them) are watched: a reporter whose program still runs is showing its window.
    public mutating func observe(_ rows: [ProcessRow], myUID: UInt32, at now: Date) -> [StuckFinding] {
        var seen: [String: Track] = [:]
        for r in rows where r.uid == myUID && r.ppid == 1 {
            let name = String(r.path.split(separator: "/").last ?? "")
            guard Self.reporters.contains(name) else { continue }
            let process = JobKey(pid: r.pid, started: r.started)
            let key = "stuck:\(r.pid):\(Int(process.started))"
            var t = tracks[key] ?? Track(name: name, process: process, lastNanos: r.cpuNanos, lastTime: now)
            let gap = now.timeIntervalSince(t.lastTime)
            if gap > Self.maxGap || r.cpuNanos < t.lastNanos {
                t.since = nil
            } else if gap > 0 {
                let share = Double(r.cpuNanos - t.lastNanos) / 1e9 / gap
                if share >= Self.busyShare {
                    if t.since == nil { t.since = t.lastTime; t.sinceNanos = t.lastNanos }
                } else {
                    t.since = nil
                }
            }
            t.lastNanos = r.cpuNanos
            t.lastTime = now
            seen[key] = t
        }
        tracks = seen
        return seen.compactMap { key, t -> StuckFinding? in
            guard let since = t.since, now.timeIntervalSince(since) >= Double(Self.minutes * 60) else { return nil }
            let share = Double(t.lastNanos - t.sinceNanos) / 1e9 / now.timeIntervalSince(since)
            return StuckFinding(key: key, process: t.process, name: t.name, percent: Int((share * 100).rounded()), since: since)
        }.sorted { $0.since < $1.since }
    }

    /// The findings that ring now: one notice per process for good, as the leak notice. `rung` holds every stuck key in
    /// the alert log and every one rung since, so a relaunch never rings the same process again.
    public static func toRing(_ findings: [StuckFinding], rung: Set<String>, now: Date) -> [Alert] {
        findings.filter { !rung.contains($0.key) }.map {
            Alert(kind: .stuckReporter, key: $0.key,
                  facts: .stuckReporter(app: $0.name, percent: $0.percent, minutes: Int(now.timeIntervalSince($0.since) / 60)),
                  time: now)
        }
    }
}
