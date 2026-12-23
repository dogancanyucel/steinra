import Foundation

/// What the desktop widget shows (T48, DECISIONS 2026-11-21): written by Steinra into the app group's folder, read by
/// the sandboxed widget extension, which reads nothing else. The sentences arrive already written in Steinra's own
/// language — the widget has no catalogs (they would add 1.3 MB to it) and cannot see the owner's language choice.
public struct WidgetStatus: Codable, Sendable, Equatable {
    /// Memory pressure as the widget colours it. Its own type, not PulseCore's `PressureLevel`: the widget links only
    /// this module, and PulseCore would make it 1.35 MB instead of ~0.1 MB (measured 2026-11-21).
    public enum Pressure: String, Codable, Sendable { case unknown, normal, warning, critical }

    /// When Steinra wrote it; the widget shows it, since macOS redraws widgets on its own budget, not live.
    public var written: Date
    public var pressure: Pressure
    /// "Memory".
    public var memoryTitle: String
    /// The free memory alone ("12.3 GB"), the small widget's big number; "—" before the first reading.
    public var memoryFree: String
    /// "Pressure Normal".
    public var pressureText: String
    /// "Free 12.3 GB · Pressure Normal", the medium widget's memory line.
    public var memoryLine: String
    /// "Disk free 158 GB"; nil while the startup disk was not read.
    public var diskLine: String?
    /// "Why is it slow?" in one sentence.
    public var slowLine: String
    /// "My jobs".
    public var jobsTitle: String
    /// At most `maxJobLines` lines: running jobs first, then how many wait; one "no jobs" line when there are none.
    public var jobLines: [String]
    /// `written` as the clock shows it in Steinra's language ("16:58").
    public var writtenText: String
    /// The same with its day ("Dec 21, 16:58"), shown once the numbers are old: the clock alone reads as today's. nil in a
    /// file a Steinra before T196 wrote.
    public var writtenDayText: String?

    public static let maxJobLines = 3

    /// Numbers this old are no longer the Mac's: Steinra, while it runs, writes every 15 minutes even when nothing changed
    /// (`WidgetPacing.keepGap`), so an hour without it means it was quit.
    public static let oldAfter: TimeInterval = 3600

    /// Whether the numbers may no longer be the Mac's at `now`: written an hour ago or more, or dated ahead of the clock (set
    /// back since), when their age is not known. A few seconds ahead are the clock's own corrections.
    public func isOld(at now: Date) -> Bool {
        let age = now.timeIntervalSince(written)
        return age >= Self.oldAfter || age < -60
    }

    /// When the widget has to be drawn: now, and at the moment these numbers turn old, which nobody is left to announce.
    public func drawDates(now: Date) -> [Date] { isOld(at: now) ? [now] : [now, written.addingTimeInterval(Self.oldAfter)] }

    public init(written: Date, pressure: Pressure, memoryTitle: String, memoryFree: String, pressureText: String,
                memoryLine: String, diskLine: String?, slowLine: String, jobsTitle: String, jobLines: [String],
                writtenText: String, writtenDayText: String? = nil) {
        self.written = written; self.pressure = pressure; self.memoryTitle = memoryTitle; self.memoryFree = memoryFree
        self.pressureText = pressureText; self.memoryLine = memoryLine; self.diskLine = diskLine; self.slowLine = slowLine
        self.jobsTitle = jobsTitle; self.jobLines = Array(jobLines.prefix(Self.maxJobLines)); self.writtenText = writtenText
        self.writtenDayText = writtenDayText
    }

    /// The app group both sides are signed with: the owner's team, then `ThisApp.bundleID` (WidgetStatusTests holds the
    /// two equal; bundle.sh signs with this name). Team-prefixed, so a Developer ID build needs no provisioning profile
    /// (measured with Apple Development on the T48 probe, 2026-11-21). A build signed by another team, or ad hoc,
    /// reaches no container: its widget shows the "open Steinra once" line.
    public static let appGroup = "9V3ZFD8DXN.com.dogancanyucel.steinra"
    public static let fileName = "widget-status.json"

    /// The two kinds macOS knows the widgets by; renaming one drops the widget from every desktop that holds it.
    public static let smallKind = "memory"
    public static let mediumKind = "mac-and-jobs"
}
