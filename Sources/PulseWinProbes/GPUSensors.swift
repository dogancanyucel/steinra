// Each graphics adapter's own temperature, as Task Manager's GPU page shows it (T107), and how much memory of its own it has (T357): the kernel graphics
// interface's adapter data (D3DKMTQueryAdapterInfo, KMTQAITYPE_ADAPTERPERFDATA and _GETSEGMENTSIZE), without admin. The ACPI thermal zone the
// strip read before is the board's, not the GPU's: under a GPU render it can sit below the GPU it shares a heat pipe with.
// d3dkmthk.h is not in Swift's WinSDK module, so the functions are looked up in gdi32.dll by name and the structures are
// written and read by offset (layouts from the 10.0.26100 SDK's shared\d3dkmthk.h).
import Foundation
import PulseCore
import WinSDK

final class GPUSensors {
    private typealias Call = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private let enumerate: Call?, query: Call?, close: Call?

    init() {
        let gdi = withWide("gdi32.dll") { LoadLibraryW($0) }  // not words: a system DLL's name
        func find(_ name: String) -> Call? { gdi.flatMap { GetProcAddress($0, name) }.map { unsafeBitCast($0, to: Call.self) } }
        enumerate = find("D3DKMTEnumAdapters2"); query = find("D3DKMTQueryAdapterInfo")  // not words: gdi32 exports
        close = find("D3DKMTCloseAdapter")  // not words: a gdi32 export
    }

    /// The hottest adapter's °C; nil when none reports one (an integrated GPU answers 0, the Basic Render Driver refuses).
    /// The adapters are listed afresh each time, never kept: GPU Eco takes the separate GPU off the bus and brings it back
    /// as a new adapter, and a list, the queries and the closes took 0.011 ms for three adapters (PLAN.md "T107").
    func hottest() -> Double? {
        let adapters = open()
        defer { closeAll(adapters) }
        return adapters.compactMap { temperature($0.handle).flatMap(WinMeter.celsius(deciCelsius:)) }.max()
    }

    /// Each adapter's name in PDH's counters, in small letters, and the memory that is its own; 0 for one without any. Three adapters took 0.8 ms (2026-12-28).
    func ownMemory() -> [(luid: String, bytes: UInt64)] {
        let adapters = open()
        defer { closeAll(adapters) }
        // D3DKMT_SEGMENTSIZEINFO: DedicatedVideoMemorySize, DedicatedSystemMemorySize, SharedSystemMemorySize, a ULONGLONG each.
        return adapters.compactMap { a in ask(a.handle, type: 3, bytes: 24).map { (a.luid, $0.withUnsafeBytes { $0.load(as: UInt64.self) }) } }
    }

    /// D3DKMT_ADAPTER_PERFDATA (64 bytes, 8-aligned): Temperature, deci-Celsius, at offset 56; nil when the adapter
    /// refused the query.
    private func temperature(_ adapter: UInt32) -> UInt32? {
        ask(adapter, type: 62, bytes: 64)?.withUnsafeBytes { $0.load(fromByteOffset: 56, as: UInt32.self) }
    }

    /// One of the adapter's structures; nil when it refused the query.
    private func ask(_ adapter: UInt32, type: Int32, bytes count: Int) -> [UInt64]? {
        guard let query else { return nil }
        var data = [UInt64](repeating: 0, count: count / 8)
        let status = data.withUnsafeMutableBytes { bytes -> Int32 in
            // D3DKMT_QUERYADAPTERINFO: hAdapter, Type, pPrivateDriverData, PrivateDriverDataSize.
            var request = [UInt64](repeating: 0, count: 3)
            request.withUnsafeMutableBytes { raw in
                raw.storeBytes(of: adapter, toByteOffset: 0, as: UInt32.self)
                raw.storeBytes(of: type, toByteOffset: 4, as: Int32.self)
                raw.storeBytes(of: UInt64(UInt(bitPattern: bytes.baseAddress)), toByteOffset: 8, as: UInt64.self)
                raw.storeBytes(of: UInt32(count), toByteOffset: 16, as: UInt32.self)
            }
            return request.withUnsafeMutableBytes { query($0.baseAddress!) }
        }
        return status == 0 ? data : nil
    }

    /// Opens every adapter (D3DKMT_ENUMADAPTERS2: NumAdapters, then a pointer to 20-byte D3DKMT_ADAPTERINFO entries whose
    /// first two fields are the handle and the LUID); the first call, with no array, asks for the count.
    private func open() -> [(handle: UInt32, luid: String)] {
        guard let enumerate else { return [] }
        var header = [UInt64](repeating: 0, count: 2)
        guard header.withUnsafeMutableBytes({ enumerate($0.baseAddress!) }) == 0 else { return [] }
        let count = Int(header.withUnsafeBytes { $0.load(as: UInt32.self) })
        guard count > 0, count < 64 else { return [] }
        var entries = [UInt8](repeating: 0, count: count * 20)
        let status = entries.withUnsafeMutableBytes { list -> Int32 in
            header.withUnsafeMutableBytes { raw in
                raw.storeBytes(of: UInt64(UInt(bitPattern: list.baseAddress)), toByteOffset: 8, as: UInt64.self)
            }
            return header.withUnsafeMutableBytes { enumerate($0.baseAddress!) }
        }
        guard status == 0 else { return [] }
        let opened = min(Int(header.withUnsafeBytes { $0.load(as: UInt32.self) }), count)
        return (0..<opened).map { index in
            entries.withUnsafeBytes { raw in
                func word(_ offset: Int) -> UInt32 { raw.loadUnaligned(fromByteOffset: index * 20 + offset, as: UInt32.self) }
                return (word(0), String(format: "luid_0x%08x_0x%08x", word(8), word(4)))  // not words: PDH's name for an adapter
            }
        }
    }

    /// Every handle EnumAdapters2 opened is closed (D3DKMT_CLOSEADAPTER: the handle alone).
    private func closeAll(_ adapters: [(handle: UInt32, luid: String)]) {
        guard let close else { return }
        for adapter in adapters { var handle = adapter.handle; _ = close(&handle) }
    }
}
