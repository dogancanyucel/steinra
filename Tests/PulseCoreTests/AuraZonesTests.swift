import Foundation
import Testing
@testable import PulseCore

/// T93 part 2: the keyboard's probe, its kind, and Gradient's direct-mode reports, each worked out by hand from
/// G-Helper's `AuraProbe`, `DetectBacklightType`, `CustomRGB.ApplyGradient` and `ApplyDirect` (PLAN.md "T93 part 2").
@Suite struct AuraZonesTests {
    static let red: UInt32 = 0xFF0000, blue: UInt32 = 0x0000FF

    /// G-Helper's weighted average: a * (1 - t) + b * t, half to even.
    @Test func coloursMixAsGHelpersWeightedAverage() {
        #expect(AuraZones.mix(0x000000, 0xFF0000, 0.5) == 0x800000)  // 127.5 -> 128 (even)
        #expect(AuraZones.mix(0x000000, 0x010000, 0.5) == 0x000000)  // 0.5 -> 0 (even)
        #expect(AuraZones.mix(Self.red, Self.blue, Float(1) / 3) == 0xAA0055)
        #expect(AuraZones.mix(Self.red, Self.blue, 0) == Self.red && AuraZones.mix(Self.red, Self.blue, 1) == Self.blue)
    }

    /// Keyboard zones 0-3 run from the second colour to the first; the light bar the same in the order 7, 6, 4, 5.
    @Test func aGradientRunsFromTheSecondColourToTheFirst() {
        #expect(AuraZones.gradient(colour: Self.red, colour2: Self.blue) ==
                [0x0000FF, 0x5500AA, 0xAA0055, 0xFF0000, 0xAA0055, 0xFF0000, 0x5500AA, 0x0000FF])
    }

    /// A four-zone keyboard: the switch to direct mode, then one report with the twelve entries of `packet4Zone`.
    @Test func aFourZoneKeyboardGetsOneReport() {
        let zones = AuraZones.gradient(colour: Self.red, colour2: Self.blue)
        let reports = AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: .multiZone), initial: true)
        #expect(reports.count == 2 && reports[0] == [0x5D, 0xBC, 1])
        let r = reports[1]
        #expect(r.count == 64 && Array(r.prefix(9)) == [0x5D, 0xBC, 0, 1, 4, 0, 0, 0, 0])
        #expect(Array(r[9..<12]) == [0, 0, 0xFF])            // entry 0: zone 0
        #expect(Array(r[27..<30]) == [0, 0, 0xFF])           // entry 6: zone 7
        #expect(Array(r[36..<39]) == [0xFF, 0, 0])           // entry 9 -> zone 5
        #expect(r[45...].allSatisfy { $0 == 0 })
        // Flipped (G513): entry 6 is zone 4. An old Strix opens with 0; without `initial` no switch.
        let flipped = AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: .multiZone, flipped: true), initial: false)
        #expect(flipped.count == 1 && Array(flipped[0][27..<30]) == [0xAA, 0, 0x55])
        #expect(AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: .multiZone, oldStrix: true), initial: true)[0] == [0x5D, 0xBC, 0])
    }

    /// A per-key keyboard: 11 packets of up to 16 keys (167 in all), the 11 LEDs after them, and the rear strip's 39
    /// LEDs in three packets when it has one; a keyboard without zones gets nothing.
    @Test func aPerKeyKeyboardGetsEveryKeyInPackets() {
        let zones = AuraZones.gradient(colour: Self.red, colour2: Self.blue)
        let reports = AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: .perKey), initial: true)
        #expect(reports.count == 13 && reports[0] == [0x5D, 0xBC, 0])
        let first = reports[1]
        #expect(Array(first.prefix(9)) == [0x5D, 0xBC, 0, 1, 1, 1, 0, 0x10, 0])
        #expect(Array(first[15..<18]) == [0, 0, 0xFF])       // LED 2 (volume down): zone 0
        #expect(Array(first[21..<24]) == [0x55, 0, 0xAA])    // LED 4 (mic): zone 1
        let last = reports[11]
        #expect(last[6] == 160 && last[7] == 7)
        let tail = reports[12]
        #expect(Array(tail.prefix(9)) == [0x5D, 0xBC, 0, 1, 4, 0, 0, 0, 0])
        #expect(Array(tail[9..<12]) == [0, 0, 0xFF])         // LED 167 (logo): zone 0
        #expect(Array(tail[30..<33]) == [0xFF, 0, 0])        // LED 174 (light bar 1): zone 5
        // The G713R's numpad map puts the mic key in zone 0.
        let numpad = AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: .perKey, numpad: true), initial: false)
        #expect(numpad.count == 12 && Array(numpad[0][21..<24]) == [0, 0, 0xFF])
        let rear = AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: .perKey, rearStrip: true), initial: false)
        #expect(rear.count == 15)
        #expect(rear[12][4] == 5 && rear[12][6] == 1 && rear[12][7] == 16 && rear[14][6] == 33 && rear[14][7] == 7)
        #expect(Array(rear[12][9..<12]) == [0, 0, 0xFF])     // LED 0: zone 0
        #expect(Array(rear[14][27..<30]) == [0xFF, 0, 0])    // LED 38: zone 3
        #expect(rear[14][30...].allSatisfy { $0 == 0 })
        #expect(AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: .singleZone), initial: true).isEmpty)
        #expect(AuraZones.directReports(zones, kind: AuraKeyboardKind(backlight: nil), initial: true).isEmpty)
    }

    /// The probe's writes and how its answer is read: type byte 9, feature bytes 13 and 14, the query's echo first.
    @Test func theProbeIsReadAsGHelperReadsIt() {
        #expect(AuraUSB.probeWrites.count == 3 && AuraUSB.probeWrites[1].count == 15 && AuraUSB.probeWrites[1][1] == 0x41)
        var answer = [UInt8](repeating: 0, count: 64)
        answer.replaceSubrange(0..<4, with: [0x5D, 0x05, 0x20, 0x31])
        answer[9] = 0x03; answer[13] = 0x80; answer[14] = 0x10
        let perKey = AuraProbeAnswer(response: answer)
        #expect(perKey?.backlight == .perKey && perKey?.oneZoneRed == true && perKey?.feat1 == 0x80)
        answer[9] = 0x00
        #expect(AuraProbeAnswer(response: answer)?.backlight == .singleZone && AuraProbeAnswer(response: answer)?.oneZoneRed == false)
        answer[9] = 0x07
        #expect(AuraProbeAnswer(response: answer) == nil)
        answer[9] = 0x02; answer[1] = 0x06
        #expect(AuraProbeAnswer(response: answer) == nil)
        #expect(AuraProbeAnswer(response: [0x5D, 0x05, 0x20, 0x31]) == nil)
    }

    /// The model name adds G-Helper's model checks: white-only lists, the old Strix, the numpad and flipped maps.
    @Test func theModelNameAddsGHelpersModelChecks() {
        var answer = [UInt8](repeating: 0, count: 64)
        answer.replaceSubrange(0..<4, with: [0x5D, 0x05, 0x20, 0x31])
        answer[9] = 0x03
        let oldStrix = AuraKeyboardKind(probe: AuraProbeAnswer(response: answer), model: "ROG Strix G713RW_G713RW")
        #expect(oldStrix.oldStrix && oldStrix.numpad && !oldStrix.rearStrip && oldStrix.hasZones && !oldStrix.white)
        answer[13] = 0x80
        let rear = AuraKeyboardKind(probe: AuraProbeAnswer(response: answer), model: "ROG Strix SCAR 17 G733PY")
        #expect(!rear.oldStrix && rear.rearStrip && !rear.numpad)
        #expect(AuraKeyboardKind(probe: nil, model: "ROG Strix G513QM").flipped)
        #expect(AuraKeyboardKind(probe: nil, model: "ROG Zephyrus G14 GA401QM").white)
        #expect(!AuraKeyboardKind(probe: nil, model: "ROG Zephyrus G14 GA402RJ").white)
        #expect(!AuraKeyboardKind(probe: nil, model: "ROG Zephyrus G14 GA401QM").hasZones)
    }

    /// A one-colour keyboard gets 0 for green and blue, as G-Helper's `isWhite`.
    @Test func aWhiteOnlyKeyboardGetsNoGreenOrBlue() {
        let lighting = LaptopLighting(effect: .breathe, colour: 0x80FF40, speed: .normal, colour2: 0x10A0B0)
        let first = AuraUSB.messages(lighting, white: true)[0]
        #expect(Array(first[4...6]) == [0x80, 0, 0] && Array(first[10...12]) == [0x10, 0, 0])
        #expect(Array(AuraUSB.messages(lighting)[0][4...6]) == [0x80, 0xFF, 0x40])
    }

    /// Gradient is offered only with zones, has no speed, uses both colours and is G-Helper's mode 24.
    @Test func gradientIsOfferedOnlyWithZones() {
        #expect(LaptopEffect.offered(zones: false) == [.staticColour, .breathe, .cycle, .strobe])
        #expect(LaptopEffect.offered(zones: true) == [.staticColour, .breathe, .cycle, .strobe, .gradient])
        #expect(!LaptopEffect.gradient.usesSpeed && LaptopEffect.gradient.usesColour && !LaptopEffect.gradient.firmwareRuns)
        #expect(LaptopEffect(gHelper: 24) == .gradient)
        #expect(LaptopChoices(gHelperConfig: Data(#"{"aura_mode": 24, "aura_color": -65536, "aura_color2": -16776961}"#.utf8)).lighting ==
                LaptopLighting(effect: .gradient, colour: 0xFF0000, speed: .normal, colour2: 0x0000FF))
    }
}

/// T82 4f: the keyboard light's level and when it is lit, on a USB Aura keyboard, as G-Helper's `DirectBrightness` and
/// `AuraPowerMessage` write them.
@Suite struct AuraLightTests {
    @Test func theLevelIsAFeatureReport5A() {
        #expect(AuraUSB.brightness(.off) == [0x5A, 0xBA, 0xC5, 0xC4, 0])
        #expect(AuraUSB.brightness(.high) == [0x5A, 0xBA, 0xC5, 0xC4, 3])
        #expect(AuraUSB.isLightDevice(vendor: 0x0B05, product: 0x18C6) && AuraUSB.isLightDevice(vendor: 0x0B05, product: 0x1866))
        #expect(!AuraUSB.isKeyboard(vendor: 0x0B05, product: 0x18C6) && !AuraUSB.isLightDevice(vendor: 0x0B05, product: 0x1234))
    }

    /// Keyboard bits boot 1, awake 3, sleep 5, shutdown 7 beside the logo's 0, 2, 4, 6; light bar 0x1F, lid and rear 0xFF.
    @Test func theLitStatesAreGHelpersPowerMessage() {
        #expect(AuraUSB.powerMessage(.start) == [0x5D, 0xBD, 0x01, 0xFF, 0x1F, 0xFF, 0xFF, 0xFF])
        #expect(AuraUSB.powerMessage(LaptopLightPower(boot: true, sleep: false, shutdown: true))[3] == 0xDF)
        #expect(AuraUSB.powerMessage(LaptopLightPower(boot: false, sleep: false, shutdown: false))[3] == 0x5D)
        #expect(AuraUSB.powerMessage(LaptopLightPower(boot: false, sleep: false, shutdown: true))[3] == 0xDD)
    }
}
