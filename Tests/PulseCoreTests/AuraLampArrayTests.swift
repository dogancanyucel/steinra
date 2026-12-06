import Foundation
import Testing
@testable import PulseCore

/// T93 part 3: the LampArray keyboard's bytes, each worked out by hand from G-Helper's `USB/AsusLampArray.cs`,
/// `AppConfig.IsLampArray` and `CustomRGB.ApplyGradient` (PLAN.md "T93 part 3"); no laptop here has one.
@Suite struct AuraLampArrayTests {
    static let red: UInt32 = 0xFF0000, blue: UInt32 = 0x0000FF

    /// G-Helper's model families and Slash list, anywhere in the name, any case; the owner's TUF is not one.
    @Test func onlyGHelpersLampArrayModelsAreOnes() {
        #expect(AuraLampArray.isLampModel("ROG Strix G614JV_G614JV"))
        #expect(AuraLampArray.isLampModel("ROG Zephyrus G16 GU605MI"))
        #expect(AuraLampArray.isLampModel("g834jy"))
        #expect(AuraLampArray.isLampModel("ROG Flow X13 GX651"))
        #expect(!AuraLampArray.isLampModel("TUF Gaming FX506HE_FX506HE"))
        #expect(!AuraLampArray.isLampModel("ROG Strix G713RW"))
    }

    /// A keyboard is one when its descriptor has both base + 4 and base + 6; base 0x00 is tried first, across every
    /// keyboard, then 0x40.
    @Test func theReportBaseAndThePickFollowGHelpersSearch() {
        #expect(AuraLampArray.base(featureReportIDs: [0x5D, 0x04, 0x06]) == 0x00)
        #expect(AuraLampArray.base(featureReportIDs: [0x44, 0x46, 0x5A]) == 0x40)
        #expect(AuraLampArray.base(featureReportIDs: [0x04, 0x44, 0x46]) == 0x40)  // 0x06 missing
        #expect(AuraLampArray.base(featureReportIDs: [0x5D, 0x5A, 0x04]) == nil)
        #expect(AuraLampArray.pick(bases: [0x40, 0x00, 0x00]) == 1)
        #expect(AuraLampArray.pick(bases: [0x40, 0x40]) == 0)
        #expect(AuraLampArray.pick(bases: []) == nil)
    }

    /// The count is bytes 1-2 of the attributes answer, little end, kept only within 1-512; a lamp's request carries its
    /// id the same way.
    @Test func theLampCountAndRequestsAreLittleEnd() {
        #expect(AuraLampArray.attributesRequest(base: 0x40) == [0x41])
        #expect(AuraLampArray.lampCount(attributes: [0x01, 0x2C, 0x01, 0, 0]) == 300)
        #expect(AuraLampArray.lampCount(attributes: [0x01, 0x00, 0x02]) == 512)
        #expect(AuraLampArray.lampCount(attributes: [0x01, 0x01, 0x02]) == nil)  // 513
        #expect(AuraLampArray.lampCount(attributes: [0x01, 0, 0]) == nil)
        #expect(AuraLampArray.lampCount(attributes: [0x01, 5]) == nil)
        #expect(AuraLampArray.lampRequest(300, base: 0x40) == [0x42, 0x2C, 0x01])
        #expect(AuraLampArray.lampAnswer(base: 0x00) == [0x03])
    }

    /// A lamp's answer: X at byte 3 (signed), purposes at byte 19, a key when bit 0 is set; too short reads nothing.
    @Test func aLampsAnswerGivesItsXAndWhetherItIsAKey() {
        var answer = [UInt8](repeating: 0, count: 64)
        answer[3] = 0xFB; answer[4] = 0xFF; answer[5] = 0xFF; answer[6] = 0xFF  // -5
        answer[19] = 0x01
        #expect(AuraLampArray.reading(answer: answer).map { [$0.x, $0.key ? 1 : 0] } == [-5, 1])
        answer[19] = 0x04
        answer[3] = 0x10; answer[4] = 0x27; answer[5] = 0; answer[6] = 0  // 10000
        #expect(AuraLampArray.reading(answer: answer).map { [$0.x, $0.key ? 1 : 0] } == [10000, 0])
        #expect(AuraLampArray.reading(answer: Array(answer.prefix(22))) == nil)
    }

    /// Keys sit across the keys' width in zones 0-3, the rest across their own width in 4-7; an unread lamp is X 0 in
    /// the light bar; one lamp alone sits at 0.
    @Test func lampsSitAcrossTheirOwnGroupsWidth() {
        let lamps = AuraLampArray.lamps([(0, true), (100, true), (50, true), (10, false), (30, false), nil])
        #expect(lamps == [AuraLamp(zone: 0, t: 0), AuraLamp(zone: 0, t: 1), AuraLamp(zone: 0, t: 0.5),
                          AuraLamp(zone: 4, t: 10.0 / 30), AuraLamp(zone: 4, t: 1), AuraLamp(zone: 4, t: 0)])
        #expect(AuraLampArray.lamps([(40, true)]) == [AuraLamp(zone: 0, t: 0)])
    }

    /// On a LampArray the light bar's zones run 4, 5, 6, 7; each lamp mixes the two zones it falls between.
    @Test func eachLampTakesTheColourOfItsPlace() {
        let zones = AuraZones.gradient(colour: Self.red, colour2: Self.blue, lampArray: true)
        #expect(zones == [0x0000FF, 0x5500AA, 0xAA0055, 0xFF0000, 0x0000FF, 0x5500AA, 0xAA0055, 0xFF0000])
        let lamps = [AuraLamp(zone: 0, t: 0), AuraLamp(zone: 0, t: 1), AuraLamp(zone: 0, t: 0.5),
                     AuraLamp(zone: 0, t: 1.0 / 6), AuraLamp(zone: 4, t: 1), AuraLamp(zone: 4, t: 1.5)]
        // 0.5: f 1.5 between zones 1 and 2, 127.5 -> 128; 1/6: f 0.5 between 0 and 1, 42.5 -> 42 and 212.5 -> 212.
        #expect(AuraLampArray.colours(zones: zones, lamps: lamps) == [0x0000FF, 0xFF0000, 0x800080, 0x2A00D4, 0xFF0000, 0xFF0000])
        #expect(AuraLampArray.colours(zones: [1, 2], lamps: lamps).isEmpty)
    }

    /// Multi-update reports carry up to eight lamps: ids two bytes each from byte 3, colours with intensity 0xFF from
    /// byte 19, the complete flag on the last; 51 bytes each.
    @Test func multiUpdatesCarryEightLampsEach() {
        let colours = (0..<9).map { UInt32($0) << 16 | 0x0102 }
        let reports = AuraLampArray.multiReports(colours, base: 0x40)
        #expect(reports.count == 2 && reports.allSatisfy { $0.count == 51 })
        #expect(Array(reports[0].prefix(7)) == [0x44, 8, 0, 0, 0, 1, 0])
        #expect(Array(reports[0][17..<23]) == [7, 0, 0, 1, 2, 0xFF])   // lamp 7's id, then lamp 0's colour
        #expect(Array(reports[0][47..<51]) == [7, 1, 2, 0xFF])         // lamp 7's colour
        #expect(Array(reports[1].prefix(5)) == [0x44, 1, 1, 8, 0])
        #expect(Array(reports[1][19..<23]) == [8, 1, 2, 0xFF] && reports[1][23...].allSatisfy { $0 == 0 })
        let many = AuraLampArray.multiReports([UInt32](repeating: 0, count: 257), base: 0)
        #expect(many.count == 33 && Array(many[32].prefix(5)) == [0x04, 1, 1, 0x00, 0x01])  // lamp 256
    }

    /// The take and the hand-back, byte for byte.
    @Test func takingAndHandingBackTheKeysAreGHelpers() {
        #expect(AuraLampArray.takeAura == [0x5D, 0xC0, 0x03, 0x01])
        #expect(AuraLampArray.takeLamps(base: 0x40) == [[0x46, 0x01], [0x46, 0x00]])
        #expect(AuraLampArray.handBackLamps(base: 0x00) == [0x06, 0x01])
        #expect(AuraLampArray.handBackAura == [0x5D, 0xC0, 0x04, 0x01, 0x01])
    }
}
