// The screen's visual mode on ASUS laptops (T82 part 4d), as G-Helper's `app/Display/VisualControl.cs` sets it
// (seerge/g-helper, GPL-3.0, Copyright (c) Serge; PLAN.md "T82 4d"): ASUS's own `AsusSplendid.exe`, beside the
// ATKWMIACPIIO driver, run with a command number and up to three numbers. Gaming laptops (GameVisual) and the
// Vivobook / Zenbook / ProArt line have different command lists. Measured on the owner's TUF FX506HE 2026-11-29: the tool
// answers each mode in 220-730 ms.
import Foundation

/// The modes G-Helper offers; `offered(vivo:eReading:)` gives each laptop line its own list in G-Helper's order.
public enum LaptopVisualMode: String, CaseIterable, Sendable {
    case standard = "default", racing, scenery, rts, fps, cinema, vivid, manual, eyecare, eReading = "e-reading", disabled

    /// G-Helper's `GetVisualModes`: the Vivobook line has Default, Vivid, Manual, Eyecare and E-Reading; gaming laptops
    /// the ten GameVisual modes. E-Reading only where ASUS's grey colour profile is installed (G-Helper installs it as
    /// administrator otherwise; Steinra asks for no administrator rights).
    public static func offered(vivo: Bool, eReading: Bool) -> [LaptopVisualMode] {
        let all: [LaptopVisualMode] = vivo ? [.standard, .vivid, .manual, .eyecare, .eReading]
            : [.standard, .racing, .scenery, .rts, .fps, .cinema, .vivid, .eyecare, .eReading, .disabled]
        return all.filter { $0 != .eReading || eReading }
    }

    /// G-Helper's `SplendidCommand` number.
    public func command(vivo: Bool) -> Int {
        switch self {
        case .standard: vivo ? 1 : 11
        case .vivid: vivo ? 2 : 13
        case .manual: 6
        case .eyecare: vivo ? 7 : 17
        case .eReading: 212
        case .racing: 21
        case .scenery: 22
        case .rts: 23
        case .fps: 24
        case .cinema: 25
        case .disabled: 18
        }
    }

    /// Whether the mode sends the colour temperature (`Splendid.visual`): not Disabled, the gaming Eyecare (its own
    /// level 4) nor the Vivobook Default and Vivid.
    public func usesTemperature(vivo: Bool) -> Bool { ![18, 17, 1, 2].contains(command(vivo: vivo)) }

    /// From G-Helper's stored `visual` number; nil for none of its modes.
    public init?(gHelper value: Int) {
        let modes: [Int: LaptopVisualMode] = [11: .standard, 1: .standard, 13: .vivid, 2: .vivid, 6: .manual, 17: .eyecare, 7: .eyecare,
                                              212: .eReading, 210: .eReading, 21: .racing, 22: .scenery, 23: .rts, 24: .fps,
                                              25: .cinema, 18: .disabled]
        guard let mode = modes[value] else { return nil }
        self = mode
    }
}

/// The screen's colour space (G-Helper's `SplendidGamut`), offered only where ASUS's colour profiles for it exist.
public enum LaptopGamut: String, CaseIterable, Sendable {
    case native, sRGB = "srgb", dciP3 = "dci-p3", displayP3 = "display-p3"

    public func value(vivo: Bool) -> Int {
        switch self {
        case .native: vivo ? 0 : 50
        case .sRGB: vivo ? 1 : 51
        case .dciP3: vivo ? 3 : 53
        case .displayP3: vivo ? 4 : 54
        }
    }

    public init?(gHelper value: Int) {
        let gamuts: [Int: LaptopGamut] = [0: .native, 50: .native, 1: .sRGB, 51: .sRGB, 3: .dciP3, 53: .dciP3, 4: .displayP3, 54: .displayP3]
        guard let gamut = gamuts[value] else { return nil }
        self = gamut
    }

    /// G-Helper's `GetGamutModes`: nothing without a colour profile in ASUS's folder; else Native and each space a
    /// profile's name contains, in G-Helper's order. The row is shown only with more than one.
    public static func offered(profileNames names: [String]) -> [LaptopGamut] {
        let profiles = names.filter { $0.lowercased().hasSuffix(".icm") }
        guard !profiles.isEmpty else { return [] }
        let found: [(LaptopGamut, String)] = [(.sRGB, "sRGB"), (.dciP3, "DCIP3"), (.displayP3, "DisplayP3")]
        return [.native] + found.filter { gamut in profiles.contains { $0.contains(gamut.1) } }.map(\.0)
    }
}

/// The mode, the colour temperature (G-Helper's 0-100, seven steps) and the gamut, nil until one is picked.
public struct LaptopVisual: Equatable, Sendable {
    public var mode: LaptopVisualMode
    public var temperature: Int
    public var gamut: LaptopGamut?

    /// G-Helper's `GetTemperatures` steps, warmest to coolest, and its default.
    public static let temperatures = [0, 15, 30, 50, 70, 85, 100]
    public static let neutral = 50
    public static let start = LaptopVisual(mode: .standard, temperature: neutral)

    public init(mode: LaptopVisualMode, temperature: Int, gamut: LaptopGamut? = nil) {
        self.mode = mode
        self.temperature = min(100, max(0, temperature))
        self.gamut = gamut
    }

    /// Stored as "mode temperature [gamut]".
    public var stored: String { ([mode.rawValue, String(temperature)] + (gamut.map { [$0.rawValue] } ?? [])).joined(separator: " ") }

    public init?(stored: String) {
        let parts = stored.split(separator: " ").map(String.init)
        guard parts.count >= 2, let mode = LaptopVisualMode(rawValue: parts[0]), let temperature = Int(parts[1]) else { return nil }
        self.init(mode: mode, temperature: temperature, gamut: parts.count > 2 ? LaptopGamut(rawValue: parts[2]) : nil)
    }

    /// G-Helper's `visual`, `color_temp` (50 when missing) and `gamut`; nil without a `visual` it knows.
    public init?(gHelperVisual visual: Int?, colourTemperature: Int?, gamut: Int?) {
        guard let mode = visual.flatMap(LaptopVisualMode.init(gHelper:)) else { return nil }
        self.init(mode: mode, temperature: colourTemperature ?? Self.neutral, gamut: gamut.flatMap(LaptopGamut.init(gHelper:)))
    }
}

/// ASUS's Splendid tool: the command lines G-Helper's `SetVisual`, `SetGamut` and `RunSplendid` send, and how it reads
/// the tool's answer.
public enum Splendid {
    /// G-Helper's `IsVivoZenPro` and `IsDUO` model checks, anywhere in the model name, ignoring case.
    static let vivoModels = ["Vivobook", "Zenbook", "ProArt", "EXPERTBOOK", " V16", "ASUSLaptop"]
    static let duoModels = ["Duo", "GX550", "GX551", "GX650", "UX840", "UX482"]
    public static func isVivo(_ model: String) -> Bool { vivoModels.contains { model.range(of: $0, options: .caseInsensitive) != nil } }
    public static func isDuo(_ model: String) -> Bool { duoModels.contains { model.range(of: $0, options: .caseInsensitive) != nil } }

    /// The tool's file name, beside the driver; the colour profiles' folders (under ProgramData) and the grey profile
    /// E-Reading needs.
    public static let exe = "AsusSplendid.exe"
    public static let gameVisualFolder = #"ASUS\GameVisual"#
    public static let vivoFolder = #"ASUS\ASUS System Control Interface\ASUSOptimization\Splendid"#  // not words: a folder name
    public static let greyProfile = "Asus_Monochrome.icm"

    /// G-Helper joins the command and three numbers with spaces, a missing number as nothing ("18 2  ").
    static func line(_ command: Int, _ p1: Int?, _ p2: Int?, _ p3: Int?) -> String {
        [String(command), p1.map(String.init) ?? "", p2.map(String.init) ?? "", p3.map(String.init) ?? ""].joined(separator: " ")
    }

    /// The init command G-Helper sends once when the tool answers that it needs it.
    public static let initLine = line(10, nil, nil, nil)

    /// What `SetVisual` sends for a mode: its command with G-Helper's numbers (Disabled: 2 first; Eyecare: 4; the
    /// Vivobook Default and Vivid: none; the Vivobook Eyecare: its level from the temperature; E-Reading: contrast 2 and
    /// the temperature; every other mode the temperature), and the command number used (E-Reading on a Vivobook Duo is
    /// its own).
    public static func visual(_ v: LaptopVisual, vivo: Bool, duo: Bool) -> (command: Int, p1: Int, p2: Int?, p3: Int?) {
        let t = v.temperature
        var command = v.mode.command(vivo: vivo)
        var p1 = 0, p2: Int? = nil, p3: Int? = nil
        switch command {
        case 18: p1 = 2
        case 17: p2 = 4
        case 1, 2: p2 = nil
        case 7: p2 = abs(t - 50) * 3 / 50 + (t < 50 ? 1 : 0)
        case 212:
            if duo && vivo { command = 210 }
            p2 = 2; p3 = t
        default: p2 = t
        }
        return (command, p1, p2, p3)
    }

    /// The Duo laptops' second screen gets the same command first under its own number (G-Helper's `GetDuoCommand`);
    /// nil elsewhere or for a command without one.
    public static func duoCommand(_ command: Int, duo: Bool) -> Int? {
        guard duo else { return nil }
        switch command {
        case 1, 2, 6, 7: return command + 100
        case 9: return 109
        case 19: return 319
        case 200: return 201
        case 210: return 211
        case 212: return 213
        case 11, 13, 17, 18, 21, 22, 23, 24, 25: return command + 300
        default: return nil
        }
    }

    /// Every line one `RunSplendid` sends, in order: the Duo screen's first, then the command.
    public static func lines(_ command: Int, _ p1: Int?, _ p2: Int?, _ p3: Int?, duo: Bool) -> [String] {
        (duoCommand(command, duo: duo).map { [line($0, p1, p2, p3)] } ?? []) + [line(command, p1, p2, p3)]
    }

    /// The gamut command (200) with the gamut's number.
    public static func gamut(_ gamut: LaptopGamut, vivo: Bool) -> (command: Int, p1: Int, p2: Int?, p3: Int?) { (200, 0, gamut.value(vivo: vivo), nil) }

    /// G-Helper's reading of the tool's answer (its output with line ends made spaces).
    public enum Answer: Equatable, Sendable {
        /// Taken.
        case done
        /// The tool wants its init command first: "file not exist", or nothing at all on a gaming laptop.
        case needsInit
        /// Refused ("return code: -1"): G-Helper puts Default back.
        case refused
        /// ASUS's visual switch is off ("Visual is disabled"): G-Helper turns it on, then treats it as `needsInit`.
        case switchedOff
    }

    public static func answer(_ output: String, vivo: Bool) -> Answer {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("file not exist") || (text.isEmpty && !vivo) { return .needsInit }  // not words: the tool's own output
        if text.contains("return code: -1") { return .refused }  // not words: the tool's own output
        if text.contains("Visual is disabled") { return .switchedOff }  // not words: the tool's own output
        return .done
    }

    /// At Steinra's start G-Helper writes nothing for Default at the neutral temperature (the screen's own state), nor
    /// Disabled on an Intel laptop.
    public static func skipsAtStart(_ v: LaptopVisual, amd: Bool) -> Bool {
        (v.mode == .standard && v.temperature == LaptopVisual.neutral) || (v.mode == .disabled && !amd)
    }
}
