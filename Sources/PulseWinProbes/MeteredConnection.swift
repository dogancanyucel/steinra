import WinSDK

/// Whether Windows calls the connection in use metered or over its limit (T204): an update of some 20 MB waits for another one, as
/// the Mac's waits out Low Data Mode. Asked of Windows' network list on this PC (INetworkCostManager), no connection is opened.
/// Unknown is not metered. Blocks for a moment: on a worker.
public enum MeteredConnection {
    public static func isInUse() -> Bool {
        let joined = CoInitializeEx(nil, DWORD(COINIT_MULTITHREADED.rawValue))
        defer { if joined >= 0 { CoUninitialize() } }
        // CLSID_NetworkListManager and IID_INetworkCostManager (netlistmgr.h).
        var list = CLSID(Data1: 0xDCB0_0C01, Data2: 0x570F, Data3: 0x4A9B, Data4: (0x8D, 0x69, 0x19, 0x9F, 0xDB, 0xA5, 0x72, 0x3B))
        var costs = IID(Data1: 0xDCB0_0008, Data2: 0x570F, Data3: 0x4A9B, Data4: (0x8D, 0x69, 0x19, 0x9F, 0xDB, 0xA5, 0x72, 0x3B))
        var object: UnsafeMutableRawPointer?
        // 0x17: CLSCTX_ALL.
        guard CoCreateInstance(&list, nil, 0x17, &costs, &object) == S_OK, let object else { return false }
        typealias GetCost = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<DWORD>, UnsafeMutableRawPointer?) -> HRESULT
        typealias Release = @convention(c) (UnsafeMutableRawPointer) -> ULONG
        // IUnknown's three, then GetCost.
        let table = object.assumingMemoryBound(to: UnsafePointer<UnsafeRawPointer>.self).pointee
        defer { _ = unsafeBitCast(table[2], to: Release.self)(object) }
        var cost: DWORD = 0
        guard unsafeBitCast(table[3], to: GetCost.self)(object, &cost, nil) == S_OK else { return false }
        return isMetered(cost)
    }

    /// NLM_CONNECTION_COST: fixed 2, variable 4, over its limit 0x10000, roaming 0x40000.
    static func isMetered(_ cost: DWORD) -> Bool { cost & (0x2 | 0x4 | 0x1_0000 | 0x4_0000) != 0 }
}
