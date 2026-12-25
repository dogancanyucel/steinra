import Foundation
import PulseCore
import WinSDK

/// How much of its own memory a process has compressed or in the page file (T301). No counter says it: what a program was promised less what it has in memory is mostly memory it never
/// touched - of a render's 3.4 GB 0.8 lay in memory, 0.5 in the page file, and 2.0 had never been used (2026-12-25). So its page tables are asked, page by page: where a page lies, never
/// what it holds. That takes 0.4 µs a page, 1.2 s for all 227 programs of that night, so only those are asked that can hold some of it, and on a worker.
public enum PagedMemory {
    /// By process; one that Windows does not let be asked (an administrator's) is left out.
    public static func read(_ pids: [UInt32]) -> [UInt32: UInt64] {
        var out: [UInt32: UInt64] = [:]
        for pid in pids {
            guard let most = atMost(pid), most >= worthAsking, let bytes = bytes(of: pid) else { continue }
            out[pid] = bytes
        }
        return out
    }
    /// Dozens of a browser's processes hold a few megabytes there each, which add up.
    static let worthAsking: UInt64 = 4 << 20

    /// What it was promised and has not in memory: compressed, in the page file, or never used.
    static func atMost(_ pid: UInt32) -> UInt64? {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, pid) else { return nil }
        defer { CloseHandle(process) }
        var counters = PROCESS_MEMORY_COUNTERS_EX2()
        let size = DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS_EX2>.size)
        counters.cb = size
        let read = withUnsafeMutablePointer(to: &counters) { $0.withMemoryRebound(to: PROCESS_MEMORY_COUNTERS.self, capacity: 1) { K32GetProcessMemoryInfo(process, $0, size) } }
        guard read else { return nil }
        let promised = UInt64(counters.PrivateUsage), inMemory = UInt64(counters.PrivateWorkingSetSize)
        return promised > inMemory ? promised - inMemory : 0
    }

    static func bytes(of pid: UInt32) -> UInt64? {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_INFORMATION), false, pid) else { return nil }
        defer { CloseHandle(process) }
        // Pairs of an address and what Windows says of it (PSAPI_WORKING_SET_EX_INFORMATION).
        let step = 1 << 15, page: UInt = 4096
        let block = UnsafeMutablePointer<UInt>.allocate(capacity: 2 * step)
        defer { block.deallocate() }
        var region = MEMORY_BASIC_INFORMATION(), at: UInt = 0, paged: UInt64 = 0
        while VirtualQueryEx(process, UnsafeRawPointer(bitPattern: at), &region, SIZE_T(MemoryLayout<MEMORY_BASIC_INFORMATION>.size)) != 0 {
            let start = UInt(bitPattern: region.BaseAddress), end = start + UInt(region.RegionSize)
            if region.State == DWORD(MEM_COMMIT), region.Type == DWORD(MEM_PRIVATE) {
                var from = start
                while from < end {
                    let count = min(step, Int((end - from) / page))
                    guard count > 0 else { break }
                    for i in 0..<count { (block[2 * i], block[2 * i + 1]) = (from + UInt(i) * page, 0) }
                    guard K32QueryWorkingSetEx(process, block, DWORD(count * 16)) else { return nil }  // it has ended
                    for i in 0..<count where isPaged(block[2 * i + 1]) { paged += UInt64(page) }
                    from += UInt(count) * page
                }
            }
            guard end > at else { break }
            at = end
        }
        return paged
    }

    /// Of a page that is not in the process's memory (bit 0) bits 22 and 23 say where it lies: 0 nowhere, for it was never used; 1 in memory still, on Windows' own lists; 2 in the page
    /// file, and the compressed store is one to it.
    static func isPaged(_ word: UInt) -> Bool { word & 1 == 0 && (word >> 22) & 3 == 2 }
}
