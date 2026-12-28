// The graphics card's own memory and what each process holds of it (T357), as Task Manager's GPU page shows them: PDH's "GPU Adapter Memory" and
// "GPU Process Memory", dedicated usage in bytes, and the card's size from the kernel graphics interface (`GPUSensors`). nvidia-smi says the same within
// 4 MB (1,531 beside 1,535, 2026-12-28), but knows one maker's cards and no process's share on this laptop, and is a program to start at every look.
import Foundation
import PulseCore
import WinSDK

public final class WinCardWatch {
    public struct Reading: Sendable, Equatable {
        public var memory: CardMemory
        /// By process; whoever holds none of it is left out.
        public var held: [Int32: UInt64]
        /// What these hold together: a job's own programs.
        public func held(by pids: Set<Int32>) -> UInt64 { pids.reduce(UInt64(0)) { WinCardWatch.sum($0, held[$1] ?? 0) } }
    }

    private var query: PDH_HQUERY?, adapters: PDH_HCOUNTER?, processes: PDH_HCOUNTER?
    private let sensors = GPUSensors()

    public init() {}
    deinit { if let query { PdhCloseQuery(query) } }

    /// nil on a PC without a card that has memory of its own, and where Windows does not say. The card is looked for afresh each time: GPU Eco takes it off the bus.
    public func read() -> Reading? {
        guard let card = Self.card(sensors.ownMemory()) else { return nil }
        if query == nil {
            var opened: PDH_HQUERY?
            guard PdhOpenQueryW(nil, 0, &opened) == 0 else { return nil }
            query = opened
            _ = withWide("\\GPU Adapter Memory(*)\\Dedicated Usage") { PdhAddEnglishCounterW(opened, $0, 0, &adapters) }  // not words: a PDH counter path
            _ = withWide("\\GPU Process Memory(*)\\Dedicated Usage") { PdhAddEnglishCounterW(opened, $0, 0, &processes) }  // not words: a PDH counter path
        }
        guard let query, let adapters, let processes, PdhCollectQueryData(query) == 0, let used = WinGPUHolderWatch.rawValues(adapters) else { return nil }
        return Self.reading(card, used: used, processes: WinGPUHolderWatch.rawValues(processes) ?? [])
    }

    /// The one with the most memory of its own. A GPU that works in the PC's memory has a little too (the laptop's second one 128 MB), and is no card.
    static func card(_ adapters: [(luid: String, bytes: UInt64)]) -> (luid: String, bytes: UInt64)? {
        adapters.filter { $0.bytes >= 1 << 30 }.max { $0.bytes < $1.bytes }
    }

    /// - used, processes: each instance's name and bytes, "luid_0x00000000_0x000101B3_phys_0" and the same after "pid_8796_"; the letters' case is the counter's own.
    static func reading(_ card: (luid: String, bytes: UInt64), used: [(String, Int64)], processes: [(String, Int64)]) -> Reading? {
        func isIts(_ name: String) -> Bool { name.lowercased().contains(card.luid + "_") }
        let its = used.filter { isIts($0.0) && $0.1 >= 0 }
        guard !its.isEmpty else { return nil }
        var held: [Int32: UInt64] = [:]
        for (name, bytes) in processes where bytes > 0 && isIts(name) {
            guard let pid = WinGPUHolderWatch.pid(instance: name) else { continue }
            held[pid] = sum(held[pid] ?? 0, UInt64(bytes))
        }
        let taken = its.reduce(UInt64(0)) { sum($0, UInt64($1.1)) }
        return Reading(memory: CardMemory(total: card.bytes, free: card.bytes - min(card.bytes, taken)), held: held)
    }

    /// Saturating, as the GPU's time is (T202).
    private static func sum(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (sum, over) = a.addingReportingOverflow(b)
        return over ? .max : sum
    }
}
