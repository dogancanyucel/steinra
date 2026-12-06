// ASUS's USB HID Aura keyboards (Strix, Zephyrus, Flow and other non-TUF models), as G-Helper drives them (T93;
// G-Helper's `app/USB/AsusHid.cs` and `app/Aura.cs`, seerge/g-helper, GPL-3.0, Copyright (c) Serge; PLAN.md "T93").
// The owner's TUF FX506HE has no such device (T92), so these bytes are proved against G-Helper's source by tests and
// seen on the keys only on a laptop that has one.
import Foundation

public enum AuraUSB {
    public static let vendor: UInt16 = 0x0B05
    /// The report the keyboard's Aura collection takes (G-Helper's `AURA_ID`).
    public static let reportID: UInt8 = 0x5D
    /// G-Helper's `MAIN_AURA_PIDS`: the laptop keyboards' product ids (the rear light's 0x18C6 is left out).
    public static let keyboardProducts: Set<UInt16> = [
        0x1A30, 0x1854, 0x1869, 0x1866, 0x19B6, 0x1822, 0x1837, 0x184A, 0x183D, 0x8502, 0x1807, 0x17E0, 0x1ABE, 0x1B4C,
        0x1B6E, 0x1B2C, 0x8854, 0x1CE7, 0x1CE6, 0x1BF2, 0x1BF3, 0x1CD7, 0x1CD8, 0x4B42,
    ]

    /// The report G-Helper's `WriteInput` sets the keyboard light's level through (its `INPUT_ID`).
    public static let inputReportID: UInt8 = 0x5A
    /// G-Helper's `REAR_LIGHT_PIDS`: with the keyboards, every ASUS id its `WriteInput` writes the level to.
    public static let rearLightProducts: Set<UInt16> = [0x18C6]

    /// Whether a HID device is one G-Helper writes the light level to (a keyboard or the rear light, with feature
    /// report 0x5A in its descriptor).
    public static func isLightDevice(vendor: UInt16, product: UInt16) -> Bool {
        vendor == Self.vendor && (keyboardProducts.contains(product) || rearLightProducts.contains(product))
    }

    /// G-Helper's `DirectBrightness` on a USB keyboard: [0x5A, 0xBA, 0xC5, 0xC4, level 0-3] as a feature report.
    public static func brightness(_ level: LaptopKeyboard) -> [UInt8] { [inputReportID, 0xBA, 0xC5, 0xC4, UInt8(level.level)] }

    /// G-Helper's `AuraPowerMessage`: when the keyboard, its logo, light bar, lid and rear light are lit, as an output
    /// report. The keyboard's bits are the chosen states (awake always lit, as on TUF); the logo, light bar, lid and
    /// rear light stay lit in every state, G-Helper's own default (its `keyboard_*_logo/bar/lid` keys unset).
    public static func powerMessage(_ power: LaptopLightPower) -> [UInt8] {
        let logo: UInt8 = 0b0101_0101  // boot, awake, sleep, shutdown: bits 0, 2, 4, 6
        let keyboard: UInt8 = (power.boot ? 1 << 1 : 0) | 1 << 3 | (power.sleep ? 1 << 5 : 0) | (power.shutdown ? 1 << 7 : 0)
        return [reportID, 0xBD, 0x01, logo | keyboard, 0x1F, 0xFF, 0xFF, 0xFF]
    }

    /// Whether a HID device is one of these keyboards; G-Helper also asks for a feature report 0x5D in its descriptor
    /// (`hasAuraReport`) and that it opens.
    public static func isKeyboard(vendor: UInt16, product: UInt16) -> Bool {
        vendor == Self.vendor && keyboardProducts.contains(product)
    }

    /// The vendor and product ids in a HID device path ("\\?\hid#vid_0b05&pid_1866&mi_02&col01#..."), so only an ASUS
    /// keyboard is ever opened; nil for a path without both.
    public static func ids(devicePath: String) -> (vendor: UInt16, product: UInt16)? {
        let lower = devicePath.lowercased()
        func hex(after tag: String) -> UInt16? {
            guard let range = lower.range(of: tag) else { return nil }
            let digits = lower[range.upperBound...].prefix(4)
            return digits.count == 4 ? UInt16(digits, radix: 16) : nil
        }
        guard let vendor = hex(after: "vid_"), let product = hex(after: "pid_") else { return nil }
        return (vendor, product)
    }

    /// Whether the report ids of a device's feature reports hold Aura's.
    public static func hasAuraReport(featureReportIDs: [UInt8]) -> Bool { featureReportIDs.contains(reportID) }

    /// The three messages G-Helper's `ApplyAura` sends, in order: the lighting (`AuraMessage`, 17 bytes: id, 0xB3,
    /// zone 0 = all, effect, colour, speed, direction 0, random flag, second colour), then set (0xB5) and apply (0xB4).
    /// The random flag is 0xFF when the first colour is black, 1 for Breathing (its two colours), else 0. A white-only
    /// keyboard (`white`, G-Helper's `isWhite`) gets 0 for green and blue, red carrying the brightness.
    public static func messages(_ lighting: LaptopLighting, white: Bool = false) -> [[UInt8]] {
        let c = lighting.colour, c2 = lighting.colour2
        let black = c == 0
        let random: UInt8 = black ? 0xFF : (lighting.effect == .breathe ? 0x01 : 0x00)
        func gb(_ colour: UInt32) -> [UInt8] { white ? [0, 0] : [UInt8(colour >> 8 & 0xFF), UInt8(colour & 0xFF)] }
        let aura: [UInt8] = [reportID, 0xB3, 0x00, lighting.effect.acpiValue, UInt8(c >> 16 & 0xFF)] + gb(c)
            + [lighting.speed.acpiValue, 0x00, random, UInt8(c2 >> 16 & 0xFF)] + gb(c2) + [0, 0, 0, 0]
        return [aura, [reportID, 0xB5, 0, 0, 0], [reportID, 0xB4]]
    }

    /// What G-Helper's `AuraProbe` writes, in order, as output reports before it reads the answer as a feature report
    /// 0x5D: two primers ([id, 0xB9] and "ASUS Tech.Inc."), then the query.
    public static let probeQuery: [UInt8] = [reportID, 0x05, 0x20, 0x31, 0x00, 0x20]
    public static let probeWrites: [[UInt8]] = [[reportID, 0xB9], [reportID] + Array("ASUS Tech.Inc.".utf8), probeQuery]  // not words: the keyboard's primer bytes

    /// A message zero-padded to the device's whole report length, as Windows' WriteFile (output) and HidD_SetFeature
    /// (feature) take it (HidSharp pads the same way under G-Helper's `stream.Write` and `SetFeatureAura`); nil when the
    /// device has no such report or the message is longer than it.
    public static func padded(_ message: [UInt8], length: Int) -> [UInt8]? {
        guard length > 0, message.count <= length else { return nil }
        return message + [UInt8](repeating: 0, count: length - message.count)
    }

    /// The parts of HIDP_CAPS (64 bytes: five USHORTs, 17 reserved, ten counts) the match needs.
    public struct Caps: Equatable, Sendable {
        public var outputLength: Int
        public var featureLength: Int
        public var featureButtonCaps: Int
        public var featureValueCaps: Int

        public static let size = 64

        public init?(raw: [UInt8]) {
            guard raw.count >= Self.size else { return nil }
            func word(_ at: Int) -> Int { Int(raw[at]) | Int(raw[at + 1]) << 8 }
            outputLength = word(6)
            featureLength = word(8)
            featureButtonCaps = word(58)
            featureValueCaps = word(60)
        }
    }

    /// HIDP_BUTTON_CAPS and HIDP_VALUE_CAPS are each 72 bytes, the report id the byte after the usage page.
    public static let capsEntrySize = 72

    /// The report ids in an array of `count` button or value caps.
    public static func reportIDs(caps raw: [UInt8], count: Int) -> [UInt8] {
        (0..<count).compactMap { index in
            let at = index * capsEntrySize + 2
            return at < raw.count ? raw[at] : nil
        }
    }
}

/// How the keyboard's lighting is laid out (G-Helper's `AuraBacklightType`, from the probe's type byte).
public enum AuraBacklight: Sendable, Equatable {
    case singleZone, multiZone, perKey
}

/// The probe's answer, as G-Helper's `DetectBacklightType` reads it: nil unless it echoes the query's first four
/// bytes and is at least 18 long, or when its type byte is none of G-Helper's (its "Unknown": nothing detected).
public struct AuraProbeAnswer: Equatable, Sendable {
    public var backlight: AuraBacklight
    /// FEAT2_ONE_ZONE_RED_EFFECT on a keyboard with a type byte: one-colour (red channel only), G-Helper's `isWhite`.
    public var oneZoneRed: Bool
    public var feat1: UInt8

    public init?(response r: [UInt8]) {
        guard r.count >= 18, Array(r.prefix(4)) == Array(AuraUSB.probeQuery.prefix(4)) else { return nil }
        let type = r[9]
        switch type {
        case 0x02: backlight = .multiZone
        case 0x03: backlight = .perKey
        case 0x00, 0x04: backlight = .singleZone
        default: return nil
        }
        oneZoneRed = type != 0x00 && r[14] & 0x10 != 0
        feat1 = r[13]
    }
}

/// Everything about one keyboard the writes depend on: the probe's answer and the laptop's model name (G-Helper's
/// model checks on WMI's Win32_ComputerSystem.Model, read here as the BIOS's SystemProductName: the same string).
public struct AuraKeyboardKind: Equatable, Sendable {
    /// nil when the probe was not answered: only the firmware's own effects are sent then, never zones.
    public var backlight: AuraBacklight?
    public var white: Bool
    public var oldStrix: Bool
    public var rearStrip: Bool
    public var numpad: Bool
    public var flipped: Bool

    /// G-Helper's `IsWhite` model list (with `IsARCNM` and `NoAura`); its own `no_rgb` setting is not read.
    static let whiteModels = ["GA401", "FX517Z", "FX516P", "X13", "FA617N", "FA617X", "GZ301VIC", "GA502IU", "HN7306",
                              "H760", "H740", "M6500X"]

    public init(probe: AuraProbeAnswer?, model: String) {
        func has(_ part: String) -> Bool { model.range(of: part, options: .caseInsensitive) != nil }
        backlight = probe?.backlight
        // NoAura's "GA401I but not GA401IHR" needs no case of its own: IsWhite already names every GA401.
        white = Self.whiteModels.contains(where: has) || probe?.oneZoneRed == true
        let strixModel = has("Strix") || has("Scar") || has("G703G")
        // G-Helper's `IsOldStrix`: a Strix whose probe names no regions is taken to have the logo and the light bar.
        oldStrix = probe.map { $0.feat1 == 0 } == true && strixModel
        rearStrip = !oldStrix && (probe?.feat1 ?? 0) & 0x80 != 0
        numpad = has("G713R")
        flipped = has("G513")
    }

    public init(backlight: AuraBacklight?, white: Bool = false, oldStrix: Bool = false, rearStrip: Bool = false,
                numpad: Bool = false, flipped: Bool = false) {
        self.backlight = backlight
        self.white = white
        self.oldStrix = oldStrix
        self.rearStrip = rearStrip
        self.numpad = numpad
        self.flipped = flipped
    }

    /// Multi-zone or per-key: G-Helper's `isStrix`, the keyboards it offers Gradient on.
    public var hasZones: Bool { backlight == .multiZone || backlight == .perKey }
}
