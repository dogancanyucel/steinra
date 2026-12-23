import Foundation

/// G-Helper's job on an ASUS laptop (T82; owner 2026-11-29, DECISIONS "T51 G-Helper's job"): the performance mode and
/// the battery charge limit, written through ASUS's own ACPI driver (`\\.\ATKACPI`) as G-Helper does. The IDs and
/// values come from G-Helper's `app/AsusACPI.cs` and `app/Mode/Modes.cs` (seerge/g-helper, GPL-3.0, Copyright (c)
/// Serge); each was measured on the owner's laptop (PLAN.md "T51 G-Helper's job - G-Helper's source"). Pure rules here,
/// tested; the driver calls are `Sources/PulseWinProbes/AsusLaptop.swift`.
public enum LaptopMode: String, CaseIterable, Sendable {
    /// G-Helper's order on its Mode row: quiet first, games last.
    case silent, balanced, turbo

    /// The value the firmware takes on the `PerformanceMode` device; VivoBooks have their own device with Turbo and
    /// Silent swapped (G-Helper's `vivoMode`).
    public func acpiValue(vivoBook: Bool) -> UInt32 {
        switch self {
        case .balanced: 0
        case .turbo: vivoBook ? 2 : 1
        case .silent: vivoBook ? 1 : 2
        }
    }

    /// Windows' power mode overlay G-Helper sets with each mode (Settings -> Power mode: best power efficiency,
    /// balanced, best performance), so Windows' own scheduling follows the fans.
    public var overlay: String {
        switch self {
        case .balanced: "00000000-0000-0000-0000-000000000000"
        case .turbo: "ded574b5-45a0-4f42-8737-46345c09c238"
        case .silent: "961cc777-2547-4f9d-8174-7d86181b8a7a"
        }
    }

    /// G-Helper's stored number for a mode (`performance_<1 = AC, 0 = battery>` in its config): 0 Balanced, 1 Turbo,
    /// 2 Silent; nil for its custom modes (3 and up), which Steinra does not have.
    public init?(gHelper value: Int) {
        switch value {
        case 0: self = .balanced
        case 1: self = .turbo
        case 2: self = .silent
        default: return nil
        }
    }
}

/// The ASUS ACPI driver's wire format: `DeviceIoControl` 0x0022240C with [method][length][arguments], each 32-bit little
/// endian; the answer's first 32 bits are the result.
public enum AsusACPI {
    public static let devicePath = "\\\\.\\ATKACPI"  // not words: the driver's device name
    public static let controlCode: UInt32 = 0x0022_240C
    /// DSTS reads a device's status, DEVS writes a value to it.
    public static let dsts: UInt32 = 0x5354_5344, devs: UInt32 = 0x5356_4544

    public static let performanceMode: UInt32 = 0x0012_0075
    public static let vivoBookMode: UInt32 = 0x0011_0019
    public static let batteryLimit: UInt32 = 0x0012_0057
    /// GPU Eco (1 = the separate GPU off, 0 = on) and which displays hang off the separate GPU. VivoBook / Zenbook Pro
    /// IDs (0x00090120) are G-Helper's by a setting, not by detection, and answered "absent" here: not used.
    public static let gpuEco: UInt32 = 0x0009_0020
    public static let gpuDisplayConnect: UInt32 = 0x0009_0030
    /// The fans' speeds in hundreds of rpm (G-Helper's `CPU_Fan`, `GPU_Fan`); measured 0x0001002F under a build,
    /// 0x00010017 idle (PLAN.md "T51 G-Helper's job").
    public static let cpuFan: UInt32 = 0x0011_0013, gpuFan: UInt32 = 0x0011_0014
    /// The screen's overdrive (faster pixel changes, less smear at a high rate) and whether the panel has it: G-Helper
    /// writes overdrive only when the support device's value is 1. Measured on the owner's laptop: overdrive 0x00010001,
    /// support 0x00010000 (value 0: no overdrive to write).
    public static let screenOverdrive: UInt32 = 0x0005_0019, screenOverdriveSupport: UInt32 = 0x0005_0020

    /// The keyboard light's level on TUF laptops (G-Helper's `TUF_KB_BRIGHTNESS`): written as 0x80 | level, read back as
    /// the level (measured: 0x81 -> DSTS 0x00050001, 0x83 -> 0x00050003, each answered 1).
    public static let keyboardLight: UInt32 = 0x0005_0021

    /// The TUF keyboard's RGB lighting (G-Helper's `TUF_KB`, and `TUF_KB2` where the first answers no): six bytes
    /// [0xB4, effect, red, green, blue, speed]. Measured: static white to 0x00100056 answered 1; DSTS says nothing of
    /// the state (0x00010000), so the shown choice is Steinra's own.
    public static let keyboardRGB: UInt32 = 0x0010_0056, keyboardRGB2: UInt32 = 0x0010_005A

    /// When the TUF keyboard is lit - at startup, awake, asleep, shut down (G-Helper's `TUF_KB_STATE`). Measured on the
    /// owner's laptop: DSTS 0x00010000 (present, no state read back).
    public static let keyboardState: UInt32 = 0x0010_0057

    /// The bytes for a write of `bytes` to `device` (G-Helper's `DeviceSet(id, byte[])`): [method][4 + n][device][bytes].
    public static func request(method: UInt32, device: UInt32, bytes: [UInt8]) -> [UInt8] {
        [method, UInt32(4 + bytes.count), device].flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } } + bytes
    }

    /// Whether the panel takes overdrive writes, from the support device's status (G-Helper's `IsOverdriveSupported`).
    public static func overdriveSupported(_ status: UInt32) -> Bool { value(status) == 1 }

    /// A fan's rpm from its status: the value x 100, 0 when it stands; nil when absent or past G-Helper's ceiling of 100
    /// (10,000 rpm, a misread rather than a fan).
    public static func fanRPM(_ status: UInt32) -> Int? {
        value(status).flatMap { $0 <= 100 ? Int($0) * 100 : nil }
    }

    /// A present device's value: the low 16 bits (G-Helper's `DeviceGet` minus 0x10000); nil when absent.
    public static func value(_ status: UInt32) -> UInt32? { isPresent(status) ? status & 0xFFFF : nil }

    /// Whether GPU Eco is on; nil when the laptop has no GPU Eco.
    public static func ecoOn(_ status: UInt32) -> Bool? { value(status).map { $0 == 1 } }

    /// Whether a display is plugged into a port the separate GPU drives (G-Helper's `IsExternalDisplayConnected`:
    /// bits 4-7 say which ports exist, bits 0-3 which are in use); nil when the firmware does not say. Measured
    /// 0x00010040 with none plugged in.
    public static func externalDisplay(_ status: UInt32) -> Bool? {
        value(status).map { (($0 >> 4) & $0 & 0xF) > 0 }
    }

    /// The bytes handed to the driver for a read (`value` 0) or a write.
    public static func request(method: UInt32, device: UInt32, value: UInt32 = 0) -> [UInt8] {
        [method, 8, device, value].flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }
    }

    /// The answer's result word; nil when the driver answered fewer than four bytes.
    public static func result(_ answer: [UInt8]) -> UInt32? {
        guard answer.count >= 4 else { return nil }
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(answer[$1]) << (8 * $1) }
    }

    /// Whether a DSTS answer says the device exists: bit 16 is the firmware's "present" flag. 0, an error (1) and
    /// G-Helper's -1/-2 failures all lack it (measured: PerformanceMode 0x00010003, BatteryLimit 0x00090000 present;
    /// GPUMux 0 and the fan curves' error 1 absent).
    public static func isPresent(_ status: UInt32) -> Bool {
        status & 0x0001_0000 != 0 && status & 0x8000_0000 == 0
    }

    /// A DEVS answer of 1 is the firmware's yes (G-Helper's test, and what both writes measured answered).
    public static func accepted(_ answer: UInt32?) -> Bool { answer == 1 }
}

/// GPU mode, G-Helper's row: Eco turns the separate GPU off, Standard keeps it on, Optimized is Eco on battery and
/// Standard on mains power. Ultimate (the MUX switch, a restart) is left out: the owner's laptop has no MUX (measured).
public enum LaptopGPU: String, CaseIterable, Sendable {
    case eco, standard, optimized

    /// G-Helper's config: `gpu_auto` 1 is Optimized, else `gpu_mode` 0 Eco, 1 Standard (2 Ultimate: none here).
    public init?(gHelperMode mode: Int?, auto: Int?) {
        if auto == 1 { self = .optimized; return }
        switch mode {
        case 0: self = .eco
        case 1: self = .standard
        default: return nil
        }
    }

    /// Whether this choice wants GPU Eco on; nil for Optimized while Windows does not know the power source.
    public func wantsEco(pluggedIn: Bool?) -> Bool? {
        switch self {
        case .eco: true
        case .standard: false
        case .optimized: pluggedIn.map { !$0 }
        }
    }

    /// The utilization nvidia-smi prints for `--query-gpu=utilization.gpu --format=csv,noheader,nounits` (its first
    /// GPU's line); nil for anything else (no NVIDIA driver, an error text).
    public static func utilization(nvidiaSMI output: String) -> Int? {
        output.split(whereSeparator: \.isNewline).first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// G-Helper's `IsUsedGPU`: busy when two readings a second apart are both over 10 %. nil when either is unknown,
    /// never "free".
    public static func busy(_ first: Int?, _ second: Int?) -> Bool? {
        guard let first, let second else { return nil }
        return first > 10 && second > 10
    }

    /// Whether a switch Steinra starts by itself (start, the charger, game mode's end) may go without the question: only
    /// for Optimized, whose whole point that is. An Eco the owner picked asks before the GPU goes off under his programs
    /// (T202, G6-2: an Eco picked during game mode, or one whose question he cancelled, was switched unasked later).
    public static func goesUnasked(automatic: Bool, choice: LaptopGPU?) -> Bool { automatic && choice == .optimized }

    /// The pick kept after the owner cancelled the question to turn the GPU off: the one before it, else what the
    /// firmware shows - never the Eco he said no to, which a later automatic switch would carry out unasked (T202, G6-2).
    public static func afterCancel(choice: LaptopGPU?, before: LaptopGPU?, ecoNow: Bool?) -> LaptopGPU? {
        guard choice == .eco else { return choice }
        return before.flatMap { $0 == .eco ? nil : $0 } ?? (ecoNow == true ? .eco : .standard)
    }

    /// His pick while it is on its way to the firmware: what a No puts back. It ends with that pick. Kept past it, a No to the Eco that game
    /// mode's end asks for brought back an Optimized he had left long before, which then turned the GPU off unasked (T223).
    public struct Pick: Sendable, Equatable {
        private var before: LaptopGPU?, waited = false, pending = false
        public init() {}

        /// - waiting: Optimized was waiting for the GPU to come free. Over a pick that game mode still holds back, the first one's stand: Eco
        ///   pressed twice there, then No, made Standard of his Optimized.
        public mutating func picked(over choice: LaptopGPU?, waiting: Bool) {
            guard !pending else { return }
            (before, waited, pending) = (choice, waiting, true)
        }
        /// Carried out, refused by the firmware, or nothing to switch; not while game mode holds it back.
        public mutating func ended() { self = Pick() }
        /// He said No. - waits: an Optimized put back goes on waiting if it was: forgotten, the GPU stayed on for the rest of the battery run. One
        /// that was not waiting does not begin to: a minute later it turned off, unasked, the GPU he had just said No for (T223).
        public mutating func refused(choice: LaptopGPU?, ecoNow: Bool?, pluggedIn: Bool?) -> (choice: LaptopGPU?, waits: Bool) {
            defer { ended() }
            let kept = LaptopGPU.afterCancel(choice: choice, before: before, ecoNow: ecoNow)
            return (kept, waited && choice == .eco && kept == .optimized && ecoNow != true && kept?.wantsEco(pluggedIn: pluggedIn) == true)
        }
    }

    /// Turning the separate GPU off asks first when a program may lose work on it or a display would go dark; an unknown
    /// use asks too. Optimized's own switch on unplugging never asks: it waits (`waitsForEco`).
    public static func asksFirst(busy: Bool?, externalDisplay: Bool?) -> Bool {
        busy != false || externalDisplay == true
    }

    /// Optimized going to Eco by itself waits while the separate GPU is busy or drives a display, and tries again a
    /// minute later; an unknown use does not hold it (G-Helper's reading is 0 without NVIDIA's driver).
    public static func waitsForEco(busy: Bool?, externalDisplay: Bool?) -> Bool {
        busy == true || externalDisplay == true
    }

    /// A switch aimed at Eco `target` has ended (written, refused, cancelled or left waiting) and the choice now wants
    /// `wanted` (`wantsEco` for the power source in force). One switch runs at a time and an ask made meanwhile is
    /// dropped, so the charger going in or out during the check, the question or the firmware's write is followed here:
    /// the want when it differs from the target; nil when they agree or the want is unknown, so a refused write or a
    /// cancelled question is not repeated.
    public static func next(target: Bool, wanted: Bool?) -> Bool? {
        guard let wanted, wanted != target else { return nil }
        return wanted
    }
}

/// The screen's refresh rate, G-Helper's row (`app/Display/ScreenControl.cs`): 60 Hz saves battery, the internal screen's
/// highest rate is the smoothest, Auto is the highest on mains power and 60 Hz on battery. Overdrive goes with it, on at
/// the highest rate and off at 60 Hz, only where the firmware has it (`AsusACPI.overdriveSupported`).
public enum LaptopScreen: String, CaseIterable, Sendable {
    /// G-Helper's order on its Screen row: the battery saver first, Auto last, as the GPU row.
    case low, high, auto

    public static let lowRate = 60

    /// G-Helper's `screen_auto` 1 is Auto; a fixed rate is not taken over, since Windows keeps it across restarts and
    /// G-Helper's `frequency` only mirrors the rate in force.
    public init?(gHelperAuto: Int?) {
        guard gHelperAuto == 1 else { return nil }
        self = .auto
    }

    /// The highest of the rates the internal screen offers at its current size, when the row has a choice to give: 60 Hz
    /// among them and something faster (G-Helper hides the row on a 60 Hz panel). Measured on the owner's laptop: 24, 30,
    /// 48, 60, 75, 100, 120, 144 at 1920 x 1080.
    public static func highRate(offered rates: [Int]) -> Int? {
        guard rates.contains(lowRate), let top = rates.max(), top > lowRate else { return nil }
        return top
    }

    /// The rate this choice wants; nil for Auto while Windows does not know the power source.
    public func rate(pluggedIn: Bool?, highRate: Int) -> Int? {
        switch self {
        case .low: Self.lowRate
        case .high: highRate
        case .auto: pluggedIn.map { $0 ? highRate : Self.lowRate }
        }
    }

    /// Overdrive with the rate (G-Helper's `SetScreen` pairs): on at the highest rate, off at 60 Hz.
    public func overdrive(pluggedIn: Bool?) -> Bool? {
        switch self {
        case .low: false
        case .high: true
        case .auto: pluggedIn
        }
    }

    /// The pill shown as chosen: Auto while it is the choice, else the rate the screen runs at now; none at a rate set
    /// elsewhere (Windows' Settings: 120 Hz), never a guess.
    public static func shown(choice: LaptopScreen?, rate: Int?, highRate: Int) -> LaptopScreen? {
        if choice == .auto { return .auto }
        if rate == lowRate { return .low }
        return rate == highRate ? .high : nil
    }
}

/// The keyboard light's four levels, G-Helper's (`InputDispatcher.SetBacklight`, max 3): off, low, medium, high.
public enum LaptopKeyboard: String, CaseIterable, Sendable {
    case off, low, medium, high

    public var level: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public init?(level: Int) {
        guard Self.allCases.indices.contains(level) else { return nil }
        self = Self.allCases[level]
    }

    /// The value written to the firmware: the level with bit 7 set (G-Helper's `TUFKeyboardBrightness`).
    public var acpiValue: UInt32 { 0x80 | UInt32(level) }

    /// The level from the firmware's status; nil when absent or past high.
    public init?(status: UInt32) {
        guard let value = AsusACPI.value(status) else { return nil }
        self.init(level: Int(value & 0x7F))
    }
}

/// The keyboard's lighting effects: the four the firmware runs itself (G-Helper's `AuraMode` values, sent as the mode
/// byte) and Gradient (G-Helper's 24, T93 part 2), which Steinra lays across a Strix keyboard's zones itself in direct
/// mode, so its value is never sent as a mode byte. G-Helper's own timed effects (heat map, audio, battery) are left out.
public enum LaptopEffect: String, CaseIterable, Sendable {
    case staticColour = "static", breathe, cycle, strobe, gradient

    /// G-Helper's `AuraMode` value: the firmware's mode byte for every effect but Gradient (`firmwareRuns`).
    public var acpiValue: UInt8 {
        switch self {
        case .staticColour: 0
        case .breathe: 1
        case .cycle: 2
        case .strobe: 10
        case .gradient: 24
        }
    }

    public init?(gHelper value: Int) {
        guard let match = Self.allCases.first(where: { Int($0.acpiValue) == value }) else { return nil }
        self = match
    }

    /// Whether the keyboard's firmware runs the effect from its mode byte; Gradient is written zone by zone instead.
    public var firmwareRuns: Bool { self != .gradient }

    /// The effects a keyboard offers: Gradient only on one with zones (G-Helper's `isStrixKb`).
    public static func offered(zones: Bool) -> [LaptopEffect] { zones ? allCases : allCases.filter(\.firmwareRuns) }

    /// Colour cycle picks its own colours; Static and Gradient do not move, so they have no speed.
    public var usesColour: Bool { self != .cycle }
    public var usesSpeed: Bool { self != .staticColour && self != .gradient }
    /// Breathing moves between two colours on a USB Aura keyboard and Gradient spreads them across its zones
    /// (G-Helper's `HasSecondColor`).
    public var usesColour2: Bool { self == .breathe || self == .gradient }
}

/// The lighting's speed: G-Helper's Slow / Normal / Fast (`aura_speed` 0 / 1 / 2) as the firmware's bytes.
public enum LaptopSpeed: String, CaseIterable, Sendable {
    case slow, normal, fast

    public var acpiValue: UInt8 {
        switch self {
        case .slow: 0xE1
        case .normal: 0xEB
        case .fast: 0xF5
        }
    }
}

/// The swatches the page offers, red to white, as 0xRRGGBB; a colour taken from G-Helper may be none of them.
public enum LaptopColours {
    public static let swatches: [UInt32] = [0xFF0000, 0xFF6A00, 0xFFD000, 0x00FF00, 0x00FFFF, 0x0000FF, 0x8000FF, 0xFFFFFF]
}

/// The keyboard's RGB lighting as one choice: the effect, its colour (0xRRGGBB), its speed and the second colour
/// Breathing moves to on a USB Aura keyboard (T93; G-Helper's `HasSecondColor`: never on TUF's ACPI keyboards, which
/// take one colour, so there it is kept but not sent).
public struct LaptopLighting: Equatable, Sendable {
    public var effect: LaptopEffect
    public var colour: UInt32
    public var speed: LaptopSpeed
    public var colour2: UInt32

    /// What a first pick starts from: G-Helper's own start (white, static, normal; its missing `aura_color2` reads
    /// white too).
    public static let start = LaptopLighting(effect: .staticColour, colour: 0xFFFFFF, speed: .normal)

    public init(effect: LaptopEffect, colour: UInt32, speed: LaptopSpeed, colour2: UInt32 = 0xFFFFFF) {
        self.effect = effect
        self.colour = colour & 0xFF_FFFF
        self.speed = speed
        self.colour2 = colour2 & 0xFF_FFFF
    }

    /// The six bytes for the firmware; `first` false gives G-Helper's second-device opening byte 0xB3.
    public func bytes(first: Bool = true) -> [UInt8] {
        [first ? 0xB4 : 0xB3, effect.acpiValue, UInt8(colour >> 16 & 0xFF), UInt8(colour >> 8 & 0xFF), UInt8(colour & 0xFF), speed.acpiValue]
    }

    /// Stored as "effect rrggbb speed rrggbb"; a choice stored before T93, without the second colour, reads it white.
    public var stored: String {
        effect.rawValue + " " + String(format: "%06x", colour) + " " + speed.rawValue + " " + String(format: "%06x", colour2)
    }

    public init?(stored text: String) {
        let parts = text.split(separator: " ").map(String.init)
        func rgb(_ part: String) -> UInt32? { part.count == 6 ? UInt32(part, radix: 16) : nil }
        guard parts.count == 3 || parts.count == 4, let effect = LaptopEffect(rawValue: parts[0]),
              let colour = rgb(parts[1]), let speed = LaptopSpeed(rawValue: parts[2]) else { return nil }
        let colour2: UInt32? = parts.count == 4 ? rgb(parts[3]) : 0xFFFFFF
        guard let colour2 else { return nil }
        self.init(effect: effect, colour: colour, speed: speed, colour2: colour2)
    }

    /// G-Helper's `aura_mode`, `aura_color` / `aura_color2` (signed ARGB numbers, -1 = white) and `aura_speed`, read as
    /// G-Helper reads them: a missing mode or speed is its Static and Normal, a missing colour its white, so the lighting
    /// taken over is what G-Helper put on the keyboard. None of the four keys, or one of G-Helper's own effects (heat
    /// map, audio...), takes nothing over.
    public init?(gHelperMode mode: Int?, colour: Int?, speed: Int?, colour2: Int? = nil) {
        if mode == nil && colour == nil && speed == nil && colour2 == nil { return nil }
        let effect: LaptopEffect
        if let mode {
            guard let known = LaptopEffect(gHelper: mode) else { return nil }
            effect = known
        } else {
            effect = .staticColour
        }
        let pace = speed.flatMap { LaptopSpeed.allCases.indices.contains($0) ? LaptopSpeed.allCases[$0] : nil } ?? .normal
        self.init(effect: effect, colour: UInt32(truncatingIfNeeded: colour ?? -1), speed: pace,
                  colour2: UInt32(truncatingIfNeeded: colour2 ?? -1))
    }
}

/// Whether the TUF keyboard is lit at startup, while asleep and while shut down (T82 part 4c; G-Helper's
/// `TUFKeyboardPower`). While Windows runs it is always lit, at the keyboard light row's level, so awake is written on.
public struct LaptopLightPower: Equatable, Sendable {
    public var boot: Bool
    public var sleep: Bool
    public var shutdown: Bool

    /// What a first pick starts from: G-Helper's own, every state lit (its `IsNotFalse` keys).
    public static let start = LaptopLightPower(boot: true, sleep: true, shutdown: true)

    public init(boot: Bool, sleep: Bool, shutdown: Bool) {
        self.boot = boot
        self.sleep = sleep
        self.shutdown = shutdown
    }

    /// G-Helper's word: 0xBD, boot 0x03 << 16, awake 0x0C << 16, sleep 0x30 << 16, shutdown 0xC0 << 16, and 0x01 << 8
    /// asking the firmware to keep it; a firmware that answers 0 gets it again without the keep bit (`save` false).
    public func word(save: Bool = true) -> UInt32 {
        var word: UInt32 = 0xBD | 0x0C << 16
        if boot { word |= 0x03 << 16 }
        if sleep { word |= 0x30 << 16 }
        if shutdown { word |= 0xC0 << 16 }
        if save { word |= 0x01 << 8 }
        return word
    }

    /// Stored as three digits, boot, sleep, shutdown: "101".
    public var stored: String { [boot, sleep, shutdown].map { $0 ? "1" : "0" }.joined() }

    public init?(stored text: String) {
        let digits = Array(text)
        guard digits.count == 3, digits.allSatisfy({ $0 == "0" || $0 == "1" }) else { return nil }
        self.init(boot: digits[0] == "1", sleep: digits[1] == "1", shutdown: digits[2] == "1")
    }

    /// G-Helper's `keyboard_boot` / `keyboard_sleep` / `keyboard_shutdown`, each lit unless 0 (its `IsNotFalse`). None
    /// of the three in the file takes nothing over: Steinra then writes nothing, and the firmware keeps what it has.
    public init?(gHelperBoot boot: Int?, sleep: Int?, shutdown: Int?) {
        if boot == nil && sleep == nil && shutdown == nil { return nil }
        self.init(boot: boot != 0, sleep: sleep != 0, shutdown: shutdown != 0)
    }
}

/// The charge limit's range and steps: G-Helper takes 40-100 % and writes nothing outside it; Steinra's buttons move it
/// 5 points at a time.
public enum LaptopChargeLimit {
    public static let range = 40...100
    public static let step = 5

    public static func isValid(_ percent: Int) -> Bool { range.contains(percent) }

    /// One step up or down from `percent`, kept in the range; an off-step value (G-Helper's slider allows 81) lands
    /// on the next step in that direction.
    public static func stepped(_ percent: Int, up: Bool) -> Int {
        let base = up ? (percent / step + 1) * step : ((percent + step - 1) / step - 1) * step
        return min(max(base, range.lowerBound), range.upperBound)
    }
}

/// What Steinra keeps for the laptop: a mode for mains power, one for battery (as G-Helper keeps them), the charge
/// limit, the GPU mode, the screen's refresh rate, visual mode and flicker-free dimming (one for each power source), a keyboard light level for each power source, the keyboard's lighting and when it is lit. nil = never chosen: Steinra writes nothing for that part, so it never resets a laptop to a default nobody
/// picked.
public struct LaptopChoices: Equatable, Sendable {
    public var modeOnPower: LaptopMode?
    public var modeOnBattery: LaptopMode?
    public var chargeLimit: Int?
    public var gpu: LaptopGPU?
    public var screen: LaptopScreen?
    public var keyboardOnPower: LaptopKeyboard?
    public var keyboardOnBattery: LaptopKeyboard?
    public var lighting: LaptopLighting?
    public var lightPower: LaptopLightPower?
    /// Written at Steinra's start and on a pick only, never at a charger change (not `plan`): the tool takes a fraction
    /// of a second and the screen's colours flicker while it works.
    public var visual: LaptopVisual?
    /// The flicker-free dimming percent for each power source (OLED laptops only), written at start, on a charger change
    /// and after sleep, as G-Helper does with its "save dimming" setting.
    public var dimmingOnPower: Int?
    public var dimmingOnBattery: Int?

    public init(modeOnPower: LaptopMode? = nil, modeOnBattery: LaptopMode? = nil, chargeLimit: Int? = nil, gpu: LaptopGPU? = nil,
                screen: LaptopScreen? = nil, keyboardOnPower: LaptopKeyboard? = nil, keyboardOnBattery: LaptopKeyboard? = nil,
                lighting: LaptopLighting? = nil, lightPower: LaptopLightPower? = nil, visual: LaptopVisual? = nil,
                dimmingOnPower: Int? = nil, dimmingOnBattery: Int? = nil) {
        self.modeOnPower = modeOnPower
        self.modeOnBattery = modeOnBattery
        self.chargeLimit = chargeLimit.flatMap { LaptopChargeLimit.isValid($0) ? $0 : nil }
        self.gpu = gpu
        self.screen = screen
        self.keyboardOnPower = keyboardOnPower
        self.keyboardOnBattery = keyboardOnBattery
        self.lighting = lighting
        self.lightPower = lightPower
        self.visual = visual
        self.dimmingOnPower = dimmingOnPower.flatMap { LaptopDimming.isValid($0) ? $0 : nil }
        self.dimmingOnBattery = dimmingOnBattery.flatMap { LaptopDimming.isValid($0) ? $0 : nil }
    }

    public var isEmpty: Bool { self == LaptopChoices() }

    /// Each part never chosen in Steinra taken from `other` (G-Helper's): a part added in a later Steinra is taken over at
    /// its first start too, though the parts before it were chosen long ago (part 2's GPU mode was not, 2026-11-29).
    public func filled(from other: LaptopChoices) -> LaptopChoices {
        LaptopChoices(modeOnPower: modeOnPower ?? other.modeOnPower, modeOnBattery: modeOnBattery ?? other.modeOnBattery,
                      chargeLimit: chargeLimit ?? other.chargeLimit, gpu: gpu ?? other.gpu, screen: screen ?? other.screen,
                      keyboardOnPower: keyboardOnPower ?? other.keyboardOnPower,
                      keyboardOnBattery: keyboardOnBattery ?? other.keyboardOnBattery, lighting: lighting ?? other.lighting,
                      lightPower: lightPower ?? other.lightPower, visual: visual ?? other.visual,
                      dimmingOnPower: dimmingOnPower ?? other.dimmingOnPower, dimmingOnBattery: dimmingOnBattery ?? other.dimmingOnBattery)
    }

    public func mode(pluggedIn: Bool) -> LaptopMode? { pluggedIn ? modeOnPower : modeOnBattery }

    public mutating func setMode(_ mode: LaptopMode, pluggedIn: Bool) {
        if pluggedIn { modeOnPower = mode } else { modeOnBattery = mode }
    }

    public func dimming(pluggedIn: Bool) -> Int? { pluggedIn ? dimmingOnPower : dimmingOnBattery }

    public mutating func setDimming(_ percent: Int, pluggedIn: Bool) {
        if pluggedIn { dimmingOnPower = percent } else { dimmingOnBattery = percent }
    }

    public func keyboard(pluggedIn: Bool) -> LaptopKeyboard? { pluggedIn ? keyboardOnPower : keyboardOnBattery }

    public mutating func setKeyboard(_ level: LaptopKeyboard, pluggedIn: Bool) {
        if pluggedIn { keyboardOnPower = level } else { keyboardOnBattery = level }
    }

    /// The settings keys and their stored text, the mode by name and the limit as a number.
    public static let modeOnPowerKey = "laptop-mode-power", modeOnBatteryKey = "laptop-mode-battery"
    public static let chargeLimitKey = "laptop-charge-limit", gpuKey = "laptop-gpu", screenKey = "laptop-screen"
    public static let keyboardOnPowerKey = "laptop-keyboard-power", keyboardOnBatteryKey = "laptop-keyboard-battery"
    public static let lightingKey = "laptop-keyboard-lighting", lightPowerKey = "laptop-keyboard-states"
    public static let visualKey = "laptop-visual"
    public static let dimmingOnPowerKey = "laptop-dimming-power", dimmingOnBatteryKey = "laptop-dimming-battery"

    public init(stored read: (String) -> String?) {
        self.init(modeOnPower: read(Self.modeOnPowerKey).flatMap(LaptopMode.init(rawValue:)),
                  modeOnBattery: read(Self.modeOnBatteryKey).flatMap(LaptopMode.init(rawValue:)),
                  chargeLimit: read(Self.chargeLimitKey).flatMap { Int($0) },
                  gpu: read(Self.gpuKey).flatMap(LaptopGPU.init(rawValue:)),
                  screen: read(Self.screenKey).flatMap(LaptopScreen.init(rawValue:)),
                  keyboardOnPower: read(Self.keyboardOnPowerKey).flatMap(LaptopKeyboard.init(rawValue:)),
                  keyboardOnBattery: read(Self.keyboardOnBatteryKey).flatMap(LaptopKeyboard.init(rawValue:)),
                  lighting: read(Self.lightingKey).flatMap(LaptopLighting.init(stored:)),
                  lightPower: read(Self.lightPowerKey).flatMap(LaptopLightPower.init(stored:)),
                  visual: read(Self.visualKey).flatMap(LaptopVisual.init(stored:)),
                  dimmingOnPower: read(Self.dimmingOnPowerKey).flatMap { Int($0) },
                  dimmingOnBattery: read(Self.dimmingOnBatteryKey).flatMap { Int($0) })
    }

    /// Every chosen part as (key, text); a part never chosen writes nothing.
    public var stored: [(String, String)] {
        var out: [(String, String)] = []
        if let modeOnPower { out.append((Self.modeOnPowerKey, modeOnPower.rawValue)) }
        if let modeOnBattery { out.append((Self.modeOnBatteryKey, modeOnBattery.rawValue)) }
        if let chargeLimit { out.append((Self.chargeLimitKey, String(chargeLimit))) }
        if let gpu { out.append((Self.gpuKey, gpu.rawValue)) }
        if let screen { out.append((Self.screenKey, screen.rawValue)) }
        if let keyboardOnPower { out.append((Self.keyboardOnPowerKey, keyboardOnPower.rawValue)) }
        if let keyboardOnBattery { out.append((Self.keyboardOnBatteryKey, keyboardOnBattery.rawValue)) }
        if let lighting { out.append((Self.lightingKey, lighting.stored)) }
        if let lightPower { out.append((Self.lightPowerKey, lightPower.stored)) }
        if let visual { out.append((Self.visualKey, visual.stored)) }
        if let dimmingOnPower { out.append((Self.dimmingOnPowerKey, String(dimmingOnPower))) }
        if let dimmingOnBattery { out.append((Self.dimmingOnBatteryKey, String(dimmingOnBattery))) }
        return out
    }

    /// The owner's G-Helper choices from its `%APPDATA%\GHelper\config.json`, each taken over for a part Steinra never
    /// chose (`filled(from:)`; DECISIONS 2026-11-29: Steinra takes over, keeping his choices): `performance_1` on mains
    /// power, `performance_0` on battery, `charge_limit`, `gpu_mode` / `gpu_auto`, `screen_auto`, `keyboard_brightness` (mains power) and
    /// `keyboard_brightness_ac` (battery: G-Helper's name says the opposite, its `GetBacklight` reads it on battery),
    /// `aura_mode` / `aura_color` / `aura_color2` / `aura_speed`, `keyboard_boot` / `keyboard_sleep` / `keyboard_shutdown`,
    /// `visual` / `color_temp` / `gamut`, `brightness` (mains power, and battery too unless `save_dimming` keeps
    /// `brightness_battery` apart: G-Helper reads `brightness` on battery then). A file that is missing,
    /// unreadable or not G-Helper's gives empty choices, never a guessed default.
    public init(gHelperConfig data: Data?) {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            self.init()
            return
        }
        func number(_ key: String) -> Int? { (object[key] as? NSNumber).map(\.intValue) }
        self.init(modeOnPower: number("performance_1").flatMap(LaptopMode.init(gHelper:)),
                  modeOnBattery: number("performance_0").flatMap(LaptopMode.init(gHelper:)),
                  chargeLimit: number("charge_limit"),
                  gpu: LaptopGPU(gHelperMode: number("gpu_mode"), auto: number("gpu_auto")),
                  screen: LaptopScreen(gHelperAuto: number("screen_auto")),
                  keyboardOnPower: number("keyboard_brightness").flatMap(LaptopKeyboard.init(level:)),
                  keyboardOnBattery: number("keyboard_brightness_ac").flatMap(LaptopKeyboard.init(level:)),
                  lighting: LaptopLighting(gHelperMode: number("aura_mode"), colour: number("aura_color"), speed: number("aura_speed"),
                                           colour2: number("aura_color2")),
                  lightPower: LaptopLightPower(gHelperBoot: number("keyboard_boot"), sleep: number("keyboard_sleep"),
                                               shutdown: number("keyboard_shutdown")),
                  visual: LaptopVisual(gHelperVisual: number("visual"), colourTemperature: number("color_temp"), gamut: number("gamut")),
                  dimmingOnPower: number("brightness"),
                  dimmingOnBattery: number("save_dimming") == 1 ? number("brightness_battery") : number("brightness"))
    }

    /// What to write now. `pluggedIn` nil (Windows does not know the power source) writes no mode, since either pick
    /// could be the wrong one; under Battery Saver the mode goes to the firmware but Windows' overlay is left alone, as
    /// G-Helper does (Battery Saver owns it then).
    /// GPU Eco is planned only for Optimized: Eco and Standard stay as the firmware keeps them across restarts, so
    /// writing them again at each start would only switch the separate GPU off and on for nothing. The refresh rate
    /// likewise only for Auto: Windows keeps a fixed rate itself. `highRate` nil (no internal screen in use: the lid shut
    /// on a desk display) plans no rate.
    public func plan(pluggedIn: Bool?, batterySaver: Bool, highRate: Int? = nil) -> LaptopPlan {
        let mode = pluggedIn.flatMap { mode(pluggedIn: $0) }
        let auto = screen == .auto ? highRate : nil
        return LaptopPlan(mode: mode, overlay: batterySaver ? nil : mode?.overlay, chargeLimit: chargeLimit,
                          gpuEco: gpu == .optimized ? LaptopGPU.optimized.wantsEco(pluggedIn: pluggedIn) : nil,
                          screenRate: auto.flatMap { LaptopScreen.auto.rate(pluggedIn: pluggedIn, highRate: $0) },
                          overdrive: auto == nil ? nil : LaptopScreen.auto.overdrive(pluggedIn: pluggedIn),
                          keyboard: pluggedIn.flatMap { keyboard(pluggedIn: $0) }, lighting: lighting, lightPower: lightPower,
                          dimming: pluggedIn.flatMap { dimming(pluggedIn: $0) })
    }
}

public struct LaptopPlan: Equatable, Sendable {
    public var mode: LaptopMode?
    public var overlay: String?
    public var chargeLimit: Int?
    public var gpuEco: Bool? = nil
    public var screenRate: Int? = nil
    public var overdrive: Bool? = nil
    public var keyboard: LaptopKeyboard? = nil
    public var lighting: LaptopLighting? = nil
    public var lightPower: LaptopLightPower? = nil
    public var dimming: Int? = nil
}
