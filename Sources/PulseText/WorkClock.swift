import Foundation
import PulseCore

/// A My jobs row's clock texts, made by the row's section at each read of the process list (every 5 s). Read inside
/// the row, a row whose job held still drew nothing new (an equal item is not drawn again) and its age stuck: T144
/// (2026-12-18) saw `tail · 11s` over 20 s on a process ps gave 74 s. As texts, a row draws again only when one reads
/// differently: each read under a minute, once a minute after.
public struct WorkClock: Equatable, Sendable {
    /// "2m", or "" when the start is unread.
    public var age: String
    /// How long an idle Claude Code session has been quiet; nil for a working one and every other row.
    public var idle: String?

    public init(started: Date?, session: SessionActivity.State?, now: Date) {
        age = started.map { Format.shortDuration(max(0, now.timeIntervalSince($0))) } ?? ""
        if case .idle(let since)? = session { idle = Format.shortDuration(max(0, now.timeIntervalSince(since))) }
    }
}
