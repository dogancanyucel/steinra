// ASUS's ACPI driver and Windows' power mode overlay, as G-Helper drives them (T82; G-Helper's `app/AsusACPI.cs` and
// `app/Mode/PowerNative.cs`, seerge/g-helper, GPL-3.0, Copyright (c) Serge). Measured on the owner's laptop without
// administrator rights, 2026-11-29: the driver opens read/write, a mode write and a charge limit write answer 1, the
// overlay reads and sets (PLAN.md "T51 G-Helper's job - G-Helper's source").
import Foundation
import PulseCore
import WinSDK

/// What this laptop's firmware answers; nil from `detect()` on any machine that is not an ASUS laptop with the driver.
public struct AsusModel: Equatable, Sendable {
    /// The device the mode goes to: `PerformanceMode`, or `VivoBookMode` on VivoBooks (Turbo and Silent swapped).
    public var modeDevice: UInt32
    public var hasChargeLimit: Bool
    public var hasGPUEco: Bool = false
    /// Whether the screen takes overdrive writes; false on the owner's laptop (measured 2026-11-29).
    public var hasOverdrive: Bool = false
    /// Whether the firmware has the TUF keyboard light level (the owner's TUF Gaming F15 FX506HE has it).
    public var hasKeyboardLight: Bool = false
    /// Whether the firmware has the TUF keyboard's RGB lighting (either of G-Helper's two devices).
    public var hasLighting: Bool = false
    /// Whether the firmware takes when the TUF keyboard is lit (startup, asleep, shut down).
    public var hasLightPower: Bool = false
    /// The USB HID Aura keyboards present (T93; none on the owner's TUF).
    public var auraKeyboards: [AuraKeyboard] = []
    /// The USB devices the keyboard light's level goes to (T82 4f; none on the owner's TUF).
    public var auraLightDevices: [AuraLightDevice] = []
    /// The keyboard's LampArray on G-Helper's LampArray models (T93 part 3; none on the owner's TUF).
    public var auraLampArray: AuraLampArrayDevice?
    /// One of G-Helper's Dynamic-Lighting-only models: its lighting goes only through Windows' Dynamic Lighting values
    /// (T93 part 4; false on the owner's TUF).
    public var dynamicLightingOnly: Bool = false
    public init(modeDevice: UInt32, hasChargeLimit: Bool, hasGPUEco: Bool = false, hasOverdrive: Bool = false, hasKeyboardLight: Bool = false, hasLighting: Bool = false,
                hasLightPower: Bool = false, auraKeyboards: [AuraKeyboard] = []) {
        (self.modeDevice, self.hasChargeLimit, self.hasGPUEco, self.hasOverdrive) = (modeDevice, hasChargeLimit, hasGPUEco, hasOverdrive)
        (self.hasKeyboardLight, self.hasLighting, self.hasLightPower, self.auraKeyboards) = (hasKeyboardLight, hasLighting, hasLightPower, auraKeyboards)
    }

    /// Whether the keyboard light's level can be set: through the TUF firmware, USB, or both (G-Helper writes USB on every model).
    public var canSetKeyboardLight: Bool { hasKeyboardLight || !auraLightDevices.isEmpty }
    /// Whether when the keyboard is lit can be set: through the TUF firmware, a USB Aura keyboard, or both.
    public var canSetLightPower: Bool { hasLightPower || !auraKeyboards.isEmpty }
    public var vivoBook: Bool { modeDevice == AsusACPI.vivoBookMode }
    /// Whether the keyboard's colour can be set: through the TUF firmware, a USB Aura keyboard, or both (G-Helper writes both).
    public var canLight: Bool { hasLighting || !auraKeyboards.isEmpty || dynamicLightingOnly }
    /// Breathing's second colour: a USB Aura keyboard on a laptop whose firmware has no TUF lighting, or a
    /// Dynamic-Lighting-only model, whose Breathing is Windows' Wave of two colours (G-Helper's `HasSecondColor`,
    /// `!isACPI || IsDynamicLightingOnly`; a TUF's one-colour keyboard would show a colour it never runs).
    public var hasSecondColour: Bool { (!auraKeyboards.isEmpty && !hasLighting) || dynamicLightingOnly }
    /// Gradient: a Strix keyboard with zones on a laptop without TUF lighting (G-Helper's `isStrixKb`; its TUF list has none).
    public var auraZones: Bool { !hasLighting && auraKeyboards.contains { $0.kind.hasZones } }
}

public enum AsusLaptop {
    /// One call to the driver; nil when it cannot be opened (no ASUS driver) or refuses the call.
    static func call(_ method: UInt32, _ device: UInt32, _ value: UInt32 = 0) -> UInt32? {
        send(AsusACPI.request(method: method, device: device, value: value))
    }

    /// One request's bytes to the driver; its result word, nil when it cannot be opened or refuses the call.
    static func send(_ request: [UInt8]) -> UInt32? {
        let handle = withWide(AsusACPI.devicePath) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil,
                        DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var input = request
        var answer = [UInt8](repeating: 0, count: 16)
        var returned: DWORD = 0
        guard DeviceIoControl(handle, AsusACPI.controlCode, &input, DWORD(input.count), &answer, DWORD(answer.count),
                              &returned, nil) else { return nil }
        return AsusACPI.result(Array(answer.prefix(Int(returned))))
    }

    /// The laptop's model, read once (up to eight driver calls, each well under a millisecond, and one walk of the HID
    /// device list that opens only ASUS keyboards).
    public static func detect(asking: Bool = true) -> AsusModel? {
        let present = { (device: UInt32) in call(AsusACPI.dsts, device).map(AsusACPI.isPresent) ?? false }
        let modeDevice: UInt32
        if present(AsusACPI.performanceMode) { modeDevice = AsusACPI.performanceMode }
        else if present(AsusACPI.vivoBookMode) { modeDevice = AsusACPI.vivoBookMode }
        else { return nil }
        var model = AsusModel(modeDevice: modeDevice, hasChargeLimit: present(AsusACPI.batteryLimit),
                         hasGPUEco: present(AsusACPI.gpuEco),
                         hasOverdrive: call(AsusACPI.dsts, AsusACPI.screenOverdriveSupport).map(AsusACPI.overdriveSupported) ?? false,
                         hasKeyboardLight: present(AsusACPI.keyboardLight),
                         hasLighting: present(AsusACPI.keyboardRGB) || present(AsusACPI.keyboardRGB2),
                         hasLightPower: present(AsusACPI.keyboardState))
        let devices = AuraKeyboard.find(asking: asking)
        model.auraKeyboards = devices.keyboards
        model.auraLightDevices = devices.lightDevices
        model.auraLampArray = devices.lampArray
        model.dynamicLightingOnly = DynamicLighting.isOnlyModel(MachineFacts.model() ?? "")
        return model
    }

    /// Writes the mode to the firmware; true when it answered yes.
    public static func setMode(_ mode: LaptopMode, on model: AsusModel) -> Bool {
        AsusACPI.accepted(call(AsusACPI.devs, model.modeDevice, mode.acpiValue(vivoBook: model.vivoBook)))
    }

    /// Writes the charge limit; a value outside 40-100 is never sent (G-Helper's rule).
    public static func setChargeLimit(_ percent: Int) -> Bool {
        guard LaptopChargeLimit.isValid(percent) else { return false }
        return AsusACPI.accepted(call(AsusACPI.devs, AsusACPI.batteryLimit, UInt32(percent)))
    }

    /// Sets the keyboard light's level; true when the firmware answered yes. G-Helper also sends the level to the
    /// keyboard's USB device on TUF laptops; Steinra writes the firmware alone, whose read-back follows each write on the
    /// owner's laptop (measured 2026-11-29; the light itself is the owner's to see).
    public static func setKeyboard(_ level: LaptopKeyboard) -> Bool {
        AsusACPI.accepted(call(AsusACPI.devs, AsusACPI.keyboardLight, level.acpiValue))
    }

    /// The keyboard light's level now; nil when it cannot be read.
    public static func keyboardNow() -> LaptopKeyboard? {
        call(AsusACPI.dsts, AsusACPI.keyboardLight).flatMap { LaptopKeyboard(status: $0) }
    }

    /// Sets the keyboard's RGB lighting; true when the firmware answered yes. Where the first device says no, G-Helper's
    /// second one gets the bytes twice, opened by 0xB3 and then 0xB4, and its last answer counts.
    public static func setLighting(_ lighting: LaptopLighting) -> Bool {
        if AsusACPI.accepted(send(AsusACPI.request(method: AsusACPI.devs, device: AsusACPI.keyboardRGB, bytes: lighting.bytes()))) {
            return true
        }
        _ = send(AsusACPI.request(method: AsusACPI.devs, device: AsusACPI.keyboardRGB2, bytes: lighting.bytes(first: false)))
        return AsusACPI.accepted(send(AsusACPI.request(method: AsusACPI.devs, device: AsusACPI.keyboardRGB2, bytes: lighting.bytes())))
    }

    /// Sets the keyboard's colour wherever it goes: the TUF firmware and every USB Aura keyboard (through its
    /// LampArray where it has one), as G-Helper's `ApplyAura` writes both; true when each place that has it took it.
    /// `power` is when the keyboard is lit, sent again when a Gradient takes a LampArray's keys.
    public static func setColour(_ lighting: LaptopLighting, on model: AsusModel, power: LaptopLightPower = .start) -> Bool {
        // G-Helper's ApplyAura sends nothing else on these models once Dynamic Lighting has the effect.
        if model.dynamicLightingOnly { return DynamicLightingWriter.set(lighting) }
        var taken = true
        // Gradient is never a TUF firmware mode: G-Helper's ApplyAura leaves the TUF keyboard as it was for it.
        if model.hasLighting && lighting.effect.firmwareRuns { taken = setLighting(lighting) && taken }
        if !model.auraKeyboards.isEmpty { taken = AuraKeyboard.setLighting(lighting, on: model.auraKeyboards, lampArray: model.auraLampArray,
                                                                                        power: power) && taken }
        return taken
    }

    /// Sets the keyboard light's level wherever it goes: the TUF firmware and every USB light device, as G-Helper's
    /// `DirectBrightness`; true when each place that has it took it.
    public static func setKeyboardLevel(_ level: LaptopKeyboard, on model: AsusModel) -> Bool {
        var taken = true
        if model.hasKeyboardLight { taken = setKeyboard(level) && taken }
        if !model.auraLightDevices.isEmpty { taken = AuraLightDevice.setLevel(level, on: model.auraLightDevices) && taken }
        return taken
    }

    /// Sets when the keyboard is lit wherever it goes: the TUF firmware and every USB Aura keyboard, as G-Helper's
    /// `ApplyPower`; true when each place that has it took it.
    public static func setLitStates(_ power: LaptopLightPower, on model: AsusModel) -> Bool {
        var taken = true
        if model.hasLightPower { taken = setLightPower(power) && taken }
        if !model.auraKeyboards.isEmpty { taken = AuraKeyboard.setLightPower(power, on: model.auraKeyboards) && taken }
        return taken
    }

    /// Sets when the keyboard is lit; true when the firmware answered yes. A firmware that answers 0 to the word with the
    /// keep bit gets it again without, as G-Helper does.
    public static func setLightPower(_ power: LaptopLightPower) -> Bool {
        let answer = call(AsusACPI.devs, AsusACPI.keyboardState, power.word())
        if answer != 0 { return AsusACPI.accepted(answer) }
        return AsusACPI.accepted(call(AsusACPI.devs, AsusACPI.keyboardState, power.word(save: false)))
    }

    /// Turns the screen's overdrive on or off; true when the firmware answered yes.
    public static func setOverdrive(_ on: Bool) -> Bool {
        AsusACPI.accepted(call(AsusACPI.devs, AsusACPI.screenOverdrive, on ? 1 : 0))
    }

    /// Whether GPU Eco is on now, from the firmware; nil when it cannot be read.
    public static func gpuEcoOn() -> Bool? { call(AsusACPI.dsts, AsusACPI.gpuEco).flatMap(AsusACPI.ecoOn) }

    /// The CPU and GPU fans' rpm from the embedded controller; nil for one the firmware does not report. Reading them
    /// does not wake the separate GPU, as asking NVIDIA's driver for its temperature would (T87).
    public static func fans() -> (cpu: Int?, gpu: Int?) {
        (call(AsusACPI.dsts, AsusACPI.cpuFan).flatMap(AsusACPI.fanRPM), call(AsusACPI.dsts, AsusACPI.gpuFan).flatMap(AsusACPI.fanRPM))
    }

    /// Whether a display hangs off the separate GPU now; nil when the firmware does not say.
    public static func externalDisplay() -> Bool? {
        call(AsusACPI.dsts, AsusACPI.gpuDisplayConnect).flatMap(AsusACPI.externalDisplay)
    }

    /// Turns GPU Eco on or off, then waits the half second G-Helper gives the firmware before the state is read back.
    /// Slow (the separate GPU powers down or up): call it off the window's thread.
    public static func setGPUEco(_ on: Bool) -> Bool {
        let taken = AsusACPI.accepted(call(AsusACPI.devs, AsusACPI.gpuEco, on ? 1 : 0))
        Sleep(500)
        return taken
    }

    /// Whether the separate GPU is busy (G-Helper's two readings a second apart), through nvidia-smi, the NVIDIA driver's
    /// own tool in System32; nil without it (another maker's GPU, no driver) or when it does not answer in 5 s. Run only
    /// before turning the GPU off, off the window's thread (about 1.2 s).
    public static func gpuBusy() -> Bool? {
        guard let windows = environmentValue("SystemRoot") else { return nil }
        func reading() -> Int? {
            guard case .success(let run) = InstalledApps.captured(windows + #"\System32\nvidia-smi.exe"#,  // not words: a path
                                                                  "--query-gpu=utilization.gpu --format=csv,noheader,nounits",  // not words: its switches
                                                                  tool: "nvidia-smi", seconds: 5),  // not words: a tool's name
                  run.code == 0 else { return nil }
            return LaptopGPU.utilization(nvidiaSMI: run.output)
        }
        let first = reading()
        guard first != nil else { return nil }
        Sleep(1000)
        return LaptopGPU.busy(first, reading())
    }

    /// Windows' power mode overlay. `PowerSetActiveOverlayScheme` is exported by powrprof.dll but in no SDK header, so it
    /// is looked up by name, as G-Helper's `PowerNative` imports it; true when Windows answered 0.
    public static func setOverlay(_ guid: String) -> Bool {
        typealias SetOverlay = @convention(c) (GUID) -> DWORD
        guard let library = withWide("powrprof.dll", { LoadLibraryW($0) }),  // not words: a system DLL's name
              let address = GetProcAddress(library, "PowerSetActiveOverlayScheme"),  // not words: its export
              let value = parse(guid) else { return false }
        return unsafeBitCast(address, to: SetOverlay.self)(value) == 0
    }

    static func parse(_ text: String) -> GUID? {
        var value = GUID()
        let ok = withWide("{" + text + "}") { CLSIDFromString($0, &value) } == S_OK
        return ok ? value : nil
    }

    /// The power source: true on mains power, false on battery, nil when Windows does not know (ACLineStatus 255).
    /// Battery Saver is `SystemStatusFlag` 1.
    public static func power() -> (pluggedIn: Bool?, batterySaver: Bool) {
        var status = SYSTEM_POWER_STATUS()
        guard GetSystemPowerStatus(&status) else { return (nil, false) }
        let pluggedIn: Bool? = switch status.ACLineStatus { case 1: true; case 0: false; default: nil }
        return (pluggedIn, status.SystemStatusFlag == 1)
    }

    /// Whether G-Helper runs now (it runs elevated, so only its name is readable): the page then says it may set the
    /// laptop back, as both write during the change-over (DECISIONS 2026-11-29). nil when Windows gave no process list.
    public static func gHelperRuns() -> Bool? {
        ProcessList.read().map { $0.contains { $0.name.lowercased() == "ghelper.exe" } }  // not words: G-Helper's file name
    }

    /// G-Helper's config file, read for the one-time take-over; nil when there is none.
    public static func gHelperConfig() -> Data? {
        guard let folder = environmentValue("APPDATA") else { return nil }
        return FileManager.default.contents(atPath: folder + "\\GHelper\\config.json")  // not words: G-Helper's file
    }
}
