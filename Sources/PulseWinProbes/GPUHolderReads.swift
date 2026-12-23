// Who holds the GPU on Windows (T103, the Mac's T82 f232945): each process's accumulated time on the GPUs' 3D engines,
// PDH's "GPU Engine(*engtype_3D)\Running Time" - the engines the gate's busy meter sums, so the names explain that
// meter. Raw values in 100 ns (measured: dwm 464,322 over 6 s = 0.77 % beside the Utilization counter's 0.74 %,
// PLAN.md "T103"). Read only while a GPU job has waited `GPUHolders.askAfter` for the GPU, or (T117) while a GPU job
// waits beside a job asked without --gpu, from the gate's look.
import Foundation
import PulseCore
import WinSDK

/// The Mac's `GPUHolderWatch` on Windows: the holders since the previous call, from the shared `GPUHolders.between`.
public final class WinGPUHolderWatch {
    private var previous: GPUHolders.Reading?
    private var query: PDH_HQUERY?, counter: PDH_HCOUNTER?

    public init() {}
    /// A test's own reads.
    private var reader: ((Date) -> GPUHolders.Reading?)?
    init(reader: @escaping (Date) -> GPUHolders.Reading?) { self.reader = reader }

    deinit { if let query { PdhCloseQuery(query) } }

    /// The holders since the last call; nil on the first call, or when the last one is older than `GPUHolders.maxGap`.
    public func holders(now: Date) -> [GPUHolder]? {
        // A failed read is none: kept as one without processes, it made everybody's GPU time since their start look like the last seconds'
        // (T205).
        let current = reader.map { $0(now) } ?? read(now)
        defer { previous = current }
        guard let previous, let current else { return nil }
        return GPUHolders.between(previous, current)
    }

    /// Each process's GPU time since it started, unnamed (T117, the Mac's `GPUHolderWatch.readNow`: `GPUUse.seen` sums
    /// a gate job's processes); the holders' previous read is left as it was.
    public func reading(now: Date) -> GPUHolders.Reading { read(now, named: false) ?? GPUHolders.Reading(at: now, gpuNanos: [:], names: [:]) }

    private func read(_ at: Date, named: Bool = true) -> GPUHolders.Reading? {
        if query == nil {
            var opened: PDH_HQUERY?
            guard PdhOpenQueryW(nil, 0, &opened) == 0 else { return nil }
            query = opened
            _ = withWide("\\GPU Engine(*engtype_3D)\\Running Time") { PdhAddEnglishCounterW(opened, $0, 0, &counter) }  // not words: a PDH counter path
        }
        guard let query, let counter, PdhCollectQueryData(query) == 0, let values = Self.rawValues(counter) else { return nil }
        let nanos = Self.gpuNanos(values)
        var names: [Int32: String] = [:]
        for pid in nanos.keys where named {
            let path = WorkProbe.imagePath(pid)
            if !path.isEmpty { names[pid] = String(path.split(whereSeparator: { $0 == "\\" }).last ?? Substring(path)) }
        }
        return GPUHolders.Reading(at: at, gpuNanos: nanos, names: names)
    }

    /// Each engine instance's name and raw value; nil when Windows gave none.
    private static func rawValues(_ counter: PDH_HCOUNTER) -> [(String, Int64)]? {
        var bytes: DWORD = 0, count: DWORD = 0
        guard PdhGetRawCounterArrayW(counter, &bytes, &count, nil) == PDH_STATUS(bitPattern: 0x8000_07D2), bytes > 0 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(bytes), alignment: 8)
        defer { buffer.deallocate() }
        let items = buffer.bindMemory(to: PDH_RAW_COUNTER_ITEM_W.self, capacity: Int(count))
        guard PdhGetRawCounterArrayW(counter, &bytes, &count, items) == 0 else { return nil }
        return (0..<Int(count)).compactMap { index in
            guard let name = items[index].szName else { return nil }
            return (String(decodingCString: name, as: UTF16.self), items[index].RawValue.FirstValue)
        }
    }

    /// GPU nanoseconds per process: every 3D engine of a process summed (one per adapter and engine), 100 ns ticks to
    /// nanoseconds. A negative raw value is left out - one instance read 18,446,744,070,882,871,571 as unsigned
    /// (measured), a wrapped counter whose first read would otherwise count as all new time.
    static func gpuNanos(_ instances: [(String, Int64)]) -> [Int32: UInt64] {
        var nanos: [Int32: UInt64] = [:]
        for (name, ticks) in instances where ticks >= 0 {
            guard let pid = pid(instance: name) else { continue }
            // Saturating: a driver's huge value on two engines of one process trapped the sum (T202).
            let (sum, over) = nanos[pid, default: 0].addingReportingOverflow(UInt64(ticks) &* 100)
            nanos[pid] = over ? .max : sum
        }
        return nanos
    }

    /// "pid_1676_luid_0x00000000_0x0000ff52_phys_0_eng_0_engtype_3d" -> 1676; nil without a positive pid.
    static func pid(instance: String) -> Int32? {
        guard instance.hasPrefix("pid_") else { return nil }  // not words: PDH's instance format
        let digits = instance.dropFirst(4).prefix { $0.isNumber }
        return Int32(digits).flatMap { $0 > 0 ? $0 : nil }
    }
}
