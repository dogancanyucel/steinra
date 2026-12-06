// Gradient on ASUS Strix keyboards with zones (T93 part 2): G-Helper's `CustomRGB.ApplyGradient` and `Aura.ApplyDirect`
// (seerge/g-helper `app/USB/Aura.cs`, GPL-3.0, Copyright (c) Serge; PLAN.md "T93 part 2"). The keyboard is put in
// direct mode and every zone, key or light bar LED gets its colour in 64-byte feature reports 0x5D. The maps below are
// G-Helper's, copied by a script from its source (135 keys; 12 four-zone entries), never typed by hand.
import Foundation

public enum AuraZones {
    /// G-Helper's `AURA_ZONES`: four keyboard zones, then four light bar zones.
    public static let count = 8
    static let ledCount = 178, keySet = 167, ledsPerPacket = 16, rearCount = 39

    /// G-Helper's `ColorUtils.GetWeightedAverage`: a * (1 - t) + b * t per channel, in Float as C# computes it, rounded
    /// half to even (Math.Round) and clamped.
    public static func mix(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Float(a >> shift & 0xFF) * (1 - t) + Float(b >> shift & 0xFF) * t
            return UInt32(min(255, max(0, Double(x).rounded(.toNearestOrEven))))
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    /// The eight zone colours of a Gradient: keyboard zones 0-3 from the second colour to the first, the light bar the
    /// same in G-Helper's order 7, 6, 4, 5, or 4, 5, 6, 7 on a LampArray keyboard (`AuraLampArray`: its light bar zones
    /// run left to right).
    public static func gradient(colour: UInt32, colour2: UInt32, lampArray: Bool = false) -> [UInt32] {
        var zones = [UInt32](repeating: 0, count: count)
        for z in 0..<4 { zones[z] = mix(colour2, colour, Float(z) / 3) }
        for (i, zone) in (lampArray ? [4, 5, 6, 7] : [7, 6, 4, 5]).enumerated() { zones[zone] = mix(colour2, colour, Float(i) / 3) }
        return zones
    }

    /// The feature reports `ApplyDirect(colors, init)` sends, in order, each 64 bytes before padding to the device's
    /// length. `initial` first sends the switch to direct mode ([id, 0xBC, 1 on a four-zone keyboard that is not an old
    /// Strix, else 0]), after which G-Helper waits 50 ms. A keyboard without zones gets nothing here.
    public static func directReports(_ zones: [UInt32], kind: AuraKeyboardKind, initial: Bool) -> [[UInt8]] {
        guard kind.hasZones, zones.count == count else { return [] }
        let fourZone = kind.backlight == .multiZone
        var reports: [[UInt8]] = []
        if initial { reports.append([AuraUSB.reportID, 0xBC, fourZone && !kind.oldStrix ? 1 : 0]) }
        var buffer = [UInt8](repeating: 0, count: 64)
        buffer[0] = AuraUSB.reportID; buffer[1] = 0xBC; buffer[3] = 1; buffer[4] = 1; buffer[5] = 1; buffer[7] = 0x10
        var keys = [UInt8](repeating: 0, count: 3 * ledCount)
        func put(_ colour: UInt32, at offset: Int, in target: inout [UInt8]) {
            target[offset] = UInt8(colour >> 16 & 0xFF); target[offset + 1] = UInt8(colour >> 8 & 0xFF); target[offset + 2] = UInt8(colour & 0xFF)
        }
        if !fourZone {
            let zoneOf = kind.numpad ? packetZoneNumpad : packetZone
            for (index, led) in packetMap.enumerated() { put(zones[Int(zoneOf[index])], at: 3 * Int(led), in: &keys) }
            // Packets of 16 keys; the last carries the rest. Bytes past a short packet keep the previous packet's, as G-Helper's buffer does.
            for start in stride(from: 0, to: keySet, by: ledsPerPacket) {
                if keySet - start < ledsPerPacket { buffer[7] = UInt8(keySet - start) }
                buffer[6] = UInt8(start)
                let length = 3 * Int(buffer[7])
                buffer.replaceSubrange(9..<(9 + length), with: keys[(3 * start)..<(3 * start + length)])
                reports.append(buffer)
            }
        }
        buffer[4] = 0x04; buffer[5] = 0; buffer[6] = 0; buffer[7] = 0
        if fourZone {
            let map = kind.flipped ? packet4ZoneFlipped : packet4Zone
            for (index, zone) in map.enumerated() { put(zones[Int(zone)], at: 3 * index, in: &keys) }
            buffer.replaceSubrange(9..<(9 + 3 * map.count), with: keys[0..<(3 * map.count)])
            reports.append(buffer)
            return reports
        }
        let tail = 3 * (ledCount - keySet)
        buffer.replaceSubrange(9..<(9 + tail), with: keys[(3 * keySet)..<(3 * keySet + tail)])
        reports.append(buffer)
        guard kind.rearStrip else { return reports }
        buffer[4] = 0x05
        for start in stride(from: 0, to: rearCount, by: ledsPerPacket) {
            let leds = min(ledsPerPacket, rearCount - start)
            buffer[6] = UInt8(start + 1)
            buffer[7] = UInt8(leds)
            for n in 0..<leds {
                let f = Float(start + n) / Float(rearCount - 1) * 3
                let z = min(2, Int(f))
                put(mix(zones[z], zones[z + 1], f - Float(z)), at: 9 + n * 3, in: &buffer)
            }
            for i in (9 + leds * 3)..<buffer.count { buffer[i] = 0 }
            reports.append(buffer)
        }
        return reports
    }

    /// G-Helper's `packetMap` (135 entries).
    static let packetMap: [UInt8] = [
        2, 3, 4, 5, 6, 21, 23, 24, 25, 26, 28, 29, 30, 31, 33, 34, 35, 36, 37, 38,
        39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58,
        59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 79, 80,
        81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100,
        101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 139,
        121, 122, 123, 124, 125, 126, 127, 128, 129, 131, 135, 136, 137, 138, 159, 160, 161, 142, 144, 145,
        146, 174, 173, 172, 120, 140, 141, 143, 171, 170, 169, 0, 167, 176, 177,
    ]
    /// G-Helper's `packetZone` (135 entries).
    static let packetZone: [UInt8] = [
        0, 0, 1, 1, 1, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3,
        3, 3, 3, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 3,
        3, 3, 3, 3, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3,
        3, 3, 3, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 3,
        3, 3, 3, 3, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3,
        3, 3, 3, 3, 3, 0, 0, 0, 0, 1, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3,
        3, 5, 5, 4, 3, 3, 3, 3, 6, 7, 7, 3, 0, 0, 3,
    ]
    /// G-Helper's `packetZoneNumpad` (135 entries).
    static let packetZoneNumpad: [UInt8] = [
        0, 0, 0, 1, 1, 0, 0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3,
        3, 3, 3, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 3,
        3, 3, 3, 3, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3,
        3, 3, 3, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 3,
        3, 3, 3, 3, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2,
        3, 3, 3, 3, 3, 0, 0, 0, 0, 1, 1, 2, 2, 2, 2, 2, 2, 3, 3, 3,
        3, 5, 5, 4, 2, 2, 2, 3, 6, 7, 7, 3, 0, 0, 3,
    ]
    /// G-Helper's `packet4Zone` (12 entries).
    static let packet4Zone: [UInt8] = [
        0, 1, 2, 3, 0, 0, 7, 7, 6, 5, 4, 4,
    ]
    /// G-Helper's `packet4ZoneFlipped` (12 entries).
    static let packet4ZoneFlipped: [UInt8] = [
        0, 1, 2, 3, 0, 0, 4, 4, 5, 6, 7, 7,
    ]
}
