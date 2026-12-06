// Flicker-free dimming on ASUS OLED laptops (T82 part 4g), as G-Helper's `app/Display/VisualControl.cs` `SetBrightness`
// and `AppConfig.IsOLED` do it (seerge/g-helper, GPL-3.0, Copyright (c) Serge; PLAN.md "T82 4g"): an OLED panel dimmed
// by its own brightness pulses on and off, so ASUS's Splendid tool keeps the panel bright and darkens the picture
// instead. Measured on the owner's TUF FX506HE (no OLED) 2026-12-05: the tool answers "19 0 100" in 695 ms.
import Foundation

public enum LaptopDimming {
    /// G-Helper's slider runs 0-100 %; 100 is no dimming. Steinra's buttons move it 10 points, G-Helper's key step.
    public static let range = 0...100
    public static let step = 10
    public static let none = 100

    public static func isValid(_ percent: Int) -> Bool { range.contains(percent) }

    /// One step up or down, kept in the range; an off-step value (G-Helper's slider allows 55) lands on the next step in
    /// that direction.
    public static func stepped(_ percent: Int, up: Bool) -> Int {
        let base = up ? (percent / step + 1) * step : ((percent + step - 1) / step - 1) * step
        return min(max(base, range.lowerBound), range.upperBound)
    }

    /// The tool's level for a percent: G-Helper's `(int)(40 + brightness * 0.6)`, so 0 % still leaves 40.
    public static func level(_ percent: Int) -> Int { Int(40 + Double(min(max(percent, 0), 100)) * 0.6) }

    /// G-Helper's `IsOLED` model names, anywhere in the model name, ignoring case (its `IsSlash` models included), or
    /// ASUS's OLED Care pixel refresh switched on (`HKLM\SOFTWARE\ASUS\OLEDCare` `EnablePixelRefresh`).
    static let oledModels = ["OLED", "GA403", "GU605", "GA605", "GA405", "GU405", "GU606", "GX651", "M7600", "UX64", "UX34", "UX53",
                             "K360", "X150", "M340", "M350", "K650", "UM53", "K660", "UX84", "M650", "M550", "M540", "K340", "K350",
                             "M140", "S540", "S550", "M7400", "N650", "HN7306", "H760", "H740", "UX5406", "M5606", "X513", "N7400",
                             "UX760", "Q530VJ", "TP3407", "HT7407", "3607"]

    public static func isOLED(model: String, pixelRefresh: Bool) -> Bool {
        pixelRefresh || oledModels.contains { model.range(of: $0, options: .caseInsensitive) != nil }
    }
}

extension Splendid {
    /// What G-Helper's brightness timer sends: Vivobook dimming 9, GameVisual dimming 19, with 0 and the level.
    public static func dimming(_ percent: Int, vivo: Bool) -> (command: Int, p1: Int, p2: Int?, p3: Int?) {
        (vivo ? 9 : 19, 0, LaptopDimming.level(percent), nil)
    }

    /// The two init lines G-Helper's brightness timer sends once before trying again ("10", then "10 4").
    public static let dimmingInitLines = [line(10, nil, nil, nil), line(10, 4, nil, nil)]
}
