import Darwin
import Foundation
import IOKit
import PulseCore

/// Reads each process's accumulated GPU time from the GPU's user clients (`AGXDeviceUserClient` under the
/// `IOAccelerator`, keyed by `IOUserClientCreator`'s pid) and names the biggest holders against the read before (T82).
/// The gate calls it once a look while a GPU job has waited long, so two reads are 5 s apart without a sleep. No
/// privilege needed: `ioreg` reads the same in 12 ms (measured 2026-12-05).
public final class GPUHolderWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var previous: GPUHolders.Reading?
    private let read: @Sendable (Date) -> GPUHolders.Reading

    public init(read: @escaping @Sendable (Date) -> GPUHolders.Reading = GPUHolderWatch.readNow) { self.read = read }

    /// The holders since the last call; nil on the first call, or when the last one is older than `GPUHolders.maxGap`.
    public func holders(now: Date) -> [GPUHolder]? {
        let current = read(now)
        return lock.withLock {
            defer { previous = current }
            return previous.flatMap { GPUHolders.between($0, current) }
        }
    }

    public static func readNow(_ at: Date) -> GPUHolders.Reading {
        var nanos: [Int32: UInt64] = [:]
        var names: [Int32: String] = [:]
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS else {
            return GPUHolders.Reading(at: at, gpuNanos: [:], names: [:])
        }
        defer { IOObjectRelease(accelerators) }
        var accelerator = IOIteratorNext(accelerators)
        while accelerator != 0 {
            var clients: io_iterator_t = 0
            if IORegistryEntryCreateIterator(accelerator, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &clients) == KERN_SUCCESS {
                var client = IOIteratorNext(clients)
                while client != 0 {
                    if let (pid, creator) = creator(client) {
                        nanos[pid, default: 0] += gpuNanos(client)
                        names[pid] = names[pid] ?? name(pid) ?? creator
                    }
                    IOObjectRelease(client)
                    client = IOIteratorNext(clients)
                }
                IOObjectRelease(clients)
            }
            IOObjectRelease(accelerator)
            accelerator = IOIteratorNext(accelerators)
        }
        return GPUHolders.Reading(at: at, gpuNanos: nanos, names: names)
    }

    /// "pid 168, WindowServer" → (168, "WindowServer"); the name is the kernel's short one (16 characters).
    static func creator(_ entry: io_registry_entry_t) -> (Int32, String)? {
        guard let text = IORegistryEntryCreateCFProperty(entry, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String else { return nil }
        return parseCreator(text)
    }

    static func parseCreator(_ text: String) -> (Int32, String)? {
        guard text.hasPrefix("pid "), let comma = text.firstIndex(of: ",") else { return nil }  // not words: IOKit's format
        guard let pid = Int32(text[text.index(text.startIndex, offsetBy: 4)..<comma]), pid > 0 else { return nil }
        return (pid, text[text.index(after: comma)...].trimmingCharacters(in: .whitespaces))
    }

    private static func gpuNanos(_ entry: io_registry_entry_t) -> UInt64 {
        guard let usage = IORegistryEntryCreateCFProperty(entry, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [[String: Any]] else { return 0 }
        return usage.reduce(0) { $0 + ((($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value) ?? 0) }  // not words: IOKit's key
    }

    /// The executable's full name ("Claude Helper (Renderer)"), where the creator holds only 16 characters.
    private static func name(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        let path = String(decoding: buf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path).lastPathComponent
    }
}
