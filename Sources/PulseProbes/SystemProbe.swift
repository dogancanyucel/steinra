import Darwin
import Foundation
import IOKit
import PulseCore

/// Reads memory, CPU, GPU, disk and thermal state. Every read here works inside the App Sandbox too (measured 2026-11-12),
/// so a store build keeps this file.
public final class SystemProbe {
    private var lastTicks: [CPUTicks] = []
    private var lastPercent: (value: Double?, at: ContinuousClock.Instant)?
    public let totalMemory: UInt64
    private let pageSize: UInt64

    public init() {
        var size: UInt64 = 0
        var len = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &size, &len, nil, 0)
        totalMemory = size
        pageSize = UInt64(getpagesize())  // 16 KB on Apple Silicon
    }

    /// "Apple M5" — the chip's name for a bug report (T47). nil if the kernel does not say.
    public static func chipName() -> String? {
        var len = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: len)
        guard sysctlbyname("machdep.cpu.brand_string", &buf, &len, nil, 0) == 0 else { return nil }
        let name = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return name.isEmpty ? nil : name
    }

    static func sysctlInt32(_ name: String) -> Int32? {
        var v: Int32 = 0
        var len = MemoryLayout<Int32>.size
        return sysctlbyname(name, &v, &len, nil, 0) == 0 ? v : nil
    }

    public func memory() -> MemorySnapshot? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        var swap = xsw_usage()
        var swapLen = MemoryLayout<xsw_usage>.size
        let swapOK = sysctlbyname("vm.swapusage", &swap, &swapLen, nil, 0) == 0
        let pages = VMPages(internalPages: UInt64(vm.internal_page_count), purgeable: UInt64(vm.purgeable_count),
                            external: UInt64(vm.external_page_count), wired: UInt64(vm.wire_count),
                            compressor: UInt64(vm.compressor_page_count), free: UInt64(vm.free_count),
                            inactive: UInt64(vm.inactive_count))
        return MemorySnapshot(pages: pages, pageSize: pageSize, total: totalMemory,
                              swapUsed: swapOK ? swap.xsu_used : nil, swapTotal: swapOK ? swap.xsu_total : nil,
                              pressure: PressureLevel(sysctlLevel: Self.sysctlInt32("kern.memorystatus_vm_pressure_level")),
                              freePercent: Self.sysctlInt32("kern.memorystatus_level").map(Int.init))
    }

    /// The shortest time a share of the processor is taken over, in seconds.
    public static let leastWindow = 0.5

    /// Busy % since the previous call; nil on the first call. Asked again sooner than `leastWindow` it is the same answer: a page that
    /// opens cuts a sample short, and the next one covered a few milliseconds, stood on the card for 5 s and in History for good (T206).
    public func cpuPercent(at now: ContinuousClock.Instant = .now) -> Double? {
        if let last = lastPercent, now - last.at < .seconds(Self.leastWindow) { return last.value }
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        // The kernel allocated this array in our address space; it must be handed back or every sample leaks it.
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        var ticks: [CPUTicks] = []
        ticks.reserveCapacity(Int(cpuCount))
        for i in 0..<Int(cpuCount) {
            let base = i * Int(CPU_STATE_MAX)
            func t(_ s: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[base + Int(s)])) }
            ticks.append(CPUTicks(user: t(CPU_STATE_USER), system: t(CPU_STATE_SYSTEM), idle: t(CPU_STATE_IDLE), nice: t(CPU_STATE_NICE)))
        }
        let percent = CPULoad.percent(previous: lastTicks, current: ticks)
        (lastTicks, lastPercent) = (ticks, (percent, now))
        return percent
    }

    public struct GPU: Sendable { public var utilization: Double?; public var memoryInUse: UInt64? }

    public func gpu() -> GPU {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else {
            return GPU(utilization: nil, memoryInUse: nil)
        }
        defer { IOObjectRelease(it) }
        var result = GPU(utilization: nil, memoryInUse: nil)
        var s = IOIteratorNext(it)
        while s != 0 {
            if let st = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] {
                if let u = (st["Device Utilization %"] as? NSNumber)?.doubleValue { result.utilization = max(result.utilization ?? 0, u) }  // not words: IOKit's key
                if let m = (st["In use system memory"] as? NSNumber)?.uint64Value { result.memoryInUse = (result.memoryInUse ?? 0) + m }  // not words: IOKit's key
            }
            IOObjectRelease(s)
            s = IOIteratorNext(it)
        }
        return result
    }

    public struct Disk: Sendable { public var free: UInt64; public var total: UInt64 }

    /// The startup disk's size, and what a program can write to it now. Finder's number counts what macOS could purge besides: it goes up and down by 40 GB within a
    /// minute, and stood at 15.4 GB as the last 0.13 went and every write failed (T299). Cheap enough for every look, as that number was not (4.7 ms, and work for
    /// macOS's own `deleted`).
    public func disk() -> Disk? {
        var s = statfs()
        guard statfs(SSDRules.dataRoot, &s) == 0, s.f_blocks > 0 else { return nil }
        return Disk(free: UInt64(s.f_bavail) * UInt64(s.f_bsize), total: UInt64(s.f_blocks) * UInt64(s.f_bsize))
    }

    /// Whether macOS still clears old files after the restart (T311): one `stat`, no root.
    public func isClearing(folder: String = RestartClearing.folder, started: Date? = SystemProbe.started, now: Date) -> Bool {
        var s = stat()
        return RestartClearing.isOn(links: lstat(folder, &s) == 0 ? Int(s.st_nlink) : nil, started: started, now: now)
    }

    /// When this Mac was started. Asked anew each time: macOS moves it when the clock is set.
    public static var started: Date? {
        var time = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0, time.tv_sec > 0 else { return nil }  // not words: a kernel value's name
        return Date(timeIntervalSince1970: Double(time.tv_sec))
    }

    /// Free for important use as macOS answered it; nil where it does not say, which it does with a 0 (a sandboxed shell, 2026-12-15).
    /// Taken as read, that 0 rang "Startup disk is 0% free" at once (T206).
    static func importantFree(_ said: Int64?) -> UInt64? { said.flatMap { $0 > 0 ? UInt64($0) : nil } }

    public func thermalState() -> ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }
}
