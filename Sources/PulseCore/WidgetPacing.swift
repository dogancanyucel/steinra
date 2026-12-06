import Foundation
import PulseWidgetData

/// When Steinra writes the file and asks macOS to redraw the widget. macOS redraws widgets on a budget it keeps per
/// app, so every sample (5 s) cannot be a redraw: what the owner acts on — the pressure colour and the jobs — goes out
/// within `urgentGap`; the rest (free memory, disk, the slow line) at most every `quietGap`.
public struct WidgetPacing: Sendable, Equatable {
    public enum Step: Sendable, Equatable { case skip, write, writeAndReload }

    public static let urgentGap: TimeInterval = 30
    public static let writeGap: TimeInterval = 60
    public static let quietGap: TimeInterval = 300

    public private(set) var last: WidgetStatus?
    public private(set) var lastWrite: Date?
    public private(set) var lastReload: Date?
    /// An urgent change was written while a redraw was too soon; the next step may redraw it.
    public private(set) var reloadOwed = false

    public init() {}

    public mutating func step(_ new: WidgetStatus, now: Date) -> Step {
        guard let last, let lastWrite else { return commit(new, now: now, reload: true) }
        let urgent = new.pressure != last.pressure || new.jobLines != last.jobLines || new.jobsTitle != last.jobsTitle
        let changed = Self.withoutTime(new) != Self.withoutTime(last)
        let sinceReload = lastReload.map { now.timeIntervalSince($0) } ?? .infinity
        if urgent || reloadOwed {
            if sinceReload >= Self.urgentGap { return commit(new, now: now, reload: true) }
            reloadOwed = true
            return urgent ? commit(new, now: now, reload: false) : .skip
        }
        guard changed, now.timeIntervalSince(lastWrite) >= Self.writeGap else { return .skip }
        return commit(new, now: now, reload: sinceReload >= Self.quietGap)
    }

    private mutating func commit(_ new: WidgetStatus, now: Date, reload: Bool) -> Step {
        last = new
        lastWrite = now
        if reload { lastReload = now; reloadOwed = false }
        return reload ? .writeAndReload : .write
    }

    /// The same status with its time cleared: a new clock alone is not a change.
    private static func withoutTime(_ s: WidgetStatus) -> WidgetStatus {
        var s = s
        s.written = .distantPast
        s.writtenText = ""
        return s
    }
}
