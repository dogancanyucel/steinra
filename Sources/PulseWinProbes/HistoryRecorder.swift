// History on Windows (T51; the Mac's Monitor rings and minute log): 24 hours of four readings in memory, one point
// every 5 s, and one line a minute for the minute log that History's "Memory by kind" and the weekly report read.
import Foundation
import PulseCore

/// History's cards on Windows. The Mac's six less two: Windows reports no memory pressure, and the page file is read
/// only while the preview or the main window is open, so a line of it would be blank whenever both are closed.
public enum WinHistoryMetric: String, CaseIterable, Sendable {
    case memory, cpu, gpu, temperature

    /// The metric in one reading, in the unit History shows: memory used in GB (GiB, as the app's GB), CPU and GPU in
    /// percent, the thermal zone in °C. nil when Windows did not answer: a gap, never a 0.
    public func value(in r: WinReadings) -> Double? {
        switch self {
        case .memory: r.total > 0 ? Double(r.used) / 1_073_741_824 : nil
        case .cpu: r.cpu
        case .gpu: r.gpu
        case .temperature: r.celsius
        }
    }
}

/// Takes every strip reading (every 2 s): a point per metric every third reading, and the minute's record when the
/// next minute starts. Pure: the caller reads the machine and writes the store.
public struct WinHistoryRecorder: Sendable {
    /// Every third 2 s reading. The Mac's step is 5 s (`Monitor.historyStep`), which 2 s readings cannot keep: with
    /// HistoryStep's half second of slack they land 6 s apart anyway, so History says 6 s and keeps 24 h at that pace.
    public static let step: Double = 6
    /// 24 h of points: 14,400 a metric, 16 bytes each, about 0.9 MB for the four.
    public static let capacity = Int(24 * 3600 / step)

    public private(set) var rings: [WinHistoryMetric: RingBuffer]
    /// Readings taken since launch: History says "not read" only after the second (the CPU share needs two).
    public private(set) var samples = 0
    private var lastPoint: Double?
    private var aggregator = MinuteAggregator()

    public init(capacity: Int = WinHistoryRecorder.capacity) {
        rings = Dictionary(uniqueKeysWithValues: WinHistoryMetric.allCases.map { ($0, RingBuffer(capacity: capacity)) })
    }

    /// - groups: GB per app group (`AppGroup` raw value) when they were read since the last call, else nil.
    /// - battery: health (full charge ÷ design, %) and cycles when read since the last call, for the weekly report's
    ///   battery line (the Mac's minute log keeps the same two); nil when not read, or on a PC without a battery.
    /// - Returns: the finished minute, to append to the minute log.
    public mutating func add(_ r: WinReadings, groups: [String: Double]?, battery: (health: Double?, cycles: Int?)? = nil,
                             at now: Date) -> MinuteRecord? {
        samples += 1
        let t = now.timeIntervalSince1970
        switch HistoryStep.decide(now: t, last: lastPoint, step: Self.step) {
        case .skip: break
        case .rewind:
            for m in WinHistoryMetric.allCases { rings[m]?.dropPoints(from: t) }
            append(r, at: t)
        case .record:
            append(r, at: t)
        }
        // Swap is left out: Windows' page file is read only while a window shows it (WinMeter.read(detailed:)).
        return aggregator.add(MinuteAggregator.Reading(
            time: now, memGB: WinHistoryMetric.memory.value(in: r), swapGB: nil, pressure: WinWarnings.pressure(r),
            cpu: r.cpu, gpu: r.gpu, diskFreeGB: r.diskFree.map { Double($0) / 1e9 },
            diskTotalGB: r.diskTotal.map { Double($0) / 1e9 }, groups: groups,
            batteryHealth: battery?.health, cycles: battery?.cycles,
            // T116: the hottest sensor, the one `Heat`'s lines judge, for the weekly report's heat line.
            socC: r.celsius))
    }

    /// The pressure alert's "biggest now": the largest group that is not Windows' own, from the last group read (the
    /// Mac's `Monitor.biggestGroup`). nil when even that one holds under a tenth of the PC's memory: then something no
    /// program's own memory shows fills it, as a shared section does, and "Claude 269 MB" was named with 15 GB in use.
    /// - of: the PC's memory in bytes.
    public static func biggest(_ groups: [String: Double], of total: UInt64) -> GroupMemory? {
        var best: (group: AppGroup, gb: Double)?
        for (key, gb) in groups {
            guard let group = AppGroup(rawValue: key), group != .system else { continue }
            if let b = best, b.gb > gb || (b.gb == gb && b.group < group) { continue }
            best = (group, gb)
        }
        guard let best, best.gb * 1_073_741_824 >= Double(total) / 10 else { return nil }
        return GroupMemory(group: best.group, bytes: UInt64(best.gb * 1_073_741_824))
    }

    private mutating func append(_ r: WinReadings, at t: Double) {
        lastPoint = t
        for m in WinHistoryMetric.allCases { if let v = m.value(in: r) { rings[m]?.append(.init(t: t, v: v)) } }
    }

    /// GB per group, by the group's raw value, as the minute log keeps them (the Mac's `Monitor.record`).
    public static func groupGB(_ groups: [GroupSummary]) -> [String: Double] {
        Dictionary(groups.map { ($0.group.rawValue, Double($0.bytes) / 1_073_741_824) }, uniquingKeysWith: +)
    }
}
