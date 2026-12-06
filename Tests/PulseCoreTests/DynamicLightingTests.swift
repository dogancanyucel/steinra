import Foundation
import Testing
@testable import PulseCore

/// T93 part 4: the Dynamic Lighting values, each worked out by hand from G-Helper's `DynamicLightingHelper.SetEffect`
/// and `Aura.ApplyAura` (PLAN.md "T93 part 4"); no laptop here is such a model, and the owner's own Windows lighting
/// values are never written by a test.
@Suite struct DynamicLightingTests {
    static func pairs(_ lighting: LaptopLighting) -> [String] { DynamicLighting.values(lighting).map { "\($0.name)=\(String($0.value, radix: 16))" } }

    @Test func onlyGHelpersModelsAreDynamicLightingOnly() {
        #expect(DynamicLighting.isOnlyModel("ASUS Vivobook S 16 S5606CA"))
        #expect(DynamicLighting.isOnlyModel("zenbook ux7602zm"))
        #expect(DynamicLighting.isOnlyModel("Vivobook M5406"))
        #expect(!DynamicLighting.isOnlyModel("TUF Gaming FX506HE_FX506HE"))
        #expect(!DynamicLighting.isOnlyModel("ROG Strix G614JV"))
    }

    /// Windows keeps a colour as alpha 0xFF, blue, green, red.
    @Test func coloursAreStoredBlueFirst() {
        #expect(DynamicLighting.colourWord(0x123456) == 0xFF56_3412)
        #expect(DynamicLighting.colourWord(0xFF0000) == 0xFF00_00FF)
        #expect(DynamicLighting.colourWord(0) == 0xFF00_0000)
    }

    /// Breathing is Wave with both colours and speed x5; Color cycle Rainbow with speed only; Strobe Breathing of the
    /// first colour at 10; Static Solid of the first colour; each after the same four opening values.
    @Test func eachEffectWritesGHelpersValues() {
        let head = ["ControlledByForegroundApp=0", "AmbientLightingEnabled=1"]
        #expect(Self.pairs(LaptopLighting(effect: .breathe, colour: 0xFF0000, speed: .normal, colour2: 0x0000FF)) ==
                head + ["EffectType=4", "EffectMode=0", "Speed=5", "Color=ff0000ff", "Color2=ffff0000"])
        #expect(Self.pairs(LaptopLighting(effect: .cycle, colour: 0xFF0000, speed: .fast)) == head + ["EffectType=2", "EffectMode=0", "Speed=a"])
        #expect(Self.pairs(LaptopLighting(effect: .strobe, colour: 0x00FF00, speed: .slow)) ==
                head + ["EffectType=1", "EffectMode=0", "Speed=a", "Color=ff00ff00"])
        #expect(Self.pairs(LaptopLighting(effect: .staticColour, colour: 0x00FF00, speed: .slow)) ==
                head + ["EffectType=0", "EffectMode=0", "Color=ff00ff00"])
        #expect(Self.pairs(LaptopLighting(effect: .breathe, colour: 1, speed: .slow))[4] == "Speed=0")
    }
}
