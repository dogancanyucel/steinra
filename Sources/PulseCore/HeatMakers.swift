import Foundation

/// A program that uses much of the processor while a job waits for the machine to cool, as named to the agent that waits (T208, Gatherfall
/// 2026-12-22): its jobs waited "for the chip" while eight test runners and a Blender outside the gate made the heat, and nobody said who.
public struct HeatMaker: Codable, Sendable, Equatable {
    public var name: String
    /// How many of it work at once: eight test runners are one name.
    public var count: Int
    /// Of one core, all of them together: 744 = seven cores and a half.
    public var percent: Double
    /// Where the busiest of them works: which project, and so which session to ask. nil when unread.
    public var folder: String?
    public init(name: String, count: Int, percent: Double, folder: String? = nil) {
        self.name = name; self.count = count; self.percent = percent; self.folder = folder
    }
}

/// Who uses the processor, from two process lists. Processor use, not heat: no sensor says which program a degree comes from, and the
/// lines say so.
public enum HeatMakers {
    public static let maxListed = 3
    /// Lists further apart than this say nothing about now: an idle program's hour of work was named for one look (T209).
    public static let maxGap: TimeInterval = 15
    /// Below this a program adds little heat (the conductor's own line).
    public static let minPercent = Conductor.heatFloor

    /// Whether a look names them: a job waits for heat, and nothing else asks for the read.
    public static func wanted(_ reasons: [String: GateWait]) -> Bool {
        reasons.values.contains { if case .heat = $0 { true } else { false } }
    }

    /// - previous: each process's `cpuNanos` in the list before, `interval` seconds ago; empty on the first read, which says nothing.
    ///   One that is not in it began since: it is judged over its own life, or test runners of two seconds each would never be named.
    /// - folder: a process's working folder; asked only for the few that are named.
    public static func top(_ rows: [ProcessRow], previous: [Int32: UInt64], interval: TimeInterval, now: Date, folder: (Int32) -> String?) -> [HeatMaker] {
        guard interval > 0, interval <= maxGap, !previous.isEmpty else { return [] }
        func percent(_ r: ProcessRow) -> Double {
            let before = previous[r.pid], used = r.cpuNanos >= (before ?? 0) ? r.cpuNanos - (before ?? 0) : 0
            let life = before == nil ? r.started.map { now.timeIntervalSince($0) } ?? interval : interval
            return Double(used) / 1e9 / min(max(life, 0.5), interval) * 100
        }
        let busy = rows.map { (row: $0, percent: percent($0)) }.filter { $0.percent >= 5 }
        return Dictionary(grouping: busy) { ActiveWork.exe($0.row.path) }
            .map { name, all in (name: name, all: all, percent: all.reduce(0) { $0 + $1.percent }) }
            .filter { $0.percent >= minPercent }
            .sorted { ($1.percent, $0.name) < ($0.percent, $1.name) }
            .prefix(maxListed)
            .map { group in
                let place = group.all.max { $0.percent < $1.percent }.flatMap { folder($0.row.pid) }
                return HeatMaker(name: group.name, count: group.all.count, percent: group.percent, folder: place == "/" ? nil : place)
            }
    }

    /// "xctest ×8 744 % (from ~/Projects/Cairn), ffmpeg 493 %", for `steinra status` and a waiting client's line.
    public static func line(_ makers: [HeatMaker], home: String = NSHomeDirectory()) -> String {
        makers.map { m in
            "\(JobName.oneLine(m.name))\(m.count > 1 ? " ×\(m.count)" : "") \(wholeNumber(m.percent).map(String.init) ?? "?") %"  // not words: read by agents
                + (m.folder.map { " (from \(JobName.oneLine(HomePath.tilde($0, home: home))))" } ?? "")  // not words: read by agents
        }.joined(separator: ", ")
    }
}
