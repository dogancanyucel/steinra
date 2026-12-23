import Foundation
import PulseCore

/// What the menu bar shows (owner, 2026-11-12: "free in green, used in red, together on the button"):
/// a red dot with the used RAM, a green dot with the free RAM. `usedFraction` is rounded to 2 % steps for views that
/// draw a bar; the label itself redraws only when a shown number changes.
/// The second row (owner, 2026-11-14: "show the CPU and the CPU temperature in the top dock too" → two rows) carries the
/// CPU load and the hottest SoC die — M5 has no CPU-only sensor, CPU and GPU share the dies.
/// Which of these show is the owner's choice (T26, `LabelItems`); a value not chosen is left blank here, so a change in
/// it never redraws the label.
public struct MenuLabel: Equatable, Sendable {
    public var level: PressureLevel
    public var used: String
    public var free: String
    public var usedFraction: Double
    /// "CPU 23%"; "CPU —" before the first reading (the first CPU sample has nothing to compare with).
    public var cpu: String
    /// "52°C"; "—" when no temperature sensor answered.
    public var temperature: String
    /// "GPU 12%"; "GPU —" when the GPU did not answer.
    public var gpu: String
    /// "Disk 214 GB" free on the startup disk; "Disk —" before the first read.
    public var disk: String
    /// The free size alone ("214 GB"), for VoiceOver; nil before the first read or when the disk is not shown.
    public var diskFree: String?
    /// Empty: the label is drawn as usual. Otherwise it is drawn on a red pill (T24) and these are its reasons.
    public var warnings: [WarningReason]
    /// T25: nil while no long job runs (the row stays as it was); "—" while one runs without an estimate; else the
    /// longest time left ("12m") — `LongJobs.labelText`.
    public var jobLeft: String?
    /// T26: the values the owner chose to see.
    public var items: LabelItems

    public init(level: PressureLevel, used: String, free: String, usedFraction: Double, cpu: String = tf(.labelCPU, ["value": "—"]),
                temperature: String = "—", gpu: String = tf(.labelGPU, ["value": "—"]),
                disk: String = tf(.labelDisk, ["value": "—"]), warnings: [WarningReason] = [],
                jobLeft: String? = nil, items: LabelItems = .standard) {
        self.level = level; self.used = used; self.free = free; self.usedFraction = usedFraction
        self.cpu = cpu; self.temperature = temperature; self.gpu = gpu; self.disk = disk
        self.diskFree = nil
        self.warnings = warnings; self.jobLeft = jobLeft; self.items = items
    }

    public init(memory m: MemorySnapshot?, cpuPercent: Double? = nil, hottestSoC: Double? = nil, gpuPercent: Double? = nil,
                diskFree: UInt64? = nil, warnings: [WarningReason] = [], jobLeft: String? = nil,
                items: LabelItems = .standard) {
        self.init(usedBytes: m?.used ?? 0, totalBytes: m?.total ?? 0, level: m?.pressure ?? .unknown,
                  cpuPercent: cpuPercent, hottest: hottestSoC, gpuPercent: gpuPercent, diskFree: diskFree,
                  warnings: warnings, jobLeft: jobLeft, items: items)
    }

    /// The same label from plain memory figures, for a system with no `MemorySnapshot` (Windows, T51: no pressure
    /// level, so `level` is `.unknown` there). A total of 0 means memory was not read: the RAM pair shows "—".
    public init(usedBytes: UInt64, totalBytes: UInt64, level memoryLevel: PressureLevel, cpuPercent: Double? = nil,
                hottest: Double? = nil, gpuPercent: Double? = nil, diskFree: UInt64? = nil,
                warnings: [WarningReason] = [], jobLeft: String? = nil, items: LabelItems = .standard) {
        func pct(_ p: Double?) -> String { p.flatMap { wholeNumber(min(max($0, 0), 100)) }.map { percentText($0) } ?? "—" }
        let cpu = tf(.labelCPU, ["value": pct(cpuPercent)])
        let gpu = tf(.labelGPU, ["value": pct(gpuPercent)])
        let temperature = Format.celsius(hottest)
        let disk = tf(.labelDisk, ["value": diskFree.map { Format.diskBytes($0) } ?? "—"])
        var used = "—", free = "—", fraction = 0.0, level = PressureLevel.unknown
        if totalBytes > 0, items.contains(.ram) {
            let f = totalBytes > usedBytes ? totalBytes - usedBytes : 0
            used = Self.short(usedBytes); free = Self.short(f); level = memoryLevel
            fraction = (Double(usedBytes) / Double(totalBytes) * 50).rounded() / 50
        }
        // Blank what is not shown: a GPU swing must not redraw a label that does not show the GPU, nor a RAM change
        // (fraction, pressure) one that does not show RAM.
        let has = items.contains
        self.init(level: level, used: has(.ram) ? used : "", free: has(.ram) ? free : "", usedFraction: fraction,
                  cpu: has(.cpu) ? cpu : "", temperature: has(.temperature) ? temperature : "",
                  gpu: has(.gpu) ? gpu : "", disk: has(.disk) ? disk : "", warnings: warnings, jobLeft: jobLeft,
                  items: items)
        self.diskFree = has(.disk) ? diskFree.map { Format.diskBytes($0) } : nil
    }

    /// The chosen values in label order; the RAM pair is one part because its dots are drawn, not typed.
    public var parts: [LabelPart] {
        items.ordered.map {
            switch $0 {
            case .ram: .ram(used: used, free: free)
            case .cpu: .text(cpu)
            case .gpu: .text(gpu)
            case .temperature: .text(temperature)
            case .disk: .text(disk)
            }
        }
    }

    /// Where the parts break into two rows: the first `k` on top, the rest (and the job's time left, `bottomExtra`
    /// wide) below. Picks the split whose wider row is the narrowest — the label's width is what the notch cares about.
    /// The smallest such `k` wins a tie, which keeps RAM alone on top as before T26. `k == widths.count` with no job
    /// means one row.
    public static func split(_ widths: [Double], gap: Double, bottomExtra: Double = 0) -> Int {
        func row(_ w: ArraySlice<Double>) -> Double { w.isEmpty ? 0 : w.reduce(0, +) + gap * Double(w.count - 1) }
        guard !widths.isEmpty else { return 0 }
        var best = widths.count, bestWidth = Double.infinity
        for k in 1...widths.count {
            let bottom = row(widths[k...])
            let below = bottom + (bottomExtra > 0 ? bottomExtra + (bottom > 0 ? gap : 0) : 0)
            let wider = max(row(widths[..<k]), below)
            if wider < bestWidth - 0.001 { best = k; bestWidth = wider }
        }
        return best
    }

    /// What a screen reader says for the label on the Mac (VoiceOver).
    public var spoken: String { spoken(for: .mac) }

    /// What a screen reader says for the label: the warning first, then each shown value in a sentence. One rule for
    /// the Mac's VoiceOver and Windows' UI Automation (T51; it lived in the Mac's `MenuBarLabel` until then). Windows
    /// has no memory pressure level and its temperature is an ACPI thermal zone, not the chip's hottest point, so it
    /// says neither (T64); its disk is the system disk, never the Mac's startup disk (T113 part 14).
    public func spoken(for system: LabelSystem) -> String {
        let warning = warnings.isEmpty ? "" : tf(.spokenWarning, ["reasons": warnings.map(\.text).joined(separator: "; ")]) + " "
        let job = jobLeft.map { $0 == "—" ? t(.spokenJobUnknown) : tf(.spokenJobLeft, ["time": $0]) }
        let values: [String] = items.ordered.map {
            switch $0 {
            case .ram:
                system == .mac ? tf(.spokenMemory, ["used": used, "free": free, "level": level.label])
                    : tf(.spokenMemoryPlain, ["used": used, "free": free])
            case .cpu: cpu
            case .gpu: gpu
            case .temperature:
                tf(system == .mac ? .spokenTemperature : .spokenTemperaturePlain, ["value": temperature])
            case .disk:
                diskFree.map { tf(system == .mac ? .spokenDisk : .spokenDiskWindows, ["size": $0]) }
                    ?? t(system == .mac ? .spokenDiskUnread : .spokenDiskUnreadWindows)
            }
        }
        return warning + (values + [job].compactMap { $0 }).joined(separator: ". ")
    }

    /// "12.3 GB" — always one decimal, so the label keeps its width while the value moves.
    public static func short(_ b: UInt64) -> String { Format.gigabytes(Double(b) / 1_073_741_824) }
}

/// Which system the label is read on: their screen readers hear different facts (T51, T64).
public enum LabelSystem: Sendable { case mac, windows }

public enum LabelPart: Equatable, Sendable {
    case ram(used: String, free: String)
    case text(String)
}

/// One value the menu bar label can show (T26; owner, 2026-11-14: "what is shown should be a setting"). The case order is
/// the order on the label.
public enum LabelItem: String, CaseIterable, Sendable, Identifiable {
    case ram, cpu, gpu, temperature, disk
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .ram: t(.labelChipRAM)
        case .cpu: t(.labelChipCPU)
        case .gpu: t(.labelChipGPU)
        case .temperature: "°C"
        case .disk: t(.labelChipDisk)
        }
    }
    /// What the switch means, for VoiceOver and the tooltip.
    public var spoken: String { spoken(for: .mac) }

    /// What the switch means on `system`: Windows' disk is the system disk, not the Mac's startup disk.
    public func spoken(for system: LabelSystem) -> String {
        switch self {
        case .ram: t(.labelSpokenRAM)
        case .cpu: t(.labelSpokenCPU)
        case .gpu: t(.labelSpokenGPU)
        case .temperature: t(.labelSpokenTemperature)
        case .disk: t(system == .mac ? .labelSpokenDisk : .labelSpokenDiskWindows)
        }
    }
}

/// The values the owner chose for the menu bar label. Never empty: a label with nothing in it is an item nobody can
/// see or click, and Steinra's preview and Quit live behind that click — so turning off the last value is refused.
public struct LabelItems: Equatable, Sendable {
    public static let storageKey = "menuBarItems"
    /// The label before T26: RAM over CPU and the temperature.
    public static let standard = LabelItems(unchecked: [.ram, .cpu, .temperature])

    private let set: Set<LabelItem>
    private init(unchecked s: Set<LabelItem>) { set = s }

    /// What was stored as "ram,cpu". Never stored (first launch) or nothing readable in it → `standard`: an unreadable
    /// setting is not a choice to show nothing. Unknown names (a later version's value) are skipped.
    public init(stored: String?) {
        let s = Set((stored ?? "").split(separator: ",").compactMap { LabelItem(rawValue: String($0)) })
        self.init(unchecked: s.isEmpty ? Self.standard.set : s)
    }

    public var stored: String { ordered.map(\.rawValue).joined(separator: ",") }
    public var ordered: [LabelItem] { LabelItem.allCases.filter(set.contains) }
    public func contains(_ i: LabelItem) -> Bool { set.contains(i) }
    /// False only for the one value still shown.
    public func canTurnOff(_ i: LabelItem) -> Bool { set != [i] }

    /// On ↔ off; the last value shown stays on.
    public func toggling(_ i: LabelItem) -> LabelItems {
        if set.contains(i) { return canTurnOff(i) ? LabelItems(unchecked: set.subtracting([i])) : self }
        return LabelItems(unchecked: set.union([i]))
    }
}
