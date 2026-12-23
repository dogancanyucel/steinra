// ASUS's Splendid tool on this laptop (T82 part 4d): found beside the ATKWMIACPIIO driver and run as G-Helper's
// `VisualControl.RunSplendid` runs it (seerge/g-helper, GPL-3.0, Copyright (c) Serge), with its folder as the working
// folder and its output read back. The command lines and the reading of the answer are `Splendid` in PulseCore.
// Measured on the owner's TUF FX506HE 2026-11-29 without administrator rights: 220-730 ms a command, every mode taken.
import Foundation
import PulseCore
import WinSDK

/// What the visual mode card needs to know about this laptop, read once at start.
public struct SplendidFacts: Equatable, Sendable {
    /// The tool's full path and its folder.
    public var exe: String
    public var folder: String
    public var vivo: Bool
    public var duo: Bool
    /// An OLED screen (G-Helper's `IsOLED`): the flicker-free dimming card is shown.
    public var oled: Bool
    public var amd: Bool
    /// Whether ASUS's grey profile for E-Reading is installed.
    public var eReading: Bool
    /// The gamuts ASUS's colour profiles offer (none, or Native and one or more).
    public var gamuts: [LaptopGamut]

    public init(exe: String, folder: String, vivo: Bool, duo: Bool, oled: Bool = false, amd: Bool, eReading: Bool, gamuts: [LaptopGamut]) {
        self.exe = exe
        self.folder = folder
        self.vivo = vivo
        self.duo = duo
        self.oled = oled
        self.amd = amd
        self.eReading = eReading
        self.gamuts = gamuts
    }

    public var modes: [LaptopVisualMode] { LaptopVisualMode.offered(vivo: vivo, eReading: eReading) }
}

/// What a write came to.
public enum SplendidOutcome: Equatable, Sendable {
    case taken
    /// The tool refused or could not be run; Default was put back where G-Helper puts it back.
    case refused
    /// Windows' HDR (or its automatic colour management) is on, or the laptop's own screen is off: G-Helper writes
    /// nothing then, as ASUS's tuning would fight Windows' colours.
    case skipped
}

public enum SplendidTool {
    /// The tool and the laptop's facts; nil on a laptop without ASUS's driver or without the tool beside it. The
    /// driver's folder is read from its service entry (no WMI started), whose `\SystemRoot` is Windows' folder.
    public static func find() -> SplendidFacts? {
        guard let image = Registry.values(HKEY_LOCAL_MACHINE, #"SYSTEM\CurrentControlSet\Services\ATKWMIACPIIO"#)?
            .first(where: { $0.name == "ImagePath" })?.text else { return nil }  // not words: a service entry
        let windows = environmentValue("SystemRoot") ?? #"C:\Windows"#
        guard let exe = toolPath(image: image, windows: windows), FileManager.default.fileExists(atPath: exe) else { return nil }
        let folder = (exe as NSString).deletingLastPathComponent
        let model = MachineFacts.model() ?? ""
        let vivo = Splendid.isVivo(model)
        let data = environmentValue("ProgramData") ?? #"C:\ProgramData"#
        let profiles = data + #"\"# + (vivo ? Splendid.vivoFolder : Splendid.gameVisualFolder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: profiles)) ?? []
        let oled = LaptopDimming.isOLED(model: model, pixelRefresh: pixelRefreshOn())
        return SplendidFacts(exe: exe, folder: folder, vivo: vivo, duo: Splendid.isDuo(model), oled: oled, amd: MachineFacts.isAMD(),
                             eReading: names.contains(Splendid.greyProfile), gamuts: LaptopGamut.offered(profileNames: names))
    }

    /// ASUS's tool beside its driver, from the service entry's `ImagePath`; nil when that gives no full path: a form not
    /// read here would leave a relative one, which starts a tool from Steinra's current folder (T202, G6-11).
    static func toolPath(image: String, windows: String) -> String? {
        var path = image
        if path.lowercased().hasPrefix(#"\systemroot\"#) { path = windows + path.dropFirst(#"\SystemRoot"#.count) }
        else if path.lowercased().hasPrefix(#"system32\"#) { path = windows + #"\"# + path }
        else if path.hasPrefix(#"\??\"#) { path = String(path.dropFirst(4)) }
        let exe = (path as NSString).deletingLastPathComponent + #"\"# + Splendid.exe
        return WinDiskRules.isPlainPath(exe) ? exe : nil
    }

    /// Whether ASUS's tuning would be skipped now: HDR or automatic colour management on the laptop's screen, or the
    /// laptop's screen off (G-Helper's checks before `RunSplendid`).
    public static func shouldSkip() -> Bool {
        InternalScreens.find() == nil || InternalScreens.advancedColourOn()
    }

    /// One `RunSplendid`: the Duo screen's line first, then the command's; the answer to the command's line. A tool
    /// that cannot be started or runs past 10 s reads as refused.
    static func run(_ c: (command: Int, p1: Int, p2: Int?, p3: Int?), _ facts: SplendidFacts) -> Splendid.Answer {
        var answer = Splendid.Answer.refused
        for line in Splendid.lines(c.command, c.p1, c.p2, c.p3, duo: facts.duo) {
            answer = runLine(line, facts)
        }
        return answer
    }

    static func runLine(_ line: String, _ facts: SplendidFacts) -> Splendid.Answer {
        guard case .success(let result) = InstalledApps.captured(facts.exe, line, tool: Splendid.exe, seconds: 10, folder: facts.folder) else {
            return .refused
        }
        return Splendid.answer(result.output, vivo: facts.vivo)
    }

    /// The init command has gone once since Steinra started (G-Helper's `_init`).
    final class Once: @unchecked Sendable {
        let lock = NSLock()
        var initSent = false
        func take() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if initSent { return false }
            initSent = true
            return true
        }
    }
    static let once = Once()

    /// After a command: a refusal puts Default (or the default gamut) back; a tool asking for its init gets it once,
    /// then the command again (with 0 first, as G-Helper sends it again); ASUS's switched-off visual switch is turned on
    /// first. Runs the tool, so it is called off the window's thread.
    static func settle(_ answer: Splendid.Answer, _ c: (command: Int, p1: Int, p2: Int?, p3: Int?),
                       revert: (command: Int, p1: Int, p2: Int?, p3: Int?), _ facts: SplendidFacts) -> SplendidOutcome {
        var answer = answer
        if answer == .switchedOff {
            turnVisualOn()
            answer = .needsInit
        }
        switch answer {
        case .done: return .taken
        case .refused:
            _ = run(revert, facts)
            return .refused
        case .needsInit, .switchedOff:
            guard once.take() else { return .taken }  // G-Helper goes on as if taken
            _ = runLine(Splendid.initLine, facts)
            return run((c.command, 0, c.p2, c.p3), facts) == .refused ? .refused : .taken
        }
    }

    /// Writes the mode and temperature (G-Helper's `SetVisual`).
    public static func setVisual(_ v: LaptopVisual, _ facts: SplendidFacts) -> SplendidOutcome {
        if shouldSkip() { return .skipped }
        let c = Splendid.visual(v, vivo: facts.vivo, duo: facts.duo)
        return settle(run(c, facts), c, revert: Splendid.visual(.start, vivo: false, duo: false), facts)
    }

    /// Writes the gamut (G-Helper's `SetGamut`); a refusal puts the default gamut back.
    public static func setGamut(_ gamut: LaptopGamut, _ facts: SplendidFacts) -> SplendidOutcome {
        if shouldSkip() { return .skipped }
        let c = Splendid.gamut(gamut, vivo: facts.vivo)
        return settle(run(c, facts), c, revert: Splendid.gamut(.native, vivo: facts.vivo), facts)
    }

    /// Writes the flicker-free dimming percent (G-Helper's brightness timer). Skipped only while the laptop's screen is
    /// off, as G-Helper's `RunSplendid` checks; HDR does not stop it (G-Helper checks HDR for the visual mode alone). A
    /// first answer other than taken gets G-Helper's two init lines once since start, then the command again; nothing is
    /// put back on a refusal, as G-Helper puts nothing back.
    public static func setDimming(_ percent: Int, _ facts: SplendidFacts) -> SplendidOutcome {
        if InternalScreens.find() == nil { return .skipped }
        let c = Splendid.dimming(percent, vivo: facts.vivo)
        var answer = run(c, facts)
        if answer == .done { return .taken }
        if answer == .switchedOff { turnVisualOn() }
        if once.take() {
            for line in Splendid.dimmingInitLines { _ = runLine(line, facts) }
            answer = run(c, facts)
        }
        return answer == .refused ? .refused : .taken
    }

    /// ASUS's OLED Care pixel refresh is on (`HKLM\SOFTWARE\ASUS\OLEDCare` `EnablePixelRefresh` not 0): G-Helper takes the
    /// laptop for an OLED one whatever its model name.
    static func pixelRefreshOn() -> Bool {
        guard let value = Registry.values(HKEY_LOCAL_MACHINE, #"SOFTWARE\ASUS\OLEDCare"#)?  // not words: a registry key
            .first(where: { $0.name == "EnablePixelRefresh" }) else { return false }  // not words: a registry value
        if let text = value.text { return (Int(text.trimmingCharacters(in: .whitespaces)) ?? 0) != 0 }
        return value.bytes?.contains { $0 != 0 } ?? false
    }

    /// ASUS's own "visual on" switch, which the tool reports off ("Visual is disabled"): G-Helper sets it to 1.
    static func turnVisualOn() {
        var on: UInt32 = 1
        _ = withWide(#"Software\ASUS\ARMOURY CRATE Service\GameVisual"#) { k in withWide("ActiveGVStatus") { n in  // not words: a registry key
            RegSetKeyValueW(HKEY_CURRENT_USER, k, n, DWORD(REG_DWORD), &on, DWORD(MemoryLayout<UInt32>.size))
        }}
    }
}
