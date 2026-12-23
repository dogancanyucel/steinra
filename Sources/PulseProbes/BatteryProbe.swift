import Foundation
import IOKit
import PulseCore

/// Reads the `AppleSmartBattery` registry entry. Works in the App Sandbox (measured 2026-11-12).
public enum BatteryProbe {
    /// Whether the Mac has none. `read` is nil then, and also when macOS did not answer: that was shown as "no battery" (T206).
    public static var isAbsent: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return true }
        IOObjectRelease(service)
        return false
    }

    public static func read() -> BatterySnapshot? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return nil }
        var snapshot = BatterySnapshot(registry: dict)
        snapshot.chargeLimitPercent = chargeLimit()
        return snapshot
    }

    /// Settings' charge limit, or nil (`ChargeLimit`). A 683-byte file read on the battery's 30 s cadence.
    static func chargeLimit() -> Int? {
        guard let data = FileManager.default.contents(atPath: ChargeLimit.path) else { return nil }
        return ChargeLimit.parse(data, bootSession: bootSessionUUID())
    }

    static func bootSessionUUID() -> String? {
        var len = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: len)
        guard sysctlbyname("kern.bootsessionuuid", &buf, &len, nil, 0) == 0 else { return nil }
        return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
