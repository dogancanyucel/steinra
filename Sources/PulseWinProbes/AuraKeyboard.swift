// The ASUS USB HID Aura keyboard (Strix, Zephyrus, Flow...; T93), found and written as G-Helper's `USB/AsusHid.cs`
// does (seerge/g-helper, GPL-3.0, Copyright (c) Serge): an ASUS HID device of a keyboard product id that opens for
// reading and writing and has feature report 0x5D. It is probed once (`AuraProbe`: its layout and whether it is
// one-colour); the firmware's effects go as output reports, Gradient as feature reports in direct mode. The bytes:
// `AuraUSB` and `AuraZones` in PulseCore. On G-Helper's LampArray models a Gradient goes through the keyboard's HID
// LampArray reports instead (`AuraLampArray`, T93 part 3). The owner's TUF FX506HE has none (T92), so on his laptop
// `find()` is empty.
import Foundation
import PulseCore
import WinSDK

/// hid.dll's calls, taken by name as SetupAPI's are (WinSDK's Swift module does not carry hidsdi.h); their signatures
/// are the documented ones (BOOLEAN is one byte, NTSTATUS four).
struct HidAPI: @unchecked Sendable {
    typealias HidGuid = @convention(c) (UnsafeMutablePointer<GUID>?) -> Void
    typealias Attributes = @convention(c) (HANDLE?, UnsafeMutableRawPointer?) -> UInt8
    typealias Preparsed = @convention(c) (HANDLE?, UnsafeMutablePointer<UnsafeMutableRawPointer?>?) -> UInt8
    typealias FreePreparsed = @convention(c) (UnsafeMutableRawPointer?) -> UInt8
    typealias Caps = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Int32
    typealias ReportCaps = @convention(c) (Int32, UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt16>?, UnsafeMutableRawPointer?) -> Int32
    typealias Feature = @convention(c) (HANDLE?, UnsafeMutableRawPointer?, ULONG) -> UInt8
    let hidGuid: HidGuid
    let attributes: Attributes
    let preparsed: Preparsed
    let freePreparsed: FreePreparsed
    let caps: Caps
    let buttonCaps: ReportCaps
    let valueCaps: ReportCaps
    let getFeature: Feature
    let setFeature: Feature

    static let success: Int32 = 0x0011_0000  // HIDP_STATUS_SUCCESS
    static let feature: Int32 = 2  // HidP_Feature

    static let shared: HidAPI? = {
        guard let library = withWide("hid.dll", { LoadLibraryW($0) }),  // not words: a system DLL's name
              let a = GetProcAddress(library, "HidD_GetHidGuid"),
              let b = GetProcAddress(library, "HidD_GetAttributes"),
              let c = GetProcAddress(library, "HidD_GetPreparsedData"),
              let d = GetProcAddress(library, "HidD_FreePreparsedData"),
              let e = GetProcAddress(library, "HidP_GetCaps"),
              let f = GetProcAddress(library, "HidP_GetButtonCaps"),
              let g = GetProcAddress(library, "HidP_GetValueCaps"),
              let h = GetProcAddress(library, "HidD_GetFeature"),
              let i = GetProcAddress(library, "HidD_SetFeature") else { return nil }
        return HidAPI(hidGuid: unsafeBitCast(a, to: HidGuid.self), attributes: unsafeBitCast(b, to: Attributes.self),
                      preparsed: unsafeBitCast(c, to: Preparsed.self), freePreparsed: unsafeBitCast(d, to: FreePreparsed.self),
                      caps: unsafeBitCast(e, to: Caps.self), buttonCaps: unsafeBitCast(f, to: ReportCaps.self),
                      valueCaps: unsafeBitCast(g, to: ReportCaps.self), getFeature: unsafeBitCast(h, to: Feature.self),
                      setFeature: unsafeBitCast(i, to: Feature.self))
    }()
}

/// What `AuraKeyboard.find()` found: the Aura keyboards (colour, effects, lit states) and the devices G-Helper sets the
/// light's level through (feature report 0x5A).
public struct AuraDevices: Equatable, Sendable {
    public var keyboards: [AuraKeyboard] = []
    public var lightDevices: [AuraLightDevice] = []
    /// The keyboard's LampArray, on G-Helper's LampArray models only (T93 part 3).
    public var lampArray: AuraLampArrayDevice?
    public init(keyboards: [AuraKeyboard] = [], lightDevices: [AuraLightDevice] = [], lampArray: AuraLampArrayDevice? = nil) {
        self.keyboards = keyboards
        self.lightDevices = lightDevices
        self.lampArray = lampArray
    }
}

/// The ASUS keyboard interface that takes LampArray reports: its path, feature report length, report id base and lamp
/// count, read at `find()` (one feature read). Where each lamp sits is read once at start on a worker (`readLamps`, two
/// feature reports a lamp, as G-Helper does) and kept while Steinra runs.
public struct AuraLampArrayDevice: Equatable, Sendable {
    public var path: String
    public var featureLength: Int
    public var base: UInt8
    public var lampCount: Int
    public init(path: String, featureLength: Int, base: UInt8, lampCount: Int) {
        self.path = path
        self.featureLength = featureLength
        self.base = base
        self.lampCount = lampCount
    }

    /// Lamps already read, by device path. The start's worker writes them, or a Gradient that
    /// comes first; the other waits.
    final class Kept: @unchecked Sendable {
        let lock = NSLock()
        var lamps: [String: [AuraLamp]] = [:]
        /// What stands in for a keyboard that answered nothing, until a worker's next read.
        var unanswered: [String: [AuraLamp]] = [:]
    }
    static let kept = Kept()

    /// Whether the lamps' places are known, asked without waiting for a read under way.
    public var isRead: Bool {
        guard Self.kept.lock.try() else { return false }
        defer { Self.kept.lock.unlock() }
        return Self.kept.lamps[path] != nil
    }

    /// Reads and keeps the lamps' places, on a worker.
    public func readLamps() {
        guard let hid = HidAPI.shared, let handle = AuraKeyboard.open(path) else { return }
        defer { CloseHandle(handle) }
        _ = lamps(hid, handle, again: true)
    }

    /// Where each lamp sits, read once per device: a lamp whose answer is refused or short counts as G-Helper's
    /// unread lamp (X 0, light bar).
    /// - again: a worker's read, which asks a keyboard once more that answered nothing before; a write, on the window's thread, never does.
    func lamps(_ hid: HidAPI, _ handle: HANDLE, again: Bool = false) -> [AuraLamp] {
        Self.kept.lock.lock()
        defer { Self.kept.lock.unlock() }
        if let lamps = Self.kept.lamps[path] ?? (again ? nil : Self.kept.unanswered[path]) { return lamps }
        let readings: [(x: Int, key: Bool)?] = (0..<lampCount).map { lamp in
            guard AuraKeyboard.setFeature(hid, handle, AuraLampArray.lampRequest(lamp, base: base), length: featureLength),
                  let answer = AuraKeyboard.getFeature(hid, handle, AuraLampArray.lampAnswer(base: base), length: featureLength)
            else { return nil }
            return AuraLampArray.reading(answer: answer)
        }
        let lamps = AuraLampArray.lamps(readings)
        // A read not one lamp answered is a keyboard not ready yet: kept, every Gradient of the run was one colour (T223).
        if readings.contains(where: { $0 != nil }) { Self.kept.lamps[path] = lamps } else { Self.kept.unanswered[path] = lamps }
        return lamps
    }
}

/// One device the keyboard light's level goes to (G-Helper's `WriteInput`).
public struct AuraLightDevice: Equatable, Sendable {
    public var path: String
    public var featureLength: Int
    public init(path: String, featureLength: Int) {
        self.path = path
        self.featureLength = featureLength
    }

    /// Sets the level on every device as a feature report; true when at least one took it.
    public static func setLevel(_ level: LaptopKeyboard, on devices: [AuraLightDevice]) -> Bool {
        guard let hid = HidAPI.shared else { return false }
        var taken = false
        for device in devices {
            guard let handle = AuraKeyboard.open(device.path) else { continue }
            defer { CloseHandle(handle) }
            taken = AuraKeyboard.setFeature(hid, handle, AuraUSB.brightness(level), length: device.featureLength) || taken
        }
        return taken
    }
}

/// One matching keyboard: its device path, the lengths Windows wants for its output and feature reports, and what its
/// probe and the laptop's model say about it.
public struct AuraKeyboard: Equatable, Sendable {
    public var path: String
    public var outputLength: Int
    public var featureLength: Int
    public var kind: AuraKeyboardKind

    public init(path: String, outputLength: Int, featureLength: Int = 0, kind: AuraKeyboardKind = AuraKeyboardKind(backlight: nil)) {
        self.path = path
        self.outputLength = outputLength
        self.featureLength = featureLength
        self.kind = kind
    }

    static func open(_ path: String) -> HANDLE? {
        let handle = withWide(path) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil,
                        DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        return handle
    }

    /// The keyboards and light-level devices present now; empty on a laptop without them (the owner's) or when hid.dll
    /// or the device list cannot be read, since the page then only leaves the USB rows out. Each ASUS device of a
    /// keyboard or rear-light id is opened once to read its descriptor's caps (and a keyboard probed); other makers'
    /// devices are not opened.
    /// - asking: whether a keyboard is sent the question its colours are told by; a copy that only looks sends his devices nothing (T223, E5).
    public static func find(asking: Bool = true) -> AuraDevices {
        guard let hid = HidAPI.shared, let setup = SetupAPI.shared else { return AuraDevices() }
        var kind = GUID()
        hid.hidGuid(&kind)
        guard let paths = setup.interfacePaths(&kind) else { return AuraDevices() }
        let model = MachineFacts.model() ?? ""
        let lampModel = AuraLampArray.isLampModel(model)
        var lampCandidates: [(path: String, featureLength: Int, base: UInt8)] = []
        var found = AuraDevices()
        for path in paths {
            // The vendor and product are in the path ("...hid#vid_0b05&pid_1866..."), read before anything is opened.
            guard let pathIDs = AuraUSB.ids(devicePath: path), AuraUSB.isLightDevice(vendor: pathIDs.vendor, product: pathIDs.product),
                  let handle = open(path) else { continue }
            defer { CloseHandle(handle) }
            var attributes = [UInt8](repeating: 0, count: 12)  // HIDD_ATTRIBUTES: Size, VendorID, ProductID, VersionNumber
            attributes.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(12), as: UInt32.self) }
            guard attributes.withUnsafeMutableBytes({ hid.attributes(handle, $0.baseAddress) }) != 0 else { continue }
            let vendor = UInt16(attributes[4]) | UInt16(attributes[5]) << 8
            let product = UInt16(attributes[6]) | UInt16(attributes[7]) << 8
            guard AuraUSB.isLightDevice(vendor: vendor, product: product) else { continue }
            var data: UnsafeMutableRawPointer?
            guard hid.preparsed(handle, &data) != 0, let data else { continue }
            defer { _ = hid.freePreparsed(data) }
            var raw = [UInt8](repeating: 0, count: AuraUSB.Caps.size)
            guard raw.withUnsafeMutableBytes({ hid.caps(data, $0.baseAddress) }) == HidAPI.success,
                  let caps = AuraUSB.Caps(raw: raw), caps.featureLength > 0 else { continue }
            let reportIDs = featureReportIDs(hid, data, buttons: caps.featureButtonCaps, values: caps.featureValueCaps)
            if reportIDs.contains(AuraUSB.inputReportID) {
                found.lightDevices.append(AuraLightDevice(path: path, featureLength: caps.featureLength))
            }
            if AuraUSB.isKeyboard(vendor: vendor, product: product), AuraUSB.hasAuraReport(featureReportIDs: reportIDs) {
                let answer = asking ? probe(hid, handle, outputLength: caps.outputLength, featureLength: caps.featureLength) : nil
                found.keyboards.append(AuraKeyboard(path: path, outputLength: caps.outputLength, featureLength: caps.featureLength,
                                                    kind: AuraKeyboardKind(probe: answer, model: model)))
            }
            if lampModel, AuraUSB.isKeyboard(vendor: vendor, product: product), let base = AuraLampArray.base(featureReportIDs: reportIDs) {
                lampCandidates.append((path, caps.featureLength, base))
            }
        }
        found.lampArray = lampArray(hid, lampCandidates)
        return found
    }

    /// G-Helper's `FindDevice` and lamp count: the first keyboard with base 0x00, else the first with 0x40; nil when
    /// its count is not 1-512 (G-Helper's "not available") or cannot be read.
    static func lampArray(_ hid: HidAPI, _ candidates: [(path: String, featureLength: Int, base: UInt8)]) -> AuraLampArrayDevice? {
        guard let index = AuraLampArray.pick(bases: candidates.map(\.base)), let handle = open(candidates[index].path) else { return nil }
        let pick = candidates[index]
        defer { CloseHandle(handle) }
        guard let answer = getFeature(hid, handle, AuraLampArray.attributesRequest(base: pick.base), length: pick.featureLength),
              let count = AuraLampArray.lampCount(attributes: answer) else { return nil }
        return AuraLampArrayDevice(path: pick.path, featureLength: pick.featureLength, base: pick.base, lampCount: count)
    }

    static func featureReportIDs(_ hid: HidAPI, _ data: UnsafeMutableRawPointer, buttons: Int, values: Int) -> [UInt8] {
        func ids(_ count: Int, _ call: HidAPI.ReportCaps) -> [UInt8] {
            guard count > 0 else { return [] }
            var raw = [UInt8](repeating: 0, count: count * AuraUSB.capsEntrySize)
            var length = UInt16(count)
            guard raw.withUnsafeMutableBytes({ call(HidAPI.feature, $0.baseAddress, &length, data) }) == HidAPI.success else { return [] }
            return AuraUSB.reportIDs(caps: raw, count: Int(length))
        }
        return ids(buttons, hid.buttonCaps) + ids(values, hid.valueCaps)
    }

    /// G-Helper's `AuraProbe`: the primers and the query as output reports, then the answer read as feature report
    /// 0x5D; nil when a write is refused or the answer is not one (`AuraProbeAnswer`).
    static func probe(_ hid: HidAPI, _ handle: HANDLE, outputLength: Int, featureLength: Int) -> AuraProbeAnswer? {
        for message in AuraUSB.probeWrites {
            guard write(handle, message, length: outputLength) else { return nil }
        }
        var answer = [UInt8](repeating: 0, count: featureLength)
        answer[0] = AuraUSB.reportID
        guard answer.withUnsafeMutableBytes({ hid.getFeature(handle, $0.baseAddress, ULONG(featureLength)) }) != 0 else { return nil }
        return AuraProbeAnswer(response: answer)
    }

    /// One output report, padded to the device's length; true when Windows took all of it.
    static func write(_ handle: HANDLE, _ message: [UInt8], length: Int) -> Bool {
        guard var report = AuraUSB.padded(message, length: length) else { return false }
        var written: DWORD = 0
        return WriteFile(handle, &report, DWORD(report.count), &written, nil) && Int(written) == report.count
    }

    /// One feature report, padded to the device's length; true when Windows took it.
    static func setFeature(_ hid: HidAPI, _ handle: HANDLE, _ message: [UInt8], length: Int) -> Bool {
        guard var report = AuraUSB.padded(message, length: length) else { return false }
        let length = ULONG(report.count)
        return report.withUnsafeMutableBytes { hid.setFeature(handle, $0.baseAddress, length) } != 0
    }

    /// One feature report read: the request's first bytes (its report id) padded to the device's length; the answer,
    /// or nil when Windows refused it.
    static func getFeature(_ hid: HidAPI, _ handle: HANDLE, _ request: [UInt8], length: Int) -> [UInt8]? {
        guard var report = AuraUSB.padded(request, length: length) else { return nil }
        let length = ULONG(report.count)
        guard report.withUnsafeMutableBytes({ hid.getFeature(handle, $0.baseAddress, length) }) != 0 else { return nil }
        return report
    }

    /// Sends when the keyboard is lit (G-Helper's `AuraPowerMessage`) to every keyboard; true when one took it.
    public static func setLightPower(_ power: LaptopLightPower, on keyboards: [AuraKeyboard]) -> Bool {
        var taken = false
        for keyboard in keyboards {
            guard let handle = open(keyboard.path) else { continue }
            defer { CloseHandle(handle) }
            taken = write(handle, AuraUSB.powerMessage(power), length: keyboard.outputLength) || taken
        }
        return taken
    }

    /// Sends the lighting to every keyboard; true when it went to at least one of them whole. The firmware's effects
    /// are G-Helper's three output reports (green and blue 0 on a one-colour keyboard). Gradient is G-Helper's
    /// `ApplyGradient`: the zones written twice in direct mode, the first time after the switch to it and a 50 ms wait,
    /// 1 ms between reports (about 80 ms in all, on the window's thread); a keyboard without zones gets the first colour
    /// as Static instead. With a LampArray (`lampArray`), a Gradient goes lamp by lamp through it after the keys are
    /// taken from the firmware, and every firmware effect is preceded by handing them back (G-Helper's `SetMode`), the
    /// lit states (`power`) going again after the take as G-Helper's `Control` sends them. The keyboard answers
    /// nothing, so "went" is Windows taking the reports.
    public static func setLighting(_ lighting: LaptopLighting, on keyboards: [AuraKeyboard], lampArray: AuraLampArrayDevice? = nil,
                                   power: LaptopLightPower = .start) -> Bool {
        let gradient = lighting.effect == .gradient && keyboards.contains { $0.kind.hasZones }
        if let lampArray, let hid = HidAPI.shared {
            if gradient { return setLamps(lighting, keyboards: keyboards, lampArray: lampArray, power: power, hid) }
            handBack(lampArray, keyboards: keyboards, hid)
        }
        var taken = false
        for keyboard in keyboards {
            guard let handle = open(keyboard.path) else { continue }
            defer { CloseHandle(handle) }
            if lighting.effect == .gradient, keyboard.kind.hasZones, let hid = HidAPI.shared {
                let zones = AuraZones.gradient(colour: lighting.colour, colour2: lighting.colour2)
                var all = true
                for initial in [true, false] {
                    let reports = AuraZones.directReports(zones, kind: keyboard.kind, initial: initial)
                    for (index, report) in reports.enumerated() {
                        guard setFeature(hid, handle, report, length: keyboard.featureLength) else { all = false; break }
                        Sleep(initial && index == 0 ? 50 : 1)
                    }
                    if !all { break }
                }
                taken = taken || all
                continue
            }
            var sent = lighting
            if !sent.effect.firmwareRuns { sent.effect = .staticColour }
            let messages = AuraUSB.messages(sent, white: keyboard.kind.white)
            taken = messages.allSatisfy { write(handle, $0, length: keyboard.outputLength) } || taken
        }
        return taken
    }

    /// The Aura report of a take or hand-back goes to the first Aura keyboard, as G-Helper's one `SetFeatureAura`
    /// stream; true when it took it.
    static func setAuraFeature(_ message: [UInt8], keyboards: [AuraKeyboard], _ hid: HidAPI) -> Bool {
        guard let keyboard = keyboards.first, let handle = open(keyboard.path) else { return false }
        defer { CloseHandle(handle) }
        return setFeature(hid, handle, message, length: keyboard.featureLength)
    }

    /// G-Helper's `Reset`: LampArray's autonomous mode on, then the Aura hand-back report. Its answers are not counted:
    /// the firmware effect sent after it is what the pick is judged by, as G-Helper logs and goes on.
    static func handBack(_ lampArray: AuraLampArrayDevice, keyboards: [AuraKeyboard], _ hid: HidAPI) {
        if let handle = open(lampArray.path) {
            _ = setFeature(hid, handle, AuraLampArray.handBackLamps(base: lampArray.base), length: lampArray.featureLength)
            CloseHandle(handle)
        }
        _ = setAuraFeature(AuraLampArray.handBackAura, keyboards: keyboards, hid)
    }

    /// A Gradient through the LampArray: the take (Aura report, autonomous mode on and off, the lit states), then
    /// every lamp's colour in multi-update reports, sent twice as G-Helper's two `ApplyDirect` calls do; true when
    /// the LampArray took every report.
    static func setLamps(_ lighting: LaptopLighting, keyboards: [AuraKeyboard], lampArray: AuraLampArrayDevice,
                         power: LaptopLightPower, _ hid: HidAPI) -> Bool {
        guard let handle = open(lampArray.path) else { return false }
        defer { CloseHandle(handle) }
        _ = setAuraFeature(AuraLampArray.takeAura, keyboards: keyboards, hid)
        for report in AuraLampArray.takeLamps(base: lampArray.base) {
            guard setFeature(hid, handle, report, length: lampArray.featureLength) else { return false }
        }
        _ = setLightPower(power, on: keyboards)
        let zones = AuraZones.gradient(colour: lighting.colour, colour2: lighting.colour2, lampArray: true)
        let reports = AuraLampArray.multiReports(AuraLampArray.colours(zones: zones, lamps: lampArray.lamps(hid, handle)),
                                                 base: lampArray.base)
        for _ in 0..<2 {
            for report in reports {
                guard setFeature(hid, handle, report, length: lampArray.featureLength) else { return false }
            }
        }
        return true
    }
}
