// Each graphics adapter's own temperature, as Task Manager's GPU page shows it (T107): the kernel graphics interface's
// adapter performance data (D3DKMTQueryAdapterInfo, KMTQAITYPE_ADAPTERPERFDATA), without admin. The ACPI thermal zone the
// strip read before is the board's, not the GPU's: under a GPU render it can sit below the GPU it shares a heat pipe with.
// d3dkmthk.h is not in Swift's WinSDK module, so the functions are looked up in gdi32.dll by name and the structures are
// written and read by offset (layouts from the 10.0.26100 SDK's shared\d3dkmthk.h).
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
        return adapters.compactMap { temperature($0).flatMap(WinMeter.celsius(deciCelsius:)) }.max()
    }

    /// D3DKMT_ADAPTER_PERFDATA (64 bytes, 8-aligned): Temperature, deci-Celsius, at offset 56; nil when the adapter
    /// refused the query.
    private func temperature(_ adapter: UInt32) -> UInt32? {
        guard let query else { return nil }
        var data = [UInt8](repeating: 0, count: 64)
        let status = data.withUnsafeMutableBytes { bytes -> Int32 in
            // D3DKMT_QUERYADAPTERINFO: hAdapter, Type (62 = ADAPTERPERFDATA), pPrivateDriverData, PrivateDriverDataSize.
            var request = [UInt64](repeating: 0, count: 3)
            request.withUnsafeMutableBytes { raw in
                raw.storeBytes(of: adapter, toByteOffset: 0, as: UInt32.self)
                raw.storeBytes(of: Int32(62), toByteOffset: 4, as: Int32.self)
                raw.storeBytes(of: UInt64(UInt(bitPattern: bytes.baseAddress)), toByteOffset: 8, as: UInt64.self)
                raw.storeBytes(of: UInt32(64), toByteOffset: 16, as: UInt32.self)
            }
            return request.withUnsafeMutableBytes { query($0.baseAddress!) }
        }
        return status == 0 ? data.withUnsafeBytes { $0.load(fromByteOffset: 56, as: UInt32.self) } : nil
    }

    /// Opens every adapter (D3DKMT_ENUMADAPTERS2: NumAdapters, then a pointer to 20-byte D3DKMT_ADAPTERINFO entries whose
    /// first field is the handle); the first call, with no array, asks for the count.
    private func open() -> [UInt32] {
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
        return (0..<opened).map { index in entries.withUnsafeBytes { $0.load(fromByteOffset: index * 20, as: UInt32.self) } }
    }

    /// Every handle EnumAdapters2 opened is closed (D3DKMT_CLOSEADAPTER: the handle alone).
    private func closeAll(_ adapters: [UInt32]) {
        guard let close else { return }
        for adapter in adapters { var handle = adapter; _ = close(&handle) }
    }
}
