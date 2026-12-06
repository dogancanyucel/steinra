/// How far a reading is from fine, for its colour on Overview and in the menu bar preview. One rule per reading, so the
/// two never disagree: each view typed its own lines, and the preview's disk row stayed plain at 20 % free while
/// Overview's card was amber (T39 section 1, 2026-11-20). nil is "not read" — drawn dim, never as fine.
public enum Level: Sendable, Equatable {
    case normal, attention, danger
}

public enum Levels {
    /// CPU or GPU load in percent: attention from 60 %, danger from 85 %.
    public static func load(_ percent: Double?) -> Level? {
        percent.map { $0 >= 85 ? .danger : $0 >= 60 ? .attention : .normal }
    }

    /// Memory by the kernel's free percentage (`kern.memorystatus_level`): attention from 50 % used, danger from 75 %.
    /// An unread level was read as 100 % free — a calm colour for a reading nobody had.
    public static func memory(freePercent: Int?) -> Level? {
        freePercent.map { 100 - $0 >= 75 ? .danger : 100 - $0 >= 50 ? .attention : .normal }
    }

    /// The hottest SoC die in °C: attention from 75, danger from 90 (Apple slows the chip in the high 90s).
    public static func soc(_ celsius: Double?) -> Level? {
        celsius.map { $0 >= 90 ? .danger : $0 >= 75 ? .attention : .normal }
    }

    /// The startup disk: the Health check's attention line (25 % free) and the low-disk alert's danger line (15 %).
    public static func disk(free: UInt64, total: UInt64) -> Level? {
        guard total > 0 else { return nil }
        if Double(free) / Double(total) < HealthCheck.spaceDanger { return .danger }
        return HealthCheck.space(free: free, total: total) == .attention ? .attention : .normal
    }

    /// Battery charge in percent: attention at 30 % or less, danger at 15 % or less.
    public static func battery(percent: Int?) -> Level? {
        percent.map { $0 <= 15 ? .danger : $0 <= 30 ? .attention : .normal }
    }

    /// Swap in use: attention above 4 GiB — that much swap means memory ran short for a while.
    public static func swap(bytes: UInt64?) -> Level? {
        bytes.map { $0 > 4 << 30 ? .attention : .normal }
    }
}
