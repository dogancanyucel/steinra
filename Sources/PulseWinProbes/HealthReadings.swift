// The health check's facts on Windows (T51), each read the way Windows' own Settings reads it and without admin rights
// or the network (PLAN.md "T51 Health check on Windows"): the system disk's driver for its health, the battery's driver
// for its capacity, Windows Update's local store for what waits, and where Windows Backup and File History keep their
// settings. Each read is on its own, so one slow or failed fact never holds the others; the judging is WinHealth's.
import Foundation
import PulseCore
import WinSDK

public enum HealthReadings {
    // MARK: Free space

    /// The system drive's free and total bytes, as the Overview's Disk card reads them.
    public static func space() -> (free: UInt64, total: UInt64)? {
        var available = ULARGE_INTEGER(), total = ULARGE_INTEGER(), free = ULARGE_INTEGER()
        guard withWide(WinMeter.systemDrive(), { GetDiskFreeSpaceExW($0, &available, &total, &free) }) else { return nil }
        return (available.QuadPart, total.QuadPart)
    }

    // MARK: Disk health

    /// The system disk's own verdict: the NVMe health log, or a SATA disk's failure prediction. nil when the disk could
    /// not be opened; `notReported` when it answers neither query (a USB or virtual disk).
    public static func disk() -> WinHealth.Disk? {
        guard let handle = openSystemDisk() else { return nil }
        defer { CloseHandle(handle) }
        if let log = nvmeHealthLog(handle), let disk = WinHealth.disk(nvmeLog: log) { return disk }
        var answer = [UInt8](repeating: 0, count: 516)  // STORAGE_PREDICT_FAILURE: PredictFailure, VendorSpecific[512]
        var returned: DWORD = 0
        // IOCTL_STORAGE_PREDICT_FAILURE, FILE_ANY_ACCESS: answered on a handle with no access rights.
        if DeviceIoControl(handle, 0x002D_1100, nil, 0, &answer, DWORD(answer.count), &returned, nil), returned >= 4 {
            return WinHealth.disk(predictFailure: answer.withUnsafeBytes { $0.load(as: UInt32.self) })
        }
        return WinHealth.Disk(smart: .notReported, lifeLeft: nil)
    }

    /// The physical disk that holds the system drive (`\\.\PhysicalDrive<n>`), opened with no access rights: enough for
    /// the storage driver's queries, so no admin. Disk 0 is not always the system disk on a machine with two.
    static func openSystemDisk() -> HANDLE? {
        guard let number = systemDiskNumber() else { return nil }
        let handle = withWide("\\\\.\\PhysicalDrive\(number)") {
            CreateFileW($0, 0, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), 0, nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        return handle
    }

    /// The disk number of the system drive's volume (IOCTL_STORAGE_GET_DEVICE_NUMBER: DeviceType, DeviceNumber,
    /// PartitionNumber), asked on `\\.\C:` opened with no access rights.
    public static func systemDiskNumber() -> UInt32? {
        let volume = "\\\\.\\" + WinMeter.systemDrive().prefix(2)
        let handle = withWide(volume) { CreateFileW($0, 0, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), 0, nil) }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var number: [UInt32] = [0, 0, 0]
        var returned: DWORD = 0
        guard DeviceIoControl(handle, 0x002D_1080, nil, 0, &number, DWORD(number.count * 4), &returned, nil), returned >= 8
        else { return nil }
        return number[1]
    }

    /// The NVMe SMART / Health Information log (page 02h, 512 bytes) through IOCTL_STORAGE_QUERY_PROPERTY with
    /// StorageDeviceProtocolSpecificProperty (50). The query is STORAGE_PROPERTY_QUERY's PropertyId and QueryType, then
    /// STORAGE_PROTOCOL_SPECIFIC_DATA (40 bytes: ProtocolType 3 = NVMe, DataType 2 = log page, RequestValue 2 = the
    /// health page, RequestSubValue, ProtocolDataOffset 40, ProtocolDataLength 512, ...); the answer is
    /// STORAGE_PROTOCOL_DATA_DESCRIPTOR (Version, Size, the same 40 bytes) with the log after them. nil for a disk that is
    /// not NVMe. Measured on the laptop without admin: 560 bytes returned.
    static func nvmeHealthLog(_ handle: HANDLE) -> [UInt8]? {
        let header = 8, specific = 40, length = 512
        var query = [UInt8](repeating: 0, count: header + specific + length)
        func put(_ value: UInt32, at offset: Int) {
            withUnsafeBytes(of: value.littleEndian) { query.replaceSubrange(offset..<offset + 4, with: $0) }
        }
        put(50, at: 0)
        put(3, at: header)
        put(2, at: header + 4)
        put(2, at: header + 8)
        put(UInt32(specific), at: header + 16)
        put(UInt32(length), at: header + 20)
        var answer = [UInt8](repeating: 0, count: query.count)
        var returned: DWORD = 0
        guard DeviceIoControl(handle, 0x002D_1400, &query, DWORD(query.count), &answer, DWORD(answer.count), &returned, nil),
              Int(returned) >= header + specific + 6 else { return nil }
        return Array(answer[(header + specific)...].prefix(Int(returned) - header - specific))
    }

    // MARK: Battery

    public enum Battery: Sendable, Equatable {
        /// No battery device: a desktop. The row is left out, as the Mac's is on a Mac without one.
        case absent
        case read(percent: Double?, cycles: Int?)
    }

    /// The first battery's design and full-charge capacity from its own driver (IOCTL_BATTERY_QUERY_TAG, then
    /// IOCTL_BATTERY_QUERY_INFORMATION's BatteryInformation), found through SetupAPI's battery device interface. nil when
    /// the device could not be read: unknown, never "no battery".
    public static func battery() -> Battery? {
        var batteryClass = GUID(Data1: 0x7263_1E54, Data2: 0x78A4, Data3: 0x11D0, Data4: (0xBC, 0xF7, 0x00, 0xAA, 0x00, 0xB7, 0xB3, 0x2A))
        guard let paths = SetupAPI.shared?.interfacePaths(&batteryClass, limit: 1) else { return nil }
        guard let path = paths.first else { return Battery.absent }
        // The battery's queries ask FILE_READ_ACCESS.
        let handle = withWide(path) {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING),
                        DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var wait: UInt32 = 0, tag: UInt32 = 0
        var returned: DWORD = 0
        guard DeviceIoControl(handle, 0x0029_4040, &wait, 4, &tag, 4, &returned, nil), tag != 0 else { return nil }
        var query: [UInt32] = [tag, 0, 0]  // Tag, InformationLevel = BatteryInformation, AtRate
        // BATTERY_INFORMATION, 36 bytes: Capabilities, Technology + 3 reserved, Chemistry[4], DesignedCapacity,
        // FullChargedCapacity, DefaultAlert1, DefaultAlert2, CriticalBias, CycleCount.
        var info = [UInt32](repeating: 0, count: 9)
        guard DeviceIoControl(handle, 0x0029_4044, &query, 12, &info, 36, &returned, nil), returned >= 36 else { return nil }
        let relative = info[0] & 0x4000_0000 != 0  // BATTERY_CAPACITY_RELATIVE
        return .read(percent: WinHealth.batteryPercent(designed: info[3], fullCharged: info[4], relative: relative),
                     cycles: WinHealth.cycles(info[8]))
    }

    // MARK: Backup

    /// The folder of each OneDrive account of this user as it is now: a subkey each of the user's OneDrive key, its folder in `UserFolder`. nil when the
    /// accounts cannot be listed.
    static func oneDriveFolders(accounts: String = #"Software\Microsoft\OneDrive\Accounts"#) -> [String]? {  // not words: a registry key
        Registry.subkeys(HKEY_CURRENT_USER, accounts)?.compactMap { name in
            Registry.values(HKEY_CURRENT_USER, accounts + "\\" + name)?.first { $0.name == "UserFolder" }?.text  // not words: a value's name
        }
    }

    /// Windows Backup's OneDrive folders and File History's settings. File History keeps `Config1.xml` in the user's local app data once
    /// it is set up (not seen on the laptop, where neither is set up, 2026-11-28).
    public static func backup() -> WinHealth.Backup? {
        guard let roots = oneDriveFolders() else { return nil }
        var ids = [FOLDERID_Desktop, FOLDERID_Documents, FOLDERID_Pictures]
        let folders = ids.indices.compactMap { knownFolder(&ids[$0]) }
        guard folders.count == WinHealth.backupFolders else { return nil }
        let fileHistory = environmentValue("LOCALAPPDATA").map {
            StartupItems.exists($0 + #"\Microsoft\Windows\FileHistory\Configuration\Config1.xml"#)  // not words: a path
        } ?? false
        return WinHealth.backup(foldersInOneDrive: WinHealth.foldersInOneDrive(folders, oneDriveRoots: roots),
                                fileHistory: fileHistory)
    }

    static func knownFolder(_ id: inout KNOWNFOLDERID) -> String? {
        var path: PWSTR?
        defer { CoTaskMemFree(path) }
        guard SHGetKnownFolderPath(&id, 0, nil, &path) == S_OK, let path else { return nil }
        return String(decodingCString: path, as: UTF16.self)
    }

    // MARK: Windows Update

    /// What Windows Update's last search left: the updates not installed and not hidden, searched in the local store
    /// only (IUpdateSearcher.Online = false, so nothing goes to Microsoft's servers; 1.7 s on the laptop), the last
    /// successful search's date and whether a restart is pending. Runs on a worker thread; COM is set up for it here.
    /// nil when the search could not run.
    public static func updates() -> WinHealth.Updates? { withCOM { searchUpdates() } }

    static func searchUpdates() -> WinHealth.Updates? {
        let checked = Automation("Microsoft.Update.AutoUpdate")?.object("Results")?.date("LastSearchSuccessDate")  // not words: COM names
        let restart = Automation("Microsoft.Update.SystemInfo")?.bool("RebootRequired")
        guard let searcher = Automation("Microsoft.Update.Session")?.call("CreateUpdateSearcher"),
              searcher.put("Online", false),
              let result = searcher.call("Search", "IsInstalled=0 and IsHidden=0"),  // not words: a search query
              // OperationResultCode: 2 succeeded, 3 succeeded with errors (some updates unread); others failed.
              let code = result.int("ResultCode"), code == 2 || code == 3,
              let found = result.object("Updates"), let count = found.int("Count") else { return nil }
        var list: [WinHealth.Update] = [], partly = code == 3
        for index in 0..<count {
            guard let update = found.item(index), let title = update.string("Title") else { partly = true; continue }
            var categories: [String] = []
            if let all = update.object("Categories"), let n = all.int("Count") {
                categories = (0..<n).compactMap { all.item($0)?.string("CategoryID") }
            }
            list.append(WinHealth.Update(title: title, automatic: update.bool("AutoSelectOnWebSites") ?? false, categories: categories))
        }
        return WinHealth.updates(list, checked: checked, restart: restart, partly: partly)
    }

    // MARK: Open at login

    /// The startup list's entries that start and those kept off, from the same read as the Open at login page; nil
    /// when a place could not be read, so a count is never short.
    public static func login() -> (on: Int, off: Int)? {
        let read = StartupItems.read()
        return WinStartup.counts(read.items, unreadPlaces: read.unread.count)
    }
}

/// SetupAPI's four calls the battery read and the USB Aura keyboard's match need. WinSDK's Swift module does not carry setupapi.h, so they are taken
/// from setupapi.dll by name, as Glass.swift takes SetWindowCompositionAttribute; their signatures are the documented ones.
struct SetupAPI: @unchecked Sendable {
    typealias ClassDevices = @convention(c) (UnsafeMutablePointer<GUID>?, UnsafePointer<WCHAR>?, HWND?, DWORD) -> UnsafeMutableRawPointer?
    typealias EnumInterfaces = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutablePointer<GUID>?,
                                               DWORD, UnsafeMutableRawPointer?) -> Int32
    typealias InterfaceDetail = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
                                                DWORD, UnsafeMutablePointer<DWORD>?, UnsafeMutableRawPointer?) -> Int32
    typealias DestroyList = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    let classDevices: ClassDevices
    let enumInterfaces: EnumInterfaces
    let interfaceDetail: InterfaceDetail
    let destroyList: DestroyList

    static let shared: SetupAPI? = {
        guard let library = withWide("setupapi.dll", { LoadLibraryW($0) }),
              let a = GetProcAddress(library, "SetupDiGetClassDevsW"),
              let b = GetProcAddress(library, "SetupDiEnumDeviceInterfaces"),
              let c = GetProcAddress(library, "SetupDiGetDeviceInterfaceDetailW"),
              let d = GetProcAddress(library, "SetupDiDestroyDeviceInfoList") else { return nil }
        return SetupAPI(classDevices: unsafeBitCast(a, to: ClassDevices.self), enumInterfaces: unsafeBitCast(b, to: EnumInterfaces.self),
                        interfaceDetail: unsafeBitCast(c, to: InterfaceDetail.self), destroyList: unsafeBitCast(d, to: DestroyList.self))
    }()

    /// The paths of the present devices with interface `kind`, at most `limit`; empty when there is none, nil when the
    /// list could not be read (unknown, never "none").
    func interfacePaths(_ kind: inout GUID, limit: Int = .max) -> [String]? {
        // DIGCF_PRESENT | DIGCF_DEVICEINTERFACE
        guard let list = classDevices(&kind, nil, nil, 0x12), UInt(bitPattern: list) != UInt.max else { return nil }
        defer { _ = destroyList(list) }
        var paths: [String] = []
        var index: DWORD = 0
        while paths.count < limit {
            // SP_DEVICE_INTERFACE_DATA on x64: cbSize, the class GUID, Flags, Reserved (a pointer) = 32 bytes.
            var interface = [UInt8](repeating: 0, count: 32)
            interface.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(32), as: UInt32.self) }
            let found = interface.withUnsafeMutableBytes { enumInterfaces(list, nil, &kind, index, $0.baseAddress) }
            if found == 0 { return GetLastError() == DWORD(ERROR_NO_MORE_ITEMS) ? paths : nil }
            index += 1
            var needed: DWORD = 0
            _ = interface.withUnsafeMutableBytes { interfaceDetail(list, $0.baseAddress, nil, 0, &needed, nil) }
            guard needed > 8 else { return nil }
            // SP_DEVICE_INTERFACE_DETAIL_DATA_W: cbSize (8 on x64, the struct's padded size), then the path.
            var detail = [UInt8](repeating: 0, count: Int(needed))
            detail.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(8), as: UInt32.self) }
            let ok = interface.withUnsafeMutableBytes { i in
                detail.withUnsafeMutableBytes { interfaceDetail(list, i.baseAddress, $0.baseAddress, needed, nil, nil) }
            }
            guard ok != 0 else { return nil }
            let units = detail[4...].withUnsafeBytes { Array($0.bindMemory(to: WCHAR.self)) }.prefix { $0 != 0 }
            paths.append(String(decoding: units, as: UTF16.self))
        }
        return paths
    }
}

/// Runs `body` with COM set up on this thread. Every COM object `body` makes is a local of the closure, so it is
/// released when the closure returns - before CoUninitialize, which a `defer` beside the objects does not promise.
func withCOM<T>(_ body: () -> T) -> T {
    let started = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
    let result = body()
    if started >= 0 { CoUninitialize() }
    return result
}

/// A COM automation object reached by name (IDispatch), as a script reaches Windows Update: wuapi.h is not in WinSDK's
/// Swift module, and late binding needs none of its interfaces. One owned reference, released when this goes.
/// A VARIANT is 24 bytes on x64: its type at 0, its value at 8; it is read and written there, so no union is imported.
final class Automation {
    private let object: UnsafeMutablePointer<IDispatch>

    init?(_ progID: String) {
        var clsid = CLSID()
        guard withWide(progID, { CLSIDFromProgID($0, &clsid) }) >= 0 else { return nil }
        var iid = IID_IDispatch
        var out: UnsafeMutableRawPointer?
        let context = DWORD(CLSCTX_INPROC_SERVER.rawValue | CLSCTX_LOCAL_SERVER.rawValue)
        guard CoCreateInstance(&clsid, nil, context, &iid, &out) >= 0, let out else { return nil }
        object = out.assumingMemoryBound(to: IDispatch.self)
    }

    private init(owning object: UnsafeMutablePointer<IDispatch>) { self.object = object }

    deinit { _ = object.pointee.lpVtbl.pointee.Release(object) }

    private typealias Variant = (UInt64, UInt64, UInt64)
    private static let empty: Variant = (0, 0, 0)
    private static let byString: UInt16 = 8, byObject: UInt16 = 9, byBool: UInt16 = 11, byInt: UInt16 = 3, byDate: UInt16 = 7
    private static let byDecimal: UInt16 = 14
    /// DISP_E_EXCEPTION: the server raised its own error into EXCEPINFO (winerror.h's macro does not import).
    private static let raised = Int32(bitPattern: 0x8002_0009)

    private static func type(_ v: Variant) -> UInt16 { UInt16(truncatingIfNeeded: v.0) }

    /// The HRESULT of the last call that failed here: an automation server's own error (WUA's 0x8024xxxx) when it
    /// raised one through EXCEPINFO, else Invoke's or GetIDsOfNames' status; 0 until one fails.
    private(set) var lastError: Int32 = 0

    /// DISPATCH_METHOD 1, DISPATCH_PROPERTYGET 2, DISPATCH_PROPERTYPUT 4. The argument, if any, is owned by the caller.
    private func invoke(_ name: String, _ flags: UInt16, _ argument: Variant?) -> Variant? {
        var id: DISPID = 0
        var noInterface = IID()
        let named = withWide(name) { wide -> HRESULT in
            var names: [LPOLESTR?] = [UnsafeMutablePointer(mutating: wide)]
            return object.pointee.lpVtbl.pointee.GetIDsOfNames(object, &noInterface, &names, 1, 0x0400, &id)
        }
        guard named >= 0 else { lastError = named; return nil }
        var result = Self.empty
        var exception = EXCEPINFO()
        var arguments = [argument ?? Self.empty]
        var putID: DISPID = -3  // DISPID_PROPERTYPUT: a put names its one argument so
        let put = flags == 4
        let status = arguments.withUnsafeMutableBufferPointer { args -> HRESULT in
            withUnsafeMutablePointer(to: &putID) { putPointer in
                withUnsafeMutablePointer(to: &result) { out in
                    args.baseAddress!.withMemoryRebound(to: VARIANT.self, capacity: 1) { argPointer in
                        out.withMemoryRebound(to: VARIANT.self, capacity: 1) { outPointer in
                            var parameters = DISPPARAMS(rgvarg: argument == nil ? nil : argPointer,
                                                        rgdispidNamedArgs: put ? putPointer : nil,
                                                        cArgs: argument == nil ? 0 : 1, cNamedArgs: put ? 1 : 0)
                            return object.pointee.lpVtbl.pointee.Invoke(object, id, &noInterface, 0x0400, WORD(flags),
                                                                        &parameters, put ? nil : outPointer, &exception, nil)
                        }
                    }
                }
            }
        }
        guard status >= 0 else {
            if status == Self.raised {
                if exception.scode == 0, let fill = exception.pfnDeferredFillIn { _ = fill(&exception) }
                SysFreeString(exception.bstrSource)
                SysFreeString(exception.bstrDescription)
                SysFreeString(exception.bstrHelpFile)
            }
            lastError = status == Self.raised && exception.scode != 0 ? exception.scode : status
            return nil
        }
        return result
    }

    private static func clear(_ v: inout Variant) {
        withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: VARIANT.self, capacity: 1) { _ = VariantClear($0) } }
    }

    private func wrap(_ v: Variant?) -> Automation? {
        guard var v else { return nil }
        guard Self.type(v) == Self.byObject, let pointer = UnsafeMutablePointer<IDispatch>(bitPattern: UInt(v.1)) else {
            Self.clear(&v)
            return nil
        }
        return Automation(owning: pointer)  // the VARIANT's reference becomes this object's
    }

    func object(_ property: String) -> Automation? { wrap(invoke(property, 2, nil)) }
    func call(_ method: String) -> Automation? { wrap(invoke(method, 1, nil)) }

    func call(_ method: String, _ text: String) -> Automation? {
        var argument: Variant = (UInt64(Self.byString), 0, 0)
        argument.1 = UInt64(UInt(bitPattern: withWide(text) { SysAllocString($0) }))
        defer { Self.clear(&argument) }
        return wrap(invoke(method, 1, argument))
    }

    /// A method that takes one number (the Task Scheduler's `GetTasks(flags)`, `GetFolders(0)`, `Stop(0)`).
    func call(_ method: String, _ number: Int) -> Automation? {
        wrap(invoke(method, 1, (UInt64(Self.byInt), UInt64(UInt32(bitPattern: Int32(number))), 0)))
    }

    /// A method whose answer is not an object (`Connect`, `Stop`): whether it ran.
    func perform(_ method: String, _ number: Int? = nil) -> Bool {
        let argument = number.map { (UInt64(Self.byInt), UInt64(UInt32(bitPattern: Int32($0))), UInt64(0)) }
        guard var v = invoke(method, 1, argument) else { return false }
        Self.clear(&v)
        return true
    }

    func item(_ index: Int) -> Automation? {
        wrap(invoke("Item", 3, (UInt64(Self.byInt), UInt64(UInt32(bitPattern: Int32(index))), 0)))  // method or property get
    }

    func put(_ property: String, _ value: Bool) -> Bool {
        invoke(property, 4, (UInt64(Self.byBool), value ? 0xFFFF : 0, 0)) != nil  // VARIANT_TRUE is -1 as a 16-bit value
    }

    /// The object as a VT_DISPATCH argument: borrowed for the call (Invoke takes no reference of its own to keep).
    private var argument: Variant { (UInt64(Self.byObject), UInt64(UInt(bitPattern: object)), 0) }

    /// A property set to another automation object (WUA's `downloader.Updates = collection`).
    func put(_ property: String, object value: Automation) -> Bool { invoke(property, 4, value.argument) != nil }

    /// A property set to text (WUA's `session.ClientApplicationID`).
    func put(_ property: String, text: String) -> Bool {
        var value: Variant = (UInt64(Self.byString), 0, 0)
        value.1 = UInt64(UInt(bitPattern: withWide(text) { SysAllocString($0) }))
        defer { Self.clear(&value) }
        return invoke(property, 4, value) != nil
    }

    /// A method that takes an object and answers no object (WUA's `collection.Add(update)`): whether it ran.
    func perform(_ method: String, object value: Automation) -> Bool {
        guard var v = invoke(method, 1, value.argument) else { return false }
        Self.clear(&v)
        return true
    }

    func string(_ property: String) -> String? {
        guard var v = invoke(property, 2, nil) else { return nil }
        defer { Self.clear(&v) }
        guard Self.type(v) == Self.byString, let text = UnsafeMutablePointer<WCHAR>(bitPattern: UInt(v.1)) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: text, count: Int(SysStringLen(text))), as: UTF16.self)
    }

    func bool(_ property: String) -> Bool? {
        guard var v = invoke(property, 2, nil) else { return nil }
        defer { Self.clear(&v) }
        return Self.type(v) == Self.byBool ? UInt16(truncatingIfNeeded: v.1) != 0 : nil
    }

    func int(_ property: String) -> Int? {
        guard var v = invoke(property, 2, nil) else { return nil }
        defer { Self.clear(&v) }
        return Self.type(v) == Self.byInt ? Int(Int32(bitPattern: UInt32(truncatingIfNeeded: v.1))) : nil
    }

    /// A whole number sent as a DECIMAL (WUA's `MaxDownloadSize`): its 96-bit value at bytes 4-7 (high) and 8-15 (low),
    /// its scale at byte 2 and sign at byte 3; nil for a fraction, a negative or one past 64 bits.
    func wholeDecimal(_ property: String) -> Int64? {
        guard var v = invoke(property, 2, nil) else { return nil }
        defer { Self.clear(&v) }
        guard Self.type(v) == Self.byDecimal else { return nil }
        let scale = (v.0 >> 16) & 0xFF, sign = (v.0 >> 24) & 0xFF, high = v.0 >> 32
        guard scale == 0, sign == 0, high == 0, v.1 <= UInt64(Int64.max) else { return nil }
        return Int64(v.1)
    }

    func date(_ property: String) -> Date? {
        guard var v = invoke(property, 2, nil) else { return nil }
        defer { Self.clear(&v) }
        return Self.type(v) == Self.byDate ? WinHealth.date(oleAutomation: Double(bitPattern: v.1)) : nil
    }
}
