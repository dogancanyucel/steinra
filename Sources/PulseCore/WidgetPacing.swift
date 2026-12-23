import Foundation
import PulseWidgetData

/// When Steinra writes the file and asks macOS to redraw the widget. macOS redraws widgets on a budget it keeps per
/// app, so every sample (5 s) cannot be a redraw: what the owner acts on — the pressure colour and the jobs — goes out
/// within `urgentGap`; the rest (free memory, disk, the slow line) at most every `quietGap`, and the same numbers again every
/// `keepGap`, so the widget can tell a quiet Mac from a Steinra that was quit (`WidgetStatus.isOld`).
public struct WidgetPacing: Sendable, Equatable {
    public enum Step: Sendable, Equatable { case skip, write, writeAndReload }

    public static let urgentGap: TimeInterval = 30
    public static let writeGap: TimeInterval = 60
    public static let quietGap: TimeInterval = 300
    public static let keepGap: TimeInterval = 900

    public private(set) var last: WidgetStatus?
    /// What the widget shows: `last` as it was at the last redraw.
    private var drawn: WidgetStatus?
    public private(set) var lastWrite: Date?
    public private(set) var lastReload: Date?
    /// An urgent change was written while a redraw was too soon; the next step may redraw it.
    public private(set) var reloadOwed = false

    public init() {}

    public mutating func step(_ new: WidgetStatus, now: Date) -> Step {
        // Written later than now: the clock was set back, and every gap below would wait until it is back where it was.
        guard let last, let lastWrite, lastWrite <= now else { return commit(new, now: now, reload: true) }
        let urgent = new.pressure != last.pressure || new.jobLines != last.jobLines || new.jobsTitle != last.jobsTitle
        let changed = Self.withoutTime(new) != Self.withoutTime(last)
        let sinceReload = lastReload.map { now.timeIntervalSince($0) } ?? .infinity
        if urgent || reloadOwed {
            if sinceReload >= Self.urgentGap { return commit(new, now: now, reload: true) }
            reloadOwed = true
            return urgent ? commit(new, now: now, reload: false) : .skip
        }
        // Written while a redraw was too soon, and unchanged since: it waited for the next write, a quarter of an hour (T206).
        let isDue = sinceReload >= Self.quietGap, undrawn = drawn.map { Self.withoutTime(new) != Self.withoutTime($0) } ?? true
        guard now.timeIntervalSince(lastWrite) >= (changed ? Self.writeGap : Self.keepGap) || isDue && undrawn else { return .skip }
        return commit(new, now: now, reload: isDue)
    }

    private mutating func commit(_ new: WidgetStatus, now: Date, reload: Bool) -> Step {
        last = new
        lastWrite = now
        if reload { (lastReload, drawn, reloadOwed) = (now, new, false) }
        return reload ? .writeAndReload : .write
    }

    /// The same status with its time cleared: a new clock alone is not a change.
    private static func withoutTime(_ s: WidgetStatus) -> WidgetStatus {
        var s = s
        s.written = .distantPast
        s.writtenText = ""
        s.writtenDayText = nil
        return s
    }
}
