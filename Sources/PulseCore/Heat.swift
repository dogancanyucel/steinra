import Foundation

/// T94 (owner 2026-12-05, after 102 °C under full load): the heat lines My jobs acts on, read on the Mac's hottest SoC die
/// (`TemperatureSummary.socMax`) and on Windows' hottest sensor (`WinMeter.hottest`; T116, owner 2026-12-06: one rule on
/// both). At `hotAt` or above the conductor eases off the job using the most CPU (T147) and the gate starts
/// nothing new; a step is undone only below `coolBelow`. 99 is the owner's line, the last whole degree under 100: the
/// chip passes 90 within a minute of ordinary heavy work (measured: 78 → 89 °C in 15 s under load), so a lower line
/// acts on normal work. The line reacts, it does not cap: a read every 15 s and one step per 30 s let a GPU-heated chip
/// pass 100 for a minute or so before the pause step cools it. The 5 °C between the two lines keeps the conductor from
/// flapping.
public enum Heat {
    public static let hotAt: Double = 99
    public static let coolBelow: Double = 94

    /// Unread heat is never hot: a die that could not be read does not hold a job back on its own (memory and pressure
    /// still do), and the conductor holds its steps through an unread look after a hot one (`Conductor.step`).
    public static func isHot(_ celsius: Double?) -> Bool { celsius.map { $0 >= hotAt } ?? false }
}
