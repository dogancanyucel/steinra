import Foundation

/// Temperatures from the Apple Silicon HID sensors (name → °C), boiled down to what the owner asked for.
/// Measured on this M5 (2026-11-12): `PMU tdie1…14`, `PMU2 tdie1…10` are SoC dies — CPU and GPU share them and Apple does
/// not label which is which; there is no RAM sensor (RAM sits on the package). So "SoC" stands for CPU + GPU + RAM.
public struct TemperatureSummary: Sendable, Equatable {
    public var socMax: Double?
    public var socAverage: Double?
    public var ssd: Double?
    public var battery: Double?

    public init(sensors: [String: Double]) {
        // A sensor that reads 0 or above 130 °C is broken or not a temperature; leaving it in would fake a hot or cold Mac.
        let valid = sensors.filter { $0.value > 0 && $0.value < 130 }
        let dies = valid.filter { $0.key.contains("tdie") }.map(\.value)
        socMax = dies.max()
        socAverage = dies.isEmpty ? nil : dies.reduce(0, +) / Double(dies.count)
        ssd = valid.filter { $0.key.hasPrefix("NAND") }.map(\.value).max()
        battery = valid.filter { $0.key.contains("battery") }.map(\.value).max()
    }
}

/// Battery facts from the `AppleSmartBattery` registry entry.
public struct BatterySnapshot: Sendable, Equatable {
    public var percent: Int?
    public var isCharging: Bool
    public var pluggedIn: Bool
    public var cycleCount: Int?
    /// The cycles the battery is designed for (1,000 on this M5); nil when the registry has no such key.
    public var designCycles: Int?
    /// System Settings' "Maximum Capacity": nominal charge capacity ÷ design capacity, capped at 100 %.
    /// Measured 2026-11-18 on this M5 with Settings at 100 %: `NominalChargeCapacity` 6327 ÷ `DesignCapacity` 6249 =
    /// 101.2 % → 100 %; the raw key Steinra used before (`AppleRawMaxCapacity` 6175) gives 98.8 %, which Settings does not
    /// show. A Mac without the nominal key falls back to the raw one — the closest number it has.
    public var healthPercent: Double?
    /// The charge limit set in System Settings → Battery, read by `ChargeLimit`; nil when not readable (never "off":
    /// no limit set and an unreadable file look the same from here).
    public var chargeLimitPercent: Int?
    public var temperatureC: Double?
    /// Watts flowing out of the battery (positive = draining); nil when plugged in and idle or unreadable.
    public var dischargeWatts: Double?
    /// Minutes left, nil while the OS is still estimating (it reports 65535).
    public var minutesRemaining: Int?

    public init(registry d: [String: Any]) {
        func int(_ k: String) -> Int? { (d[k] as? Int) ?? (d[k] as? NSNumber)?.intValue }
        percent = int("CurrentCapacity")
        isCharging = (d["IsCharging"] as? Bool) ?? false
        pluggedIn = (d["ExternalConnected"] as? Bool) ?? false
        cycleCount = int("CycleCount")
        designCycles = int("DesignCycleCount9C").flatMap { $0 > 0 ? $0 : nil }
        if let full = int("NominalChargeCapacity") ?? int("AppleRawMaxCapacity"), let design = int("DesignCapacity"), design > 0 {
            healthPercent = min(Double(full) / Double(design) * 100, 100)
        }
        // Temperature is in hundredths of a degree (3002 = 30.02 °C, matched against the gas-gauge sensor: 27–30 °C).
        temperatureC = int("Temperature").map { Double($0) / 100 }
        if let mv = int("Voltage"), let ma = int("InstantAmperage") ?? int("Amperage"), ma < 0 {
            dischargeWatts = Double(mv) / 1000 * Double(-ma) / 1000
        }
        if let t = int("TimeRemaining"), t > 0, t < 65535 { minutesRemaining = t }
    }
}
