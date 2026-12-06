// The ASUS laptops whose keyboard lighting G-Helper sets only through Windows' own Dynamic Lighting (T93 part 4):
// its `IsDynamicLightingOnly` models, set as its `Helpers/DynamicLightingHelper.cs` and `Aura.ApplyAura` do
// (seerge/g-helper, GPL-3.0, Copyright (c) Serge; PLAN.md "T93 part 4"). The effect is written as DWORD values under
// the user's `Software\Microsoft\Lighting` key and under each of its `Devices` subkeys, which Windows' Dynamic Lighting
// reads; Breathing becomes Windows' Wave between the two colours.
import Foundation

public enum DynamicLighting {
    /// G-Helper's `IsDynamicLightingOnly`: these names anywhere in the model name, ignoring case.
    static let models = ["S560", "M540", "UX760"]

    public static func isOnlyModel(_ model: String) -> Bool {
        models.contains { model.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// Under HKEY_CURRENT_USER. Not words: registry paths.
    public static let key = #"Software\Microsoft\Lighting"#
    public static let devicesKey = #"Software\Microsoft\Lighting\Devices"#

    /// Windows' effect numbers (G-Helper's `DynamicLightingEffect`): Solid 0, Breathing 1, Rainbow 2, Wave 4.
    static let solid: UInt32 = 0, breathing: UInt32 = 1, rainbow: UInt32 = 2, wave: UInt32 = 4

    /// A colour as Windows stores it: alpha 0xFF, then blue, green, red (G-Helper's `ToDlColorDword`).
    public static func colourWord(_ rgb: UInt32) -> UInt32 {
        0xFF00_0000 | (rgb & 0xFF) << 16 | (rgb & 0xFF00) | (rgb >> 16 & 0xFF)
    }

    /// G-Helper's speed: its Slow / Normal / Fast (0, 1, 2) times five.
    static func speed(_ speed: LaptopSpeed) -> UInt32 {
        switch speed {
        case .slow: 0
        case .normal: 5
        case .fast: 10
        }
    }

    /// The values `SetEffect` writes, in its order: Windows owns the device (ControlledByForegroundApp 0), lighting on
    /// (AmbientLightingEnabled 1), the effect with EffectMode 0, then speed and colours where the effect has them.
    /// `ApplyAura`'s choice: Breathing = Wave of both colours, Color cycle = Rainbow, Strobe = Breathing of the first
    /// colour at speed 10, anything else (Static) = Solid.
    public static func values(_ lighting: LaptopLighting) -> [(name: String, value: UInt32)] {
        let effect: UInt32, speed: UInt32?, colour: UInt32?, colour2: UInt32?
        switch lighting.effect {
        case .breathe: (effect, speed, colour, colour2) = (wave, Self.speed(lighting.speed), lighting.colour, lighting.colour2)
        case .cycle: (effect, speed, colour, colour2) = (rainbow, Self.speed(lighting.speed), nil, nil)
        case .strobe: (effect, speed, colour, colour2) = (breathing, 10, lighting.colour, nil)
        case .staticColour, .gradient: (effect, speed, colour, colour2) = (solid, nil, lighting.colour, nil)
        }
        // Not words: Windows' value names.
        var out: [(name: String, value: UInt32)] = [("ControlledByForegroundApp", 0), ("AmbientLightingEnabled", 1),
                                                    ("EffectType", effect), ("EffectMode", 0)]
        if let speed { out.append(("Speed", speed)) }
        if let colour { out.append(("Color", colourWord(colour))) }
        if let colour2 { out.append(("Color2", colourWord(colour2))) }
        return out
    }
}
