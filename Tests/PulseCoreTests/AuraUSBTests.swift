import Foundation
import Testing
@testable import PulseCore

/// The USB HID Aura keyboard's bytes (T93), each against G-Helper's `USB/AsusHid.cs` and `Aura.cs` (PLAN.md "T93"):
/// no laptop here has such a keyboard, so these are the proof until one does.
@Suite struct AuraUSBTests {
    /// G-Helper's `AuraMessage`, then `MESSAGE_SET` and `MESSAGE_APPLY`, for a two-colour Breathing.
    @Test func breathingSendsBothColoursThenSetAndApply() {
        let lighting = LaptopLighting(effect: .breathe, colour: 0xFF0000, speed: .slow, colour2: 0x0000FF)
        #expect(AuraUSB.messages(lighting) == [
            [0x5D, 0xB3, 0x00, 0x01, 0xFF, 0x00, 0x00, 0xE1, 0x00, 0x01, 0x00, 0x00, 0xFF, 0, 0, 0, 0],
            [0x5D, 0xB5, 0, 0, 0],
            [0x5D, 0xB4],
        ])
        #expect(AuraUSB.messages(lighting)[0].count == 17)
    }

    /// The random flag is 0xFF for a black first colour, 1 for Breathing, else 0; the effect and speed bytes are the TUF ones.
    @Test func theRandomFlagAndEffectBytesAreGHelpers() {
        func first(_ l: LaptopLighting) -> [UInt8] { AuraUSB.messages(l)[0] }
        #expect(first(LaptopLighting(effect: .staticColour, colour: 0x00FF00, speed: .normal))[9] == 0x00)
        #expect(first(LaptopLighting(effect: .strobe, colour: 0x00FF00, speed: .fast))[9] == 0x00)
        #expect(first(LaptopLighting(effect: .breathe, colour: 0, speed: .fast))[9] == 0xFF)
        #expect(first(LaptopLighting(effect: .staticColour, colour: 0, speed: .fast))[9] == 0xFF)
        let cycle = first(LaptopLighting(effect: .cycle, colour: 0x123456, speed: .fast))
        #expect(cycle[3] == 2 && cycle[4...7] == [0x12, 0x34, 0x56, 0xF5])
        #expect(first(LaptopLighting(effect: .strobe, colour: 1, speed: .normal))[3] == 10)
        #expect(first(.start)[10...12] == [0xFF, 0xFF, 0xFF])
    }

    /// WriteFile takes a whole output report: the message zero-padded to the device's length, never cut.
    @Test func anOutputReportIsPaddedToTheDevicesLength() {
        let set: [UInt8] = [0x5D, 0xB5, 0, 0, 0]
        let report = AuraUSB.padded(set, length: 65)
        #expect(report?.count == 65 && report?.prefix(5) == [0x5D, 0xB5, 0, 0, 0] && report?.dropFirst(5).allSatisfy { $0 == 0 } == true)
        #expect(AuraUSB.padded(set, length: 5) == set)
        #expect(AuraUSB.padded(set, length: 4) == nil)
        #expect(AuraUSB.padded(set, length: 0) == nil)
    }

    /// Only G-Helper's keyboard ids of ASUS's vendor match; the rear light (0x18C6) and other makers do not.
    @Test func onlyAsusKeyboardIdsMatch() {
        #expect(AuraUSB.isKeyboard(vendor: 0x0B05, product: 0x1866))
        #expect(AuraUSB.isKeyboard(vendor: 0x0B05, product: 0x4B42))
        #expect(!AuraUSB.isKeyboard(vendor: 0x0B05, product: 0x18C6))
        #expect(!AuraUSB.isKeyboard(vendor: 0x046D, product: 0x1866))
        #expect(AuraUSB.keyboardProducts.count == 24)
        #expect(AuraUSB.hasAuraReport(featureReportIDs: [0x5A, 0x5D]) && !AuraUSB.hasAuraReport(featureReportIDs: [0x5A]))
    }

    /// The ids come from the device path before anything is opened, in either case.
    @Test func theIdsAreReadFromTheDevicePath() {
        let path = #"\?\hid#vid_0b05&pid_1866&mi_02&col01#8&2c3f1a&0&0000#{4d1e55b2-f16f-11cf-88cb-001111000030}"#
        #expect(AuraUSB.ids(devicePath: path).map { [$0.vendor, $0.product] } == [0x0B05, 0x1866])
        #expect(AuraUSB.ids(devicePath: #"\?\HID#VID_0B05&PID_19B6#x"#).map { [$0.vendor, $0.product] } == [0x0B05, 0x19B6])
        #expect(AuraUSB.ids(devicePath: #"\?\acpi#msft0001#0"#) == nil)
        #expect(AuraUSB.ids(devicePath: #"\?\hid#vid_0b0&pid_1866"#) == nil)
    }

    /// HIDP_CAPS: output length at 6, feature length at 8, feature button and value caps at 58 and 60; caps entries are
    /// 72 bytes with the report id at 2.
    @Test func theDescriptorsCapsAreReadAtTheirOffsets() {
        var raw = [UInt8](repeating: 0, count: 64)
        raw[6] = 65; raw[8] = 0x00; raw[9] = 0x01; raw[58] = 1; raw[60] = 2
        let caps = AuraUSB.Caps(raw: raw)
        #expect(caps?.outputLength == 65 && caps?.featureLength == 256 && caps?.featureButtonCaps == 1 && caps?.featureValueCaps == 2)
        #expect(AuraUSB.Caps(raw: [UInt8](repeating: 0, count: 63)) == nil)
        var entries = [UInt8](repeating: 0, count: 72 * 2)
        entries[2] = 0x5A; entries[72 + 2] = 0x5D
        #expect(AuraUSB.reportIDs(caps: entries, count: 2) == [0x5A, 0x5D])
        #expect(AuraUSB.reportIDs(caps: entries, count: 3) == [0x5A, 0x5D])
    }

    /// The second colour is stored as a fourth part; a choice stored before T93 reads it white; G-Helper's `aura_color2`
    /// is taken over; only Breathing uses it.
    @Test func theSecondColourIsStoredAndTakenOver() {
        let two = LaptopLighting(effect: .breathe, colour: 0xFF0000, speed: .normal, colour2: 0x00FFFF)
        #expect(two.stored == "breathe ff0000 normal 00ffff" && LaptopLighting(stored: two.stored) == two)
        #expect(LaptopLighting(stored: "breathe ff0000 normal") == LaptopLighting(effect: .breathe, colour: 0xFF0000, speed: .normal, colour2: 0xFFFFFF))
        #expect(LaptopLighting(stored: "breathe ff0000 normal 0fff") == nil)
        #expect(LaptopLighting(stored: "breathe ff0000 normal zzzzzz") == nil)
        #expect(LaptopChoices(gHelperConfig: Data(#"{"aura_mode": 1, "aura_color2": -16711936}"#.utf8)).lighting ==
                LaptopLighting(effect: .breathe, colour: 0xFFFFFF, speed: .normal, colour2: 0x00FF00))
        #expect(LaptopLighting(gHelperMode: nil, colour: nil, speed: nil, colour2: -1) == .start)
        #expect(LaptopEffect.allCases.filter(\.usesColour2) == [.breathe, .gradient])
    }
}
