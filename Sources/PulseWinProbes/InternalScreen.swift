// The laptop's own screen and its refresh rates (T82 part 3), found and changed as G-Helper's `app/Display/ScreenNative.cs`
// does (seerge/g-helper, GPL-3.0, Copyright (c) Serge): Windows' display paths name the panel built into the laptop, and
// ChangeDisplaySettingsEx changes its rate. Needs no administrator rights (measured on the owner's laptop, 2026-11-29).
import PulseCore
import WinSDK

/// The internal screen as Windows drives it now.
public struct InternalScreen: Equatable, Sendable {
    /// Its GDI name (`\\.\DISPLAY1`), what the display settings calls take.
    public var device: String
    /// The rate in force, in Hz.
    public var rate: Int
    /// Every rate it offers at its current size, in Hz, each once.
    public var rates: [Int]
    public init(device: String, rate: Int, rates: [Int]) { (self.device, self.rate, self.rates) = (device, rate, rates) }
}

public enum InternalScreens {
    /// The internal screen in use now; nil when there is none or it is off (the lid shut on a desk display).
    /// About a hundred display modes are walked: called at start and when the displays change, never on a timer.
    public static func find() -> InternalScreen? {
        guard let device = internalDevice() else { return nil }
        var now = devmode()
        guard withWide(device, { EnumDisplaySettingsW($0, DWORD.max, &now) }) else { return nil }  // DWORD.max: ENUM_CURRENT_SETTINGS
        var rates: Set<Int> = []
        var index: DWORD = 0
        var mode = devmode()
        while withWide(device, { EnumDisplaySettingsW($0, index, &mode) }) {
            if mode.dmPelsWidth == now.dmPelsWidth && mode.dmPelsHeight == now.dmPelsHeight && mode.dmBitsPerPel == now.dmBitsPerPel {
                rates.insert(Int(mode.dmDisplayFrequency))
            }
            index += 1
            mode = devmode()
        }
        return InternalScreen(device: device, rate: Int(now.dmDisplayFrequency), rates: rates.sorted())
    }

    /// Changes the screen's rate, keeping its size, and keeps it for the next sign-in (CDS_UPDATEREGISTRY, as G-Helper);
    /// true when Windows answered DISP_CHANGE_SUCCESSFUL. The screen goes dark for a moment while the panel switches.
    public static func setRate(_ rate: Int, on device: String) -> Bool {
        var mode = devmode()
        guard withWide(device, { EnumDisplaySettingsW($0, DWORD.max, &mode) }) else { return false }
        if Int(mode.dmDisplayFrequency) == rate { return true }
        mode.dmDisplayFrequency = DWORD(rate)
        // Only the rate is asked for: the size and colour depth stay as they are.
        mode.dmFields = DWORD(DM_DISPLAYFREQUENCY)
        return withWide(device, { ChangeDisplaySettingsExW($0, &mode, nil, DWORD(CDS_UPDATEREGISTRY), nil) }) == DISP_CHANGE_SUCCESSFUL
    }

    private static func devmode() -> DEVMODEW {
        var mode = DEVMODEW()
        mode.dmSize = WORD(MemoryLayout<DEVMODEW>.size)
        return mode
    }

    /// The GDI name of the active display path whose target is built in: Windows' "internal" output or embedded
    /// DisplayPort (G-Helper's `IsInternalDisplay`; the owner's panel, CMN1521, hangs off the Intel GPU).
    private static func internalDevice() -> String? {
        activePaths().first { $0.builtIn && !$0.device.isEmpty }?.device
    }

    /// Whether Windows' advanced colour (HDR, or automatic colour management on an SDR screen) is on for the laptop's
    /// own screen: DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO's `advancedColorEnabled` bit (bit 1). G-Helper's visual modes
    /// stand aside then (T82 part 4d). False when there is no such screen or Windows does not say.
    public static func advancedColourOn() -> Bool {
        var pathCount: UINT32 = 0, modeCount: UINT32 = 0
        let flags = UINT32(QDC_ONLY_ACTIVE_PATHS)
        guard GetDisplayConfigBufferSizes(flags, &pathCount, &modeCount) == ERROR_SUCCESS else { return false }
        var paths = [DISPLAYCONFIG_PATH_INFO](repeating: DISPLAYCONFIG_PATH_INFO(), count: Int(pathCount))
        var modes = [DISPLAYCONFIG_MODE_INFO](repeating: DISPLAYCONFIG_MODE_INFO(), count: Int(modeCount))
        guard QueryDisplayConfig(flags, &pathCount, &paths, &modeCount, &modes, nil) == ERROR_SUCCESS else { return false }
        for path in paths.prefix(Int(pathCount)) {
            var target = DISPLAYCONFIG_TARGET_DEVICE_NAME()
            target.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME
            target.header.size = UINT32(MemoryLayout<DISPLAYCONFIG_TARGET_DEVICE_NAME>.size)
            target.header.adapterId = path.targetInfo.adapterId
            target.header.id = path.targetInfo.id
            guard deviceInfo(&target) == ERROR_SUCCESS, target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INTERNAL
                    || target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_DISPLAYPORT_EMBEDDED else { continue }
            var colour = AdvancedColourInfo()
            colour.header.type = DISPLAYCONFIG_DEVICE_INFO_TYPE(rawValue: 9)  // DISPLAYCONFIG_DEVICE_INFO_GET_ADVANCED_COLOR_INFO
            colour.header.size = UINT32(MemoryLayout<AdvancedColourInfo>.size)
            colour.header.adapterId = path.targetInfo.adapterId
            colour.header.id = path.targetInfo.id
            return deviceInfo(&colour) == ERROR_SUCCESS && colour.value & 0b10 != 0
        }
        return false
    }

    /// DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO as laid out in wingdi.h: the header, then a bit field word, the colour
    /// encoding and the bits per channel (32 bytes). Swift does not import its bit-field union by name.
    struct AdvancedColourInfo {
        var header = DISPLAYCONFIG_DEVICE_INFO_HEADER()
        var value: UINT32 = 0
        var encoding: UINT32 = 0
        var bitsPerChannel: UINT32 = 0
    }

    /// Every active display path: whether its screen is built in, and its GDI name ("" when Windows did not give one).
    static func activePaths() -> [(builtIn: Bool, device: String)] {
        var pathCount: UINT32 = 0, modeCount: UINT32 = 0
        let flags = UINT32(QDC_ONLY_ACTIVE_PATHS)
        guard GetDisplayConfigBufferSizes(flags, &pathCount, &modeCount) == ERROR_SUCCESS else { return [] }
        var paths = [DISPLAYCONFIG_PATH_INFO](repeating: DISPLAYCONFIG_PATH_INFO(), count: Int(pathCount))
        var modes = [DISPLAYCONFIG_MODE_INFO](repeating: DISPLAYCONFIG_MODE_INFO(), count: Int(modeCount))
        guard QueryDisplayConfig(flags, &pathCount, &paths, &modeCount, &modes, nil) == ERROR_SUCCESS else { return [] }
        return paths.prefix(Int(pathCount)).map { path in
            var target = DISPLAYCONFIG_TARGET_DEVICE_NAME()
            target.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME
            target.header.size = UINT32(MemoryLayout<DISPLAYCONFIG_TARGET_DEVICE_NAME>.size)
            target.header.adapterId = path.targetInfo.adapterId
            target.header.id = path.targetInfo.id
            let technology = deviceInfo(&target) == ERROR_SUCCESS ? target.outputTechnology : DISPLAYCONFIG_OUTPUT_TECHNOLOGY_OTHER
            var source = DISPLAYCONFIG_SOURCE_DEVICE_NAME()
            source.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME
            source.header.size = UINT32(MemoryLayout<DISPLAYCONFIG_SOURCE_DEVICE_NAME>.size)
            source.header.adapterId = path.sourceInfo.adapterId
            source.header.id = path.sourceInfo.id
            let name = deviceInfo(&source) != ERROR_SUCCESS ? "" : withUnsafeBytes(of: source.viewGdiDeviceName) { raw in
                String(decoding: raw.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self)
            }
            return (technology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INTERNAL
                    || technology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_DISPLAYPORT_EMBEDDED, name)
        }
    }

    /// DisplayConfigGetDeviceInfo on a whole answer struct whose first member is its header. A pointer to `&x.header`
    /// is not enough: Swift may pass a copy of the header alone, and Windows then writes the answer past it (the first
    /// build found no internal screen on the owner's laptop, 2026-11-29).
    private static func deviceInfo<Answer>(_ answer: inout Answer) -> Int32 {
        withUnsafeMutablePointer(to: &answer) { pointer in
            Int32(DisplayConfigGetDeviceInfo(UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: DISPLAYCONFIG_DEVICE_INFO_HEADER.self)))
        }
    }
}
