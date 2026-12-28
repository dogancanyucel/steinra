import Foundation

// Stuck crash reporters (owner, 2026-12-13): an unattended crash reporter left behind by a program that ended spins at
// ~97 % of a core and never ends (Unreal's CrashReportClient after a Sinew cook ran 2 d 5.5 h at 98 %, and Steinra said
// nothing). Pure rule; Sampler feeds it the process list it already reads every minute, Monitor rings it once per
// process and "Why is it slow?" offers its Quit behind a confirmation. Nothing is ever quit by itself (hard rule).
// On Windows any other program that has given its exit code and goes round in its own exit is told the same way (T343):
// an Unreal took a whole core so for four hours, with 8.1 GB of commit, and Steinra said nothing.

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
    /// The program itself has ended and not gone (`WinProcess.hasEnded`); false for a reporter, whose program did. The sentence is another one.
    public var hasEnded: Bool

    public init(key: String, process: JobKey, name: String, percent: Int, since: Date, hasEnded: Bool = false) {
        (self.key, self.process, self.name, self.percent, self.since, self.hasEnded) = (key, process, name, percent, since, hasEnded)
    }
}

public struct StuckWatch: Sendable {
    /// The reporters known to spin when left unattended, by executable name: Unreal's for games and for the editor.
    public static let reporters: Set<String> = ["CrashReportClient", "CrashReportClientEditor"]  // not words: executable names
    /// Half a core, held for 15 minutes: a reporter at work sends its report in seconds and ends.
    public static let busyShare = 0.5
    public static let minutes = 15
    /// Two reads further apart than this (the Mac slept, Steinra was quit), or a second one dated before the first (the
    /// clock was set back), say nothing about the time between: the stretch starts again.
    public static let maxGap: TimeInterval = 300

    struct Track: Sendable {
        var name: String
        var process: JobKey
        var hasEnded: Bool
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
        step(rows.compactMap { r in
            let name = String(r.path.split(separator: "/").last ?? "")
            guard r.uid == myUID, r.ppid == 1, Self.reporters.contains(name) else { return nil }
            return (name, JobKey(pid: r.pid, started: r.started), r.cpuNanos, false)
        }, at: now)
    }

    /// Windows (T145): the same rule on this sign-in session's processes (`WorkProbe.read` keeps to them, as the Mac
    /// keeps to the owner's uid). Windows never re-parents an orphan, so a reporter is orphaned when no process in the
    /// list has its parent pid with a start no later than its own (a parent pid taken by a newer process is not its
    /// program). Executable names ignore case on Windows; the name shown keeps the reporter's own spelling.
    /// A program that has ended is watched from the first read that says so, whoever started it; Windows' own are left alone (hard rule).
    public mutating func observe(_ rows: [WinProcess], at now: Date) -> [StuckFinding] {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return step(rows.compactMap { r in
            let name = WinWork.displayName(r.path), key = JobKey(pid: r.pid, started: r.started)
            if r.hasEnded { return WinWork.isWindows(r.path) ? nil : (name, key, r.cpuNanos, true) }
            guard Self.reporters.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
            // A start Windows did not give: the parent is taken as alive (a quiet miss over a false notice).
            guard WinWork.parent(of: r, in: byPID) == nil else { return nil }
            return (name, key, r.cpuNanos, false)
        }, at: now)
    }

    /// One read of the watched reporters (name, process, CPU time so far): the busy stretch of each, and the ones stuck now.
    private mutating func step(_ reporters: [(name: String, process: JobKey, cpuNanos: UInt64, hasEnded: Bool)], at now: Date) -> [StuckFinding] {
        var seen: [String: Track] = [:]
        for (name, process, cpuNanos, hasEnded) in reporters {
            let key = "stuck:\(process.pid):\(Int(process.started))"
            var t = tracks[key] ?? Track(name: name, process: process, hasEnded: hasEnded, lastNanos: cpuNanos, lastTime: now)
            t.hasEnded = hasEnded
            let gap = now.timeIntervalSince(t.lastTime)
            if gap < 0 || gap > Self.maxGap || cpuNanos < t.lastNanos {
                t.since = nil
            } else if gap > 0 {
                let share = Double(cpuNanos - t.lastNanos) / 1e9 / gap
                if share >= Self.busyShare {
                    if t.since == nil { t.since = t.lastTime; t.sinceNanos = t.lastNanos }
                } else {
                    t.since = nil
                }
            }
            t.lastNanos = cpuNanos
            t.lastTime = now
            seen[key] = t
        }
        tracks = seen
        return seen.compactMap { key, t -> StuckFinding? in
            guard let since = t.since, now.timeIntervalSince(since) >= Double(Self.minutes * 60) else { return nil }
            let share = Double(t.lastNanos - t.sinceNanos) / 1e9 / now.timeIntervalSince(since)
            return StuckFinding(key: key, process: t.process, name: t.name, percent: Int((share * 100).rounded()), since: since, hasEnded: t.hasEnded)
        }.sorted { $0.since < $1.since }
    }

    /// The findings that ring now: one notice per process for good, as the leak notice. `rung` holds every stuck key in
    /// the alert log and every one rung since, so a relaunch never rings the same process again.
    public static func toRing(_ findings: [StuckFinding], rung: Set<String>, now: Date) -> [Alert] {
        findings.filter { !rung.contains($0.key) }.map {
            Alert(kind: .stuckReporter, key: $0.key,
                  facts: .stuckReporter(app: $0.name, percent: $0.percent, minutes: Int(now.timeIntervalSince($0.since) / 60), hasEnded: $0.hasEnded ? true : nil),
                  time: now)
        }
    }
}
