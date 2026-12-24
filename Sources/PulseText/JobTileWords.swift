import Foundation
import PulseCore

/// The four numbers over Windows' My jobs (T229); nil is drawn as a dash: not read yet, or nobody can say, and never as a zero.
public struct JobTileWords: Equatable, Sendable {
    public var running: String?, waiting: String?, paused: String?
    /// When the PC is free of all of it (`JobTimes.allDone`).
    public var free: String?

    /// - jobsRead: the process list was read. - gateRead: the gate has looked: before that nobody knows who waits.
    public init(_ cards: JobCards, times: JobTimes, jobsRead: Bool, gateRead: Bool) {
        guard jobsRead else { return }
        (running, paused) = (numberText(cards.running), numberText(cards.paused))
        guard gateRead else { return }
        waiting = numberText(cards.waiting)
        free = times.allDone(cards).map { $0 > 0 ? Format.shortDuration($0) : Format.minutes(0) }
    }
}
