import Foundation

/// T306: the store in which macOS (`coresymbolicationd`) keeps the names of functions for its crash reports. Only root opens its folder; Apple's `symbolscache` answers for
/// it without root. Full, it is copied whole for each new crash: with 45 GB that took all 43 GB free on this Mac in six minutes (2026-12-25).
public struct SymbolStore: Sendable, Equatable {
    public var used: Int, max: Int
    public var bytes: UInt64

    // not words: a tool, its arguments, the service's name
    public static let tool = "/usr/bin/symbolscache"
    public static let service = "coresymbolicationd"
    /// Took 11,420 entries out in a few seconds, without root; what macOS has already replaced stays.
    public static let emptying = ["delete", "--tag", "system"]
    /// T307: gives back a part of what was replaced (6.38 -> 4.27 GB, 2026-12-25); the rest stays with macOS.
    public static let compacting = ["compact"]
    /// Smaller, it is not worth a row: macOS fills it again by itself.
    public static let minimumBytes: UInt64 = 100_000_000

    public var isFull: Bool { used >= max }

    /// Compacting writes what is left into a new file: only with twice its size free, or the clean-up itself would fill the disk.
    public static func mayCompact(left: UInt64, free: UInt64?) -> Bool { free.map { $0 / 2 >= left } ?? false }

    /// Whether the store holds anything `emptying` takes, by the first lines of `symbolscache list --tag system`; nil when they are not the tool's list.
    public static func holdsEntries(list: String) -> Bool? {
        if list.contains("No matching entries") { return false }  // not words: the tool's own line
        return list.split(whereSeparator: \.isNewline).first.map { $0.contains("UUID") && $0.contains("TAG") } == true ? true : nil
    }

    /// What `symbolscache status` says; nil when one of the three lines is missing or its number cannot be read: unknown, never empty.
    public init?(status: String) {
        func value(_ name: String) -> String? {
            status.split(whereSeparator: \.isNewline).lazy.map { $0.split(separator: ":", maxSplits: 1) }
                .first { $0.count == 2 && $0[0].trimmingCharacters(in: .whitespaces) == name }.map { $0[1].trimmingCharacters(in: .whitespaces) }
        }
        guard let max = value("max entries").flatMap(Int.init), let used = value("used entries").flatMap(Int.init), max > 0, used >= 0,  // not words: the tool's own lines
              let bytes = value("bytes total").flatMap(Self.bytes) else { return nil }  // not words: the same
        self.used = used; self.max = max; self.bytes = bytes
    }

    /// "6.38 GB" in bytes; the tool counts in powers of 1024.
    static func bytes(_ text: String) -> UInt64? {
        let parts = text.split(separator: " ")
        guard parts.count == 2, let number = Double(parts[0]), number >= 0, number < 1_000_000,
              let power = ["B", "KB", "MB", "GB", "TB"].firstIndex(of: String(parts[1])) else { return nil }  // not words: units
        return UInt64(number * pow(1024, Double(power)))
    }
}
