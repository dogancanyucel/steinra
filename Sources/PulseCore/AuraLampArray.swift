// ASUS keyboards that also take HID LampArray reports (T93 part 3): the Strix and Zephyrus models G-Helper's
// `IsLampArray` names (G614, G615, G634, G635, G814, G815, G834, G835 and its Slash list), driven as its
// `USB/AsusLampArray.cs` drives them (seerge/g-helper, GPL-3.0, Copyright (c) Serge; PLAN.md "T93 part 3"). On such a
// keyboard a Gradient goes lamp by lamp through LampArray's multi-update report after Steinra takes the keys from the
// firmware; the firmware's own effects go as Aura reports after the keys are handed back. Every report here is a
// feature report.
import Foundation

public enum AuraLampArray {
    /// G-Helper's `IsLampArray`: its eight model families and `IsSlash` (with `IsSlashLong`), matched anywhere in the
    /// model name, ignoring case.
    static let models = ["G614", "G615", "G634", "G635", "G814", "G815", "G834", "G835",
                         "GA403", "GU605", "GA605", "GA405", "GU405", "GU606", "GX651"]

    public static func isLampModel(_ model: String) -> Bool {
        models.contains { model.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// The report id bases G-Helper tries, in its order: the first base any keyboard has wins.
    public static let bases: [UInt8] = [0x00, 0x40]
    /// LampArray's reports, as offsets from the base: attributes 1, lamp request 2, lamp answer 3, multi update 4,
    /// control (autonomous mode) 6.
    static let attributes: UInt8 = 1, request: UInt8 = 2, answer: UInt8 = 3, multi: UInt8 = 4, control: UInt8 = 6
    /// Lamps per multi-update report, and the flag on the last one.
    static let multiMax = 8, complete: UInt8 = 0x01
    /// LampPurposes' Control bit: a key, not the light bar.
    static let purposeControl: UInt32 = 0x01

    /// The base whose multi-update and control reports this keyboard's descriptor has (G-Helper's `FindDevice`: the
    /// search for report base + 4, then the check of base + 6); nil when it has neither pair.
    public static func base(featureReportIDs ids: [UInt8]) -> UInt8? {
        bases.first { ids.contains($0 + multi) && ids.contains($0 + control) }
    }

    /// Which of several keyboards G-Helper takes, by their bases in device order: the first with base 0x00, else the
    /// first with 0x40 (its outer loop is the base, the inner the devices).
    public static func pick(bases found: [UInt8]) -> Int? {
        bases.lazy.compactMap { base in found.firstIndex(of: base) }.first
    }

    /// The attributes request: the report id alone, padded by the caller to the device's length.
    public static func attributesRequest(base: UInt8) -> [UInt8] { [base + attributes] }

    /// The lamp count from the attributes answer (bytes 1-2, little end); nil outside G-Helper's 1-512, which means no
    /// LampArray.
    public static func lampCount(attributes r: [UInt8]) -> Int? {
        guard r.count >= 3 else { return nil }
        let count = Int(r[1]) | Int(r[2]) << 8
        return (1...512).contains(count) ? count : nil
    }

    /// The request for one lamp's attributes (its id, little end), and the empty answer report it is read back into.
    public static func lampRequest(_ lamp: Int, base: UInt8) -> [UInt8] { [base + request, UInt8(lamp & 0xFF), UInt8(lamp >> 8 & 0xFF)] }
    public static func lampAnswer(base: UInt8) -> [UInt8] { [base + answer] }

    /// One lamp's answer as G-Helper reads it: X at byte 3 (Int32), purposes at byte 19 (UInt32), a key when the
    /// Control bit is set; nil for an answer too short to hold them (G-Helper's catch: X 0, not a key).
    public static func reading(answer r: [UInt8]) -> (x: Int, key: Bool)? {
        guard r.count >= 23 else { return nil }
        func word(_ at: Int) -> UInt32 { UInt32(r[at]) | UInt32(r[at + 1]) << 8 | UInt32(r[at + 2]) << 16 | UInt32(r[at + 3]) << 24 }
        return (Int(Int32(bitPattern: word(3))), word(19) & purposeControl != 0)
    }

    /// Every lamp's place in the Gradient (G-Helper's `ReadLamps`): keys in zones 0-3, the rest (light bar) in 4-7,
    /// each at its X across its own group's width. A lamp whose answer was not read counts as X 0 in the light bar.
    public static func lamps(_ readings: [(x: Int, key: Bool)?]) -> [AuraLamp] {
        let read = readings.map { $0 ?? (0, false) }
        func span(key: Bool) -> (min: Int, width: Int) {
            let xs = read.filter { $0.key == key }.map(\.x)
            guard let low = xs.min(), let high = xs.max() else { return (0, 1) }
            return (low, max(1, high - low))
        }
        let keys = span(key: true), bar = span(key: false)
        return read.map { lamp in
            let group = lamp.key ? keys : bar
            return AuraLamp(zone: lamp.key ? 0 : 4, t: Double(lamp.x - group.min) / Double(group.width))
        }
    }

    /// Each lamp's colour from the eight zone colours (G-Helper's `Blend`): the lamp's place across its group's four
    /// zones, mixed between the two zones it falls between.
    public static func colours(zones: [UInt32], lamps: [AuraLamp]) -> [UInt32] {
        guard zones.count == AuraZones.count else { return [] }
        return lamps.map { lamp in
            let f = min(1, max(0, lamp.t)) * 3
            let a = Int(f)
            return AuraZones.mix(zones[lamp.zone + a], zones[lamp.zone + min(3, a + 1)], Float(f - Double(a)))
        }
    }

    /// The multi-update reports (G-Helper's `SendMulti`): up to eight lamps each, [id, count, complete on the last,
    /// eight lamp ids (two bytes, little end), eight colours (R, G, B, intensity 0xFF)], 51 bytes before padding.
    public static func multiReports(_ colours: [UInt32], base: UInt8) -> [[UInt8]] {
        stride(from: 0, to: colours.count, by: multiMax).map { start in
            let n = min(multiMax, colours.count - start)
            var report = [UInt8](repeating: 0, count: 3 + multiMax * 2 + multiMax * 4)
            report[0] = base + multi
            report[1] = UInt8(n)
            report[2] = start + n >= colours.count ? complete : 0
            for i in 0..<n {
                let lamp = start + i, c = colours[lamp]
                report[3 + i * 2] = UInt8(lamp & 0xFF)
                report[3 + i * 2 + 1] = UInt8(lamp >> 8 & 0xFF)
                let at = 3 + multiMax * 2 + i * 4
                report[at] = UInt8(c >> 16 & 0xFF); report[at + 1] = UInt8(c >> 8 & 0xFF); report[at + 2] = UInt8(c & 0xFF)
                report[at + 3] = 0xFF
            }
            return report
        }
    }

    /// Taking the keys from the firmware (G-Helper's `Control`), in order: the Aura report [0x5D, 0xC0, 3, 1] to the
    /// Aura keyboard, then LampArray's autonomous mode on and off. G-Helper then sends the lit states again
    /// (`ApplyPower`), which the caller does.
    public static let takeAura: [UInt8] = [AuraUSB.reportID, 0xC0, 0x03, 0x01]
    public static func takeLamps(base: UInt8) -> [[UInt8]] { [[base + control, 0x01], [base + control, 0x00]] }

    /// Handing the keys back to the firmware (G-Helper's `Reset`, before every firmware effect), in order: LampArray's
    /// autonomous mode on, then the Aura report [0x5D, 0xC0, 4, 1, 1] to the Aura keyboard.
    public static func handBackLamps(base: UInt8) -> [UInt8] { [base + control, 0x01] }
    public static let handBackAura: [UInt8] = [AuraUSB.reportID, 0xC0, 0x04, 0x01, 0x01]
}

/// One lamp of a LampArray keyboard: its group's first zone (0 keys, 4 light bar) and its place across the group (0-1).
public struct AuraLamp: Equatable, Sendable {
    public var zone: Int
    public var t: Double
    public init(zone: Int, t: Double) {
        self.zone = zone
        self.t = t
    }
}
