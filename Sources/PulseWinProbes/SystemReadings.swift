// What the strip and the preview read on Windows, without admin rights (PLAN.md "Spike on the laptop", "Dock spike on
// the laptop"). Plain APIs where Windows has one (memory, CPU, disk, battery), PDH where it has none (GPU engines, the
// ACPI thermal zone, the page file), and the storage driver's own temperature query for the SSD.
import Foundation
import PulseCore
import WinSDK

/// One reading of the machine. Facts only: the words are PulseText's, the warning rule `WinWarnings`.
public struct WinReadings: Sendable, Equatable {
    public var used: UInt64 = 0, free: UInt64 = 0, total: UInt64 = 0
    /// What Windows can still promise to programs (`GateReading.commitFree`); nil when it did not say.
    public var commitFree: UInt64?
    /// Whether Windows squeezes what programs hold and do not use, on which it hangs where memory is critical (`WinMemoryRule`); nil when nobody could say.
    public var compression: WinCompression?
    /// How long available memory has been under the line that makes it critical, in seconds (`WinMemoryRule.Spell`); nil over it, and where nobody counted.
    public var shortFor: Double?
    /// nil on the first reading (the CPU share needs two) and when Windows did not answer.
    public var cpu: Double?, gpu: Double?
    /// The temperature every page, the strip and the gate's heat rule show and judge: the hottest of the sensors below
    /// (T107), so the strip never reads cooler than the reason the gate holds a job. Never called "CPU": neither sensor
    /// is proven to be the CPU package.
    public var celsius: Double?
    /// The hottest ACPI thermal zone (the board's, 34-81 °C on the owner's laptop idle to full CPU load) and the hottest
    /// graphics adapter's own sensor; nil where none reports.
    public var zoneCelsius: Double?, gpuCelsius: Double?
    public var diskFree: UInt64?, diskTotal: UInt64?
    /// Read only while the preview is open: the strip does not show them.
    public var pageFileUsed: UInt64?
    public var batteryPercent: Int?
    /// On mains power, and whether the battery is taking charge now - two facts: at its charge limit a battery on
    /// mains power is not charging (the preview said "charging" for every plugged-in minute until 2026-11-22).
    public var pluggedIn = false, charging = false
    /// nil until the detailed reading ran, or when Windows does not know: an unread battery is not "no battery".
    public var hasBattery: Bool?
    public var ssdCelsius: Int?

    public init() {}

    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    public var diskFreeFraction: Double? {
        guard let diskFree, let diskTotal, diskTotal > 0 else { return nil }
        return Double(diskFree) / Double(diskTotal)
    }
}

/// Holds what a reading compares with the previous one (CPU times) and the PDH query, which needs two collections for
/// a rate counter. One per process, used from the UI thread only (the readings take ~1 ms; PLAN.md "Dock spike").
public final class WinMeter {
    private var lastIdle: UInt64 = 0, lastTotal: UInt64 = 0
    /// Windows' memory compression as last looked up, and when, by Windows' own milliseconds since its start.
    private var squeeze: (state: WinCompression?, at: UInt64)?
    private var spell = WinMemoryRule.Spell()
    private var query: PDH_HQUERY?
    private let gpuSensors = GPUSensors()
    private var gpuCounter: PDH_HCOUNTER?, thermalCounter: PDH_HCOUNTER?, pageFileCounter: PDH_HCOUNTER?
    /// What PDH answered when the counters were added, for `--log`.
    public private(set) var pdhStatus: [String] = []

    public init() {
        var opened: PDH_HQUERY?
        pdhStatus.append("open=\(PdhOpenQueryW(nil, 0, &opened))")
        query = opened
        func add(_ name: String, _ path: String) -> PDH_HCOUNTER? {
            var counter: PDH_HCOUNTER?
            pdhStatus.append("\(name)=\(withWide(path) { PdhAddEnglishCounterW(opened, $0, 0, &counter) })")
            return counter
        }
        // Task Manager's GPU source; the 3D engines carry games, renders and most compute.
        gpuCounter = add("gpu", "\\GPU Engine(*engtype_3D)\\Utilization Percentage")  // not words: a PDH counter path
        // The ACPI thermal zone reads without admin (MSAcpi_ThermalZone over WMI is "Access denied").
        thermalCounter = add("thermal", "\\Thermal Zone Information(*)\\Temperature")  // not words: a PDH counter path
        // Windows' swap: the share of the page file in use.
        pageFileCounter = add("pagefile", "\\Paging File(_Total)\\% Usage")  // not words: a PDH counter path
        PdhCollectQueryData(opened)
        _ = cpuPercent()
    }

    deinit { if let query { PdhCloseQuery(query) } }

    /// `detailed` adds what only the preview shows (page file, battery, SSD), so a closed preview costs nothing.
    public func read(detailed: Bool) -> WinReadings {
        var r = WinReadings()
        var status = MEMORYSTATUSEX()
        status.dwLength = DWORD(MemoryLayout<MEMORYSTATUSEX>.size)
        if GlobalMemoryStatusEx(&status) {
            r.total = status.ullTotalPhys; r.free = status.ullAvailPhys; r.used = status.ullTotalPhys - status.ullAvailPhys
            r.commitFree = status.ullAvailPageFile
            r.compression = compression(free: r.free, total: r.total)
            r.shortFor = spell.take(WinWarnings.isShort(r), at: Double(GetTickCount64()) / 1000)
        }
        r.cpu = cpuPercent()
        var pageFilePercent: Double?
        if let query, PdhCollectQueryData(query) == 0 {
            // A busy GPU has several 3D engine instances (one per process); their sum is the engine's load.
            r.gpu = pdhValues(gpuCounter).map { min($0.reduce(0, +), 100) }
            r.zoneCelsius = pdhValues(thermalCounter)?.compactMap(Self.celsius(fromThermalZone:)).max()
            pageFilePercent = pdhValues(pageFileCounter)?.first
        }
        r.gpuCelsius = gpuSensors.hottest()
        r.celsius = Self.hottest(r.zoneCelsius, r.gpuCelsius)
        var available = ULARGE_INTEGER(), total = ULARGE_INTEGER(), free = ULARGE_INTEGER()
        if withWide(Self.systemDrive(), { GetDiskFreeSpaceExW($0, &available, &total, &free) }) {
            r.diskFree = available.QuadPart; r.diskTotal = total.QuadPart
        }
        if detailed {
            r.pageFileUsed = pageFilePercent.flatMap { percent in Self.pageFileSize().map { UInt64(Double($0) * percent / 100) } }
            var power = SYSTEM_POWER_STATUS()
            if GetSystemPowerStatus(&power) {
                r.hasBattery = Self.hasBattery(flag: power.BatteryFlag)
                r.batteryPercent = power.BatteryLifePercent <= 100 ? Int(power.BatteryLifePercent) : nil
                (r.pluggedIn, r.charging) = Self.power(flag: power.BatteryFlag, acLine: power.ACLineStatus)
            }
            r.ssdCelsius = Self.ssdTemperature()
        }
        return r
    }

    private func compression(free: UInt64, total: UInt64) -> WinCompression? {
        let now = GetTickCount64()
        if WinMemoryRule.looksAgain(after: squeeze.map { Double(now - $0.at) / 1000 }, free: free, total: total) { squeeze = (MemoryCompression.read(), now) }
        return squeeze?.state
    }

    /// SYSTEM_POWER_STATUS.BatteryFlag: 255 = Windows does not know, bit 128 = no system battery.
    static func hasBattery(flag: UInt8) -> Bool? { flag == 255 ? nil : flag & 128 == 0 }

    /// ACLineStatus 1 = on mains power (255 = unknown); BatteryFlag bit 8 = charging, 255 = Windows does not know.
    static func power(flag: UInt8, acLine: UInt8) -> (pluggedIn: Bool, charging: Bool) {
        (acLine == 1, flag != 255 && flag & 8 != 0)
    }

    /// PDH's thermal zone value: kelvin on the owner's laptop (359 = 86 °C), tenths of a kelvin on some machines.
    /// nil for a value no board has (0 on some machines and in a VM, read as -273 °C before: T202, G5-5).
    static func celsius(fromThermalZone value: Double) -> Double? {
        let kelvin = value > 1000 ? value / 10 : value
        return kelvin > 200 && kelvin < 423.15 ? kelvin - 273.15 : nil
    }

    /// The hottest present reading; nil only when no sensor answered. Under a GPU render the board's zone can sit below
    /// the GPU it shares a heat pipe with; under a CPU load the zone is the hotter.
    static func hottest(_ values: Double?...) -> Double? { values.compactMap { $0 }.max() }

    /// D3DKMT_ADAPTER_PERFDATA's Temperature, tenths of a degree; 0 (an integrated GPU's answer) and anything past
    /// 150 °C (a misread, not a GPU) are no reading.
    static func celsius(deciCelsius value: UInt32) -> Double? { value > 0 && value < 1500 ? Double(value) / 10 : nil }

    /// CPU busy share since the previous call (kernel time includes idle time); nil on the first call.
    private func cpuPercent() -> Double? {
        var idle = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetSystemTimes(&idle, &kernel, &user) else { return nil }
        func ticks(_ time: FILETIME) -> UInt64 { UInt64(time.dwHighDateTime) << 32 | UInt64(time.dwLowDateTime) }
        let idleNow = ticks(idle), totalNow = ticks(kernel) + ticks(user)
        defer { lastIdle = idleNow; lastTotal = totalNow }
        return Self.busyPercent(idle: idleNow &- lastIdle, total: lastTotal == 0 ? 0 : totalNow &- lastTotal)
    }

    /// The busy share of a span: nil when there is no span yet, never above 100 or below 0.
    static func busyPercent(idle: UInt64, total: UInt64) -> Double? {
        guard total > 0 else { return nil }
        return Double(total - min(idle, total)) * 100 / Double(total)
    }

    /// pdhmsg.h values Swift does not import (they are macros with casts).
    private static let pdhMoreData = PDH_STATUS(bitPattern: 0x8000_07D2)
    private static let pdhValidData: DWORD = 0

    /// Every instance's value of a counter (one for a plain counter, several for a wildcard).
    private func pdhValues(_ counter: PDH_HCOUNTER?) -> [Double]? {
        guard let counter else { return nil }
        var bytes: DWORD = 0, count: DWORD = 0
        let format = DWORD(PDH_FMT_DOUBLE | PDH_FMT_NOCAP100)
        guard PdhGetFormattedCounterArrayW(counter, format, &bytes, &count, nil) == Self.pdhMoreData, bytes > 0 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(bytes), alignment: 8)
        defer { buffer.deallocate() }
        let items = buffer.bindMemory(to: PDH_FMT_COUNTERVALUE_ITEM_W.self, capacity: Int(count))
        guard PdhGetFormattedCounterArrayW(counter, format, &bytes, &count, items) == 0 else { return nil }
        return (0..<Int(count)).compactMap { index in
            items[index].FmtValue.CStatus == Self.pdhValidData ? items[index].FmtValue.doubleValue : nil
        }
    }

    /// "C:\" - the drive Windows runs from, the one whose free space the label shows.
    public static func systemDrive() -> String { (environmentValue("SystemDrive") ?? "C:") + "\\" }

    /// The page files' total size: the commit limit less physical memory.
    private static func pageFileSize() -> UInt64? {
        var info = PERFORMANCE_INFORMATION()
        guard K32GetPerformanceInfo(&info, DWORD(MemoryLayout<PERFORMANCE_INFORMATION>.size)) else { return nil }
        let pages = info.CommitLimit > info.PhysicalTotal ? info.CommitLimit - info.PhysicalTotal : 0
        return UInt64(pages) * UInt64(info.PageSize)
    }

    /// The system disk's temperature from its own driver (IOCTL_STORAGE_QUERY_PROPERTY,
    /// StorageDeviceTemperatureProperty = 52). A handle with no access rights is enough for this query, so no admin.
    /// The output is read by offset: STORAGE_TEMPERATURE_DATA_DESCRIPTOR's InfoCount at 12, the first
    /// STORAGE_TEMPERATURE_INFO's Temperature (°C, SHORT) at 26.
    private static func ssdTemperature() -> Int? {
        guard let handle = HealthReadings.openSystemDisk() else { return nil }
        defer { CloseHandle(handle) }
        var query: [UInt32] = [52, 0, 0]  // PropertyId, QueryType = PropertyStandardQuery, AdditionalParameters
        var output = [UInt8](repeating: 0, count: 512)
        var returned: DWORD = 0
        guard DeviceIoControl(handle, 0x002D_1400, &query, DWORD(query.count * 4), &output, DWORD(output.count), &returned, nil),
              returned >= 28 else { return nil }
        let count = UInt16(output[12]) | UInt16(output[13]) << 8
        guard count > 0 else { return nil }
        let celsius = Int16(bitPattern: UInt16(output[26]) | UInt16(output[27]) << 8)
        return celsius > 0 && celsius < 150 ? Int(celsius) : nil
    }
}

/// The last 10 minutes of the four gauges, for the preview's sparklines: 300 readings 2 s apart, as the Mac's preview.
public struct WinHistory: Sendable, Equatable {
    public static let capacity = 300
    public private(set) var ram: [Double] = [], cpu: [Double] = [], gpu: [Double] = [], celsius: [Double] = []

    public init() {}

    /// An unread value is left out, never stored as 0: a gap is not an idle machine.
    public mutating func add(_ r: WinReadings) {
        func push(_ list: inout [Double], _ value: Double?) {
            guard let value else { return }
            list.append(value)
            if list.count > Self.capacity { list.removeFirst(list.count - Self.capacity) }
        }
        push(&ram, r.total > 0 ? Double(r.used) / 1_073_741_824 : nil)
        push(&cpu, r.cpu)
        push(&gpu, r.gpu)
        push(&celsius, r.celsius)
    }
}

/// Windows' readings as the Mac's alert input, so the warning reasons come from the Mac's own `AlertEngine` (memory red
/// for 30 s, the disk under 15 % free) and the two systems share one rule (T24, T51).
public enum WinWarnings {
    /// The share of RAM under which this PC's memory is critical (why there: `WinMemoryRule`), and as the sentences say it.
    public static func floor(_ r: WinReadings) -> Double { WinMemoryRule.floor(compression: r.compression, total: r.total) }
    public static func floorPercent(_ r: WinReadings) -> Int { WinMemoryRule.percent(floor(r)) }

    /// Available memory is under that share at this very reading.
    public static func isShort(_ r: WinReadings) -> Bool { r.total > 0 && Double(r.free) / Double(r.total) < floor(r) }

    /// Critical once available memory has been under that share for `WinMemoryRule.lasts`; where nobody counted, at once. nil
    /// memory (total 0) is `.unknown`, never normal: an unread reading neither starts nor continues a red streak.
    public static func pressure(_ r: WinReadings) -> PressureLevel {
        guard r.total > 0 else { return .unknown }
        return isShort(r) && r.shortFor ?? .infinity >= WinMemoryRule.lasts ? .critical : .normal
    }

    /// Full, and not red: over this PC's line or not long under it, and under the one that stands where Windows does not squeeze. Windows keeps a full PC there; more memory in use at once
    /// would strain it.
    public static func isFull(_ r: WinReadings) -> Bool { pressure(r) == .normal && Double(r.free) < WinMemoryRule.availableFloor * Double(r.total) }

    /// Full as it is, memory takes a small job (`GateReading.takesSmall`, T286): Windows squeezes what lies unused, and memory has not been red for `WinMemoryRule.calm`.
    /// - shortAt: when a reading last was red; nil for none since Steinra's start.
    public static func takesSmall(_ r: WinReadings, shortAt: Date?, now: Date) -> Bool {
        r.compression == .on && r.total > 0 && !isShort(r) && !(shortAt?.isWithin(WinMemoryRule.calm, of: now) ?? false)
    }

    public static func input(_ r: WinReadings) -> AlertInput {
        AlertInput(pressure: pressure(r), diskFree: r.diskFree, diskTotal: r.diskTotal, floorPercent: floorPercent(r))
    }
}
