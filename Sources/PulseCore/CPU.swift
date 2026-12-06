/// Per-core tick counters from `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`.
public struct CPUTicks: Sendable, Equatable {
    public var user: UInt64, system: UInt64, idle: UInt64, nice: UInt64
    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
}

public enum CPULoad {
    /// Busy share (0…100) across all cores between two readings, or nil when there is nothing to compare: the first
    /// reading, a core count that changed, or counters that went backwards (they are 32-bit in the kernel and wrap).
    /// nil is "not known yet", which the UI shows as "—", never as 0 %.
    public static func percent(previous: [CPUTicks], current: [CPUTicks]) -> Double? {
        guard !previous.isEmpty, previous.count == current.count else { return nil }
        var busy: UInt64 = 0, all: UInt64 = 0
        for (p, c) in zip(previous, current) {
            guard c.user >= p.user, c.system >= p.system, c.idle >= p.idle, c.nice >= p.nice else { return nil }
            let b = (c.user - p.user) + (c.system - p.system) + (c.nice - p.nice)
            busy += b
            all += b + (c.idle - p.idle)
        }
        guard all > 0 else { return nil }
        return Double(busy) / Double(all) * 100
    }
}
