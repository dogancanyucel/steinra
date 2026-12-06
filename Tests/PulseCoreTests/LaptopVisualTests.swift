import Foundation
import Testing
@testable import PulseCore

/// T82 part 4d: the visual mode's lists, command lines and answers, each worked out by hand from G-Helper's
/// `Display/VisualControl.cs` (`GetVisualModes`, `SetVisual`, `SetGamut`, `RunSplendid`, `GetDuoCommand`,
/// `GetGamutModes`; PLAN.md "T82 4d").
@Suite struct LaptopVisualTests {
    static func lines(_ v: LaptopVisual, vivo: Bool = false, duo: Bool = false) -> [String] {
        let c = Splendid.visual(v, vivo: vivo, duo: duo)
        return Splendid.lines(c.command, c.p1, c.p2, c.p3, duo: duo)
    }

    @Test func eachLaptopLineHasGHelpersModes() {
        #expect(LaptopVisualMode.offered(vivo: false, eReading: true) ==
                [.standard, .racing, .scenery, .rts, .fps, .cinema, .vivid, .eyecare, .eReading, .disabled])
        #expect(LaptopVisualMode.offered(vivo: true, eReading: true) == [.standard, .vivid, .manual, .eyecare, .eReading])
        #expect(!LaptopVisualMode.offered(vivo: false, eReading: false).contains(.eReading))
        #expect(Splendid.isVivo("ASUS Vivobook S 16") && Splendid.isVivo("ProArt P16") && !Splendid.isVivo("TUF Gaming FX506HE_FX506HE"))
        #expect(Splendid.isDuo("Zenbook Duo UX8406") && !Splendid.isDuo("TUF Gaming FX506HE_FX506HE"))
    }

    /// The numbers after each command: the temperature for most, Disabled 2 first, gaming Eyecare 4, the Vivobook
    /// Default and Vivid none, the Vivobook Eyecare a level from the temperature, E-Reading contrast 2 and the temperature.
    @Test func eachModeSendsGHelpersNumbers() {
        #expect(Self.lines(.start) == ["11 0 50 "])
        #expect(Self.lines(LaptopVisual(mode: .racing, temperature: 15)) == ["21 0 15 "])
        #expect(Self.lines(LaptopVisual(mode: .disabled, temperature: 70)) == ["18 2  "])
        #expect(Self.lines(LaptopVisual(mode: .eyecare, temperature: 70)) == ["17 0 4 "])
        #expect(Self.lines(LaptopVisual(mode: .eReading, temperature: 30)) == ["212 0 2 30"])
        #expect(Self.lines(.start, vivo: true) == ["1 0  "])
        #expect(Self.lines(LaptopVisual(mode: .manual, temperature: 85), vivo: true) == ["6 0 85 "])
        // Vivobook Eyecare: |t - 50| * 3 / 50 (whole numbers) + 1 below 50.
        let levels = [0, 30, 50, 70, 100].map { Splendid.visual(LaptopVisual(mode: .eyecare, temperature: $0), vivo: true, duo: false).p2 }
        #expect(levels == [4, 2, 0, 1, 3])
        #expect(Splendid.initLine == "10   ")
    }

    /// A Duo laptop's second screen gets its own command first: +100 on the Vivobook line, +300 on gaming laptops,
    /// E-Reading 211 / 213, the gamut 201.
    @Test func aDuoSendsTheSecondScreensCommandFirst() {
        #expect(Self.lines(LaptopVisual(mode: .racing, temperature: 50), duo: true) == ["321 0 50 ", "21 0 50 "])
        #expect(Self.lines(LaptopVisual(mode: .vivid, temperature: 50), vivo: true, duo: true) == ["102 0  ", "2 0  "])
        #expect(Self.lines(LaptopVisual(mode: .eReading, temperature: 0), vivo: true, duo: true) == ["211 0 2 0", "210 0 2 0"])
        #expect(Self.lines(LaptopVisual(mode: .eReading, temperature: 0), duo: true) == ["213 0 2 0", "212 0 2 0"])
        let g = Splendid.gamut(.sRGB, vivo: false)
        #expect(Splendid.lines(g.command, g.p1, g.p2, g.p3, duo: true) == ["201 0 51 ", "200 0 51 "])
        #expect(Splendid.gamut(.dciP3, vivo: true).p2 == 3 && Splendid.duoCommand(10, duo: true) == nil)
    }

    /// The tool's answer as G-Helper reads it; the owner's TUF answered with "CCTAPI_CUI return: 0" (2026-11-29).
    @Test func theToolsAnswerIsReadAsGHelperReadsIt() {
        #expect(Splendid.answer("HDRMode: 0 | CCTAPI_CUI return: 0", vivo: false) == .done)
        #expect(Splendid.answer("  \r\n", vivo: false) == .needsInit)
        #expect(Splendid.answer("", vivo: true) == .done)
        #expect(Splendid.answer("icm file not exist", vivo: true) == .needsInit)
        #expect(Splendid.answer("... return code: -1", vivo: false) == .refused)
        #expect(Splendid.answer("Visual is disabled", vivo: false) == .switchedOff)
    }

    /// At start nothing goes for Default at the neutral temperature, nor Disabled on Intel.
    @Test func theStartSkipsWhatGHelperSkips() {
        #expect(Splendid.skipsAtStart(.start, amd: false))
        #expect(!Splendid.skipsAtStart(LaptopVisual(mode: .standard, temperature: 30), amd: false))
        #expect(Splendid.skipsAtStart(LaptopVisual(mode: .disabled, temperature: 50), amd: false))
        #expect(!Splendid.skipsAtStart(LaptopVisual(mode: .disabled, temperature: 50), amd: true))
        #expect(!Splendid.skipsAtStart(LaptopVisual(mode: .vivid, temperature: 50), amd: false))
    }

    /// Gamuts come from ASUS's colour profiles' names: none without a profile, Native alone with the owner's
    /// (FX506HE's, measured 2026-11-29), and each space a name holds.
    @Test func gamutsComeFromTheProfilesNames() {
        #expect(LaptopGamut.offered(profileNames: ["ConfigInstaller.xml"]).isEmpty)
        #expect(LaptopGamut.offered(profileNames: ["Asus_Monochrome.icm", "FX506HE_8086_AE0D1521.icm"]) == [.native])
        #expect(LaptopGamut.offered(profileNames: ["G614_DCIP3.icm", "G614_sRGB.icm", "G614.icm"]) == [.native, .sRGB, .dciP3])
        #expect(LaptopGamut(gHelper: 51) == .sRGB && LaptopGamut(gHelper: 0) == .native && LaptopGamut(gHelper: 7) == nil)
    }

    /// The temperature is unused by Disabled, gaming Eyecare and the Vivobook Default and Vivid.
    @Test func onlySomeModesUseTheTemperature() {
        #expect(LaptopVisualMode.standard.usesTemperature(vivo: false) && !LaptopVisualMode.standard.usesTemperature(vivo: true))
        #expect(!LaptopVisualMode.disabled.usesTemperature(vivo: false) && !LaptopVisualMode.eyecare.usesTemperature(vivo: false))
        #expect(LaptopVisualMode.eyecare.usesTemperature(vivo: true) && LaptopVisualMode.eReading.usesTemperature(vivo: false))
    }

    /// Kept as "mode temperature [gamut]"; taken over from G-Helper's `visual` / `color_temp` / `gamut` (the owner's:
    /// 11 and 50, no gamut).
    @Test func theChoiceIsKeptAndTakenOverFromGHelper() throws {
        let v = LaptopVisual(mode: .eReading, temperature: 85, gamut: .displayP3)
        #expect(v.stored == "e-reading 85 display-p3" && LaptopVisual(stored: v.stored) == v)
        #expect(LaptopVisual(stored: "racing 15") == LaptopVisual(mode: .racing, temperature: 15))
        #expect(LaptopVisual(stored: "sepia 15") == nil && LaptopVisual(mode: .vivid, temperature: 150).temperature == 100)
        let owner = LaptopChoices(gHelperConfig: Data(#"{"visual": 11, "color_temp": 50, "charge_limit": 80}"#.utf8))
        #expect(owner.visual == .start)
        #expect(LaptopChoices(gHelperConfig: Data(#"{"visual": 21}"#.utf8)).visual == LaptopVisual(mode: .racing, temperature: 50))
        #expect(LaptopChoices(gHelperConfig: Data(#"{"visual": 99}"#.utf8)).visual == nil)
        var kept: [String: String] = [:]
        for (key, value) in LaptopChoices(visual: v).stored { kept[key] = value }
        #expect(kept == ["laptop-visual": "e-reading 85 display-p3"])
        #expect(LaptopChoices(stored: { kept[$0] }).visual == v)
        #expect(LaptopChoices().filled(from: owner).visual == .start)
    }
}
