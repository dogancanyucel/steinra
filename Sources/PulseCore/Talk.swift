import Foundation

/// Whether he talks to a program in a terminal, told look by look from whether that terminal gives it his keys as he presses them (T236). Two looks in a row: one alone
/// also falls on an ffmpeg that has just begun under a script. And for a while after the last one: some agents give the terminal back while they answer, but a build that
/// asked y or n once is a job again; kept for good, it had left his run order and was never eased off (T239). Not while a known agent runs under it: `make chat` was
/// queued and paused in the middle of a long answer of codex's (T240).
public struct Talk: Sendable, Equatable {
    private var since: Date?, last: Date?
    public private(set) var isOn = false
    public static let lasts: TimeInterval = 600

    public init() {}

    /// - runsAgent: a known agent runs in the row now: a talk that is on goes on, and its name alone begins none (a script that calls `gemini -p`).
    public mutating func look(readsKeys: Bool, runsAgent: Bool, now: Date) {
        guard readsKeys else {
            since = nil
            isOn = isOn && (runsAgent || last?.isWithin(Self.lasts, of: now) ?? false)
            return
        }
        if let since, since < now { isOn = true }
        since = min(since ?? now, now)
        // Once a minute is enough for ten: a moment that moved at every look had each row drawn again.
        if !(last?.isWithin(60, of: now) ?? false) { last = now }
    }
}
