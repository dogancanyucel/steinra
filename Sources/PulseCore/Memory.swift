/// The kernel's own judgement of memory, not "used". `kern.memorystatus_vm_pressure_level` reports 1, 2 or 4.
/// Any other value — or a read that failed — is `.unknown`, never `.normal`: reading a failure as "fine" would hide
/// exactly the moment the owner needs the warning.
public enum PressureLevel: Int, Sendable, Comparable {
    case unknown = 0, normal, warning, critical

    public init(sysctlLevel: Int32?) {
        switch sysctlLevel {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: self = .unknown
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Raw page counts as `host_statistics64(HOST_VM_INFO64)` gives them, kept apart from the Mach types so the maths is testable.
public struct VMPages: Sendable, Equatable {
    public var internalPages: UInt64, purgeable: UInt64, external: UInt64, wired: UInt64, compressor: UInt64, free: UInt64
    /// Pages not touched lately, file-backed and anonymous alike: macOS drops the first and compresses the second when a
    /// new job asks. 0 where a caller has no reading (tests that only build "used").
    public var inactive: UInt64
    public init(internalPages: UInt64, purgeable: UInt64, external: UInt64, wired: UInt64, compressor: UInt64, free: UInt64,
                inactive: UInt64 = 0) {
        self.internalPages = internalPages; self.purgeable = purgeable; self.external = external
        self.wired = wired; self.compressor = compressor; self.free = free; self.inactive = inactive
    }
}

public struct MemorySnapshot: Sendable, Equatable {
    public var total: UInt64
    /// Activity Monitor's "App Memory": anonymous pages minus the purgeable ones.
    public var app: UInt64
    public var wired: UInt64
    /// Pages held by the compressor (what the compressed data occupies, not what it expands to).
    public var compressed: UInt64
    /// File-backed and purgeable pages the OS can drop without swapping.
    public var cached: UInt64
    /// nil when `vm.swapusage` did not answer: an unread swap is not "no swap" (the minute log keeps the two apart).
    public var swapUsed: UInt64?
    public var swapTotal: UInt64?
    public var pressure: PressureLevel
    /// `kern.memorystatus_level`: the kernel's "free percentage" (what `memory_pressure` prints); nil when unreadable.
    public var freePercent: Int?

    /// Activity Monitor's "Memory Used" = app + wired + compressed.
    public var used: UInt64 { app + wired + compressed }

    /// What a new job can take while pressure stays normal: free pages (the kernel's count holds the speculative ones;
    /// `vm_stat` prints them apart — measured 2026-11-12: 711,439 = 575,402 + 136,012 — so adding them again overstates)
    /// plus inactive ones — the one figure the gate, the run order and My jobs' "Free now" tile use, and what heavy-run
    /// counts (owner, T36, 2026-11-17: "Free + inactive"). "Total minus used" left out inactive app memory and held a
    /// 6 GB job ~10 min at 8.3–9.7 GB "free" with pressure normal; it drew 1.4 GB once it ran.
    public var forJobs: UInt64

    public init(pages: VMPages, pageSize: UInt64, total: UInt64, swapUsed: UInt64?, swapTotal: UInt64?,
                pressure: PressureLevel, freePercent: Int?) {
        let appPages = pages.internalPages > pages.purgeable ? pages.internalPages - pages.purgeable : 0
        self.total = total
        self.app = appPages * pageSize
        self.wired = pages.wired * pageSize
        self.compressed = pages.compressor * pageSize
        self.cached = (pages.external + pages.purgeable) * pageSize
        self.forJobs = (pages.free + pages.inactive) * pageSize
        self.swapUsed = swapUsed
        self.swapTotal = swapTotal
        self.pressure = pressure
        self.freePercent = freePercent
    }
}
