import Darwin
import Foundation

/// Temperature sensors through IOKit's HID event system — a PRIVATE API (the same one Stats uses), loaded with dlsym so
/// the binary links nothing private. Works without root and even in the App Sandbox, but App Review rejects private API
/// use (guideline 2.5.1), so a store build must leave this file out. If Apple changes it, every read returns nil and the
/// UI shows "—" (never a made-up number).
public final class SensorProbe {
    private typealias CreateF = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingF = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServicesF = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyPropertyF = @convention(c) (AnyObject, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventF = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias GetFloatF = @convention(c) (AnyObject, Int32) -> Double

    private static let temperatureEvent: Int64 = 15  // kIOHIDEventTypeTemperature
    private let copyEvent: CopyEventF?
    private let getFloat: GetFloatF?
    /// (name, service) pairs, found once: listing services is the expensive part, reading 47 events is cheap.
    private var services: [(String, AnyObject)] = []
    private let client: AnyObject?

    var debugCount: Int { services.count }

    /// `keep` picks the sensors to read by name. Each sensor costs ~1 ms (measured 2026-11-12: all 47 took 46 ms), so
    /// only the ones the summary uses are kept: the SoC dies, the SSD and one battery gauge.
    public init(keep: (String) -> Bool = SensorProbe.used) {
        let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        func sym<T>(_ n: String, _: T.Type) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: T.self) } }
        copyEvent = sym("IOHIDServiceClientCopyEvent", CopyEventF.self)
        getFloat = sym("IOHIDEventGetFloatValue", GetFloatF.self)
        guard let create = sym("IOHIDEventSystemClientCreate", CreateF.self),
              let setMatching = sym("IOHIDEventSystemClientSetMatching", SetMatchingF.self),
              let copyServices = sym("IOHIDEventSystemClientCopyServices", CopyServicesF.self),
              let copyProperty = sym("IOHIDServiceClientCopyProperty", CopyPropertyF.self),
              let c = create(kCFAllocatorDefault)?.takeRetainedValue() else { client = nil; return }
        client = c
        // Usage page 0xff00 / usage 5 = Apple vendor temperature sensors.
        _ = setMatching(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let list = (copyServices(c)?.takeRetainedValue() as? [AnyObject]) ?? []
        services = list.compactMap { s in
            guard let name = copyProperty(s, "Product" as CFString)?.takeRetainedValue() as? String, keep(name) else { return nil }
            return (name, s)
        }
    }

    public static func used(_ name: String) -> Bool {
        name.contains("tdie") || name.hasPrefix("NAND") || name == "gas gauge battery"  // not words: a sensor's name
    }

    /// Sensor name → °C (the hottest reading when a name repeats). Empty when the API is gone.
    public func read() -> [String: Double] {
        guard let copyEvent, let getFloat else { return [:] }
        var out: [String: Double] = [:]
        for (name, s) in services {
            guard let ev = copyEvent(s, Self.temperatureEvent, 0, 0)?.takeRetainedValue() else { continue }
            let v = getFloat(ev, Int32(Self.temperatureEvent << 16))
            out[name] = max(out[name] ?? -.infinity, v)
        }
        return out
    }
}
