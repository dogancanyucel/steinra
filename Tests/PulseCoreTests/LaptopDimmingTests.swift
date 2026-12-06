import Foundation
import Testing
@testable import PulseCore

/// T82 part 4g: OLED flicker-free dimming's level, steps, model check, command lines and the choices kept for each power
/// source, each worked out by hand from G-Helper's `Display/VisualControl.cs` (`SetBrightness`, its brightness timer,
/// `InitBrightness`, `GetDuoCommand`) and `AppConfig.IsOLED` / `SaveDimming` (PLAN.md "T82 4g").
@Suite struct LaptopDimmingTests {
    static func config(_ json: String) -> Data { Data(json.utf8) }

    /// G-Helper's `(int)(40 + brightness * 0.6)`: 0 % still leaves 40, 100 % is the tool's 100; out-of-range kept in.
    @Test func levelIsGHelpersFormula() {
        #expect([0, 10, 50, 55, 90, 100].map(LaptopDimming.level) == [40, 46, 70, 73, 94, 100])
        #expect(LaptopDimming.level(-5) == 40 && LaptopDimming.level(150) == 100)
    }

    /// Ten-point steps between 0 and 100; an off-step level (G-Helper's slider allows 55) lands on the next step.
    @Test func stepsTenPointsInRange() {
        #expect(LaptopDimming.stepped(100, up: false) == 90)
        #expect(LaptopDimming.stepped(100, up: true) == 100)
        #expect(LaptopDimming.stepped(0, up: false) == 0)
        #expect(LaptopDimming.stepped(55, up: true) == 60 && LaptopDimming.stepped(55, up: false) == 50)
    }

    /// The names G-Helper takes for OLED, anywhere and in any case; ASUS's pixel refresh switch makes any model one.
    @Test func oledModelsAsGHelperFindsThem() {
        #expect(LaptopDimming.isOLED(model: "ASUS Zenbook 14 OLED UX3405MA_UX3405MA", pixelRefresh: false))
        #expect(LaptopDimming.isOLED(model: "ROG Zephyrus G14 GA403UV", pixelRefresh: false))
        #expect(LaptopDimming.isOLED(model: "ROG Zephyrus G16 GU606", pixelRefresh: false))  // a long-slash model
        #expect(LaptopDimming.isOLED(model: "vivobook s 15 oled", pixelRefresh: false))
        #expect(!LaptopDimming.isOLED(model: "ASUS TUF Gaming F15 FX506HE_FX506HE", pixelRefresh: false))
        #expect(LaptopDimming.isOLED(model: "ASUS TUF Gaming F15 FX506HE_FX506HE", pixelRefresh: true))
    }

    /// Gaming laptops send 19, the Vivobook line 9, then 0 and the level; a Duo's second screen 319 / 109 first; the
    /// init G-Helper sends once is "10" then "10 4".
    @Test func dimmingSendsGHelpersLines() {
        func lines(_ percent: Int, vivo: Bool, duo: Bool) -> [String] {
            let c = Splendid.dimming(percent, vivo: vivo)
            return Splendid.lines(c.command, c.p1, c.p2, c.p3, duo: duo)
        }
        #expect(lines(50, vivo: false, duo: false) == ["19 0 70 "])
        #expect(lines(100, vivo: true, duo: false) == ["9 0 100 "])
        #expect(lines(0, vivo: false, duo: true) == ["319 0 40 ", "19 0 40 "])
        #expect(lines(0, vivo: true, duo: true) == ["109 0 40 ", "9 0 40 "])
        #expect(Splendid.dimmingInitLines == ["10   ", "10 4  "])
    }

    /// G-Helper keeps `brightness`, and `brightness_battery` apart only with `save_dimming` on (it reads `brightness`
    /// on battery otherwise); none, or a level out of 0-100, takes nothing over.
    @Test func takesOverGHelpersDimming() {
        let one = LaptopChoices(gHelperConfig: Self.config(#"{"brightness": 60, "brightness_battery": 30}"#))
        #expect(one.dimmingOnPower == 60 && one.dimmingOnBattery == 60)
        let apart = LaptopChoices(gHelperConfig: Self.config(#"{"brightness": 60, "brightness_battery": 30, "save_dimming": 1}"#))
        #expect(apart.dimmingOnPower == 60 && apart.dimmingOnBattery == 30)
        let none = LaptopChoices(gHelperConfig: Self.config(#"{"performance_1": 1}"#))
        #expect(none.dimmingOnPower == nil && none.dimmingOnBattery == nil)
        let wrong = LaptopChoices(gHelperConfig: Self.config(#"{"brightness": 120}"#))
        #expect(wrong.dimmingOnPower == nil && wrong.dimmingOnBattery == nil)
    }

    /// The level of the power source in force is planned; an unknown power source plans none; Steinra's own level
    /// wins over G-Helper's; both keys stored and read back.
    @Test func plansAndKeepsALevelForEachPowerSource() {
        var choices = LaptopChoices(dimmingOnPower: 80)
        choices.setDimming(40, pluggedIn: false)
        #expect(choices.plan(pluggedIn: true, batterySaver: false).dimming == 80)
        #expect(choices.plan(pluggedIn: false, batterySaver: false).dimming == 40)
        #expect(choices.plan(pluggedIn: nil, batterySaver: false).dimming == nil)
        #expect(LaptopChoices(dimmingOnBattery: 40).plan(pluggedIn: true, batterySaver: false).dimming == nil)
        let gHelper = LaptopChoices(gHelperConfig: Self.config(#"{"brightness": 20}"#))
        let filled = LaptopChoices(dimmingOnPower: 80).filled(from: gHelper)
        #expect(filled.dimmingOnPower == 80 && filled.dimmingOnBattery == 20)
        let stored = Dictionary(uniqueKeysWithValues: choices.stored)
        #expect(stored[LaptopChoices.dimmingOnPowerKey] == "80" && stored[LaptopChoices.dimmingOnBatteryKey] == "40")
        #expect(LaptopChoices(stored: { stored[$0] }) == choices)
    }
}
