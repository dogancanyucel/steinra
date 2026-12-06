import Foundation
import Testing
@testable import PulseCore

/// G-Helper's job on an ASUS laptop (T82): the driver's bytes, the firmware's values and what Steinra writes when.
@Suite struct WinLaptopTests {
    /// The bytes G-Helper's `CallMethod` sends: [method][8][device][value], little endian (PLAN.md, measured).
    @Test func aRequestIsTheMethodLengthDeviceAndValue() {
        #expect(AsusACPI.request(method: AsusACPI.devs, device: AsusACPI.batteryLimit, value: 80) ==
                [0x44, 0x45, 0x56, 0x53, 8, 0, 0, 0, 0x57, 0x00, 0x12, 0x00, 80, 0, 0, 0])
        #expect(AsusACPI.request(method: AsusACPI.dsts, device: AsusACPI.performanceMode).suffix(4) == [0, 0, 0, 0])
        #expect(AsusACPI.result([1, 0, 0, 0, 9, 9]) == 1)
        #expect(AsusACPI.result([0x03, 0x00, 0x01, 0x00]) == 0x0001_0003)
        #expect(AsusACPI.result([1, 0]) == nil)
    }

    /// The statuses measured on the owner's laptop: present ones carry bit 16, absent ones do not.
    @Test func presenceIsTheFirmwaresBit16() {
        #expect(AsusACPI.isPresent(0x0001_0003))   // PerformanceMode
        #expect(AsusACPI.isPresent(0x0009_0000))   // BatteryLimit, no value
        #expect(!AsusACPI.isPresent(0))            // GPUMux
        #expect(!AsusACPI.isPresent(1))            // fan curves: error 1
        #expect(!AsusACPI.isPresent(0xFFFF_FFFE))  // G-Helper's -2: the call failed
        #expect(AsusACPI.accepted(1) && !AsusACPI.accepted(0) && !AsusACPI.accepted(nil))
    }

    /// G-Helper's numbers: Balanced 0, Turbo 1, Silent 2; a VivoBook swaps Turbo and Silent.
    @Test func modesTakeTheFirmwaresValues() {
        #expect(LaptopMode.allCases == [.silent, .balanced, .turbo])
        #expect(LaptopMode.allCases.map { $0.acpiValue(vivoBook: false) } == [2, 0, 1])
        #expect(LaptopMode.allCases.map { $0.acpiValue(vivoBook: true) } == [1, 0, 2])
        #expect(LaptopMode(gHelper: 0) == .balanced && LaptopMode(gHelper: 1) == .turbo && LaptopMode(gHelper: 2) == .silent)
        #expect(LaptopMode(gHelper: 3) == nil && LaptopMode(gHelper: -1) == nil)
        // Windows' three power mode overlays, each a GUID and all different.
        #expect(Set(LaptopMode.allCases.map(\.overlay)).count == 3)
        #expect(LaptopMode.turbo.overlay == "ded574b5-45a0-4f42-8737-46345c09c238")
    }

    @Test func theChargeLimitStepsByFiveInsideFortyToHundred() {
        #expect(LaptopChargeLimit.stepped(80, up: true) == 85)
        #expect(LaptopChargeLimit.stepped(80, up: false) == 75)
        #expect(LaptopChargeLimit.stepped(81, up: true) == 85)
        #expect(LaptopChargeLimit.stepped(81, up: false) == 80)
        #expect(LaptopChargeLimit.stepped(100, up: true) == 100)
        #expect(LaptopChargeLimit.stepped(40, up: false) == 40)
        #expect(!LaptopChargeLimit.isValid(39) && !LaptopChargeLimit.isValid(101) && LaptopChargeLimit.isValid(40))
        // A stored limit out of range is no choice at all, never sent.
        #expect(LaptopChoices(chargeLimit: 20).chargeLimit == nil)
    }

    /// The owner's G-Helper config as it stood on 2026-11-29 (the fields read; the rest of his file left out).
    @Test func gHelpersChoicesAreTakenOver() {
        let config = Data(#"{"performance_mode": 1, "performance_1": 1, "performance_0": 2, "charge_limit": 80, "gpu_mode": 1}"#.utf8)
        #expect(LaptopChoices(gHelperConfig: config) == LaptopChoices(modeOnPower: .turbo, modeOnBattery: .silent, chargeLimit: 80, gpu: .standard))
        // A custom mode (3) or a missing key is left unchosen, never guessed as Balanced.
        let custom = Data(#"{"performance_1": 3, "charge_limit": 60}"#.utf8)
        #expect(LaptopChoices(gHelperConfig: custom) == LaptopChoices(chargeLimit: 60))
        #expect(LaptopChoices(gHelperConfig: nil).isEmpty)
        #expect(LaptopChoices(gHelperConfig: Data("not json".utf8)).isEmpty)
        #expect(LaptopChoices(gHelperConfig: Data("[1, 2]".utf8)).isEmpty)
    }

    @Test func storedChoicesComeBackAndUnchosenPartsWriteNothing() {
        let choices = LaptopChoices(modeOnPower: .turbo, modeOnBattery: .silent, chargeLimit: 80)
        let file = Dictionary(uniqueKeysWithValues: choices.stored)
        #expect(LaptopChoices(stored: { file[$0] }) == choices)
        #expect(LaptopChoices(modeOnBattery: .balanced).stored.map(\.0) == [LaptopChoices.modeOnBatteryKey])
        #expect(LaptopChoices().stored.isEmpty)
        // A hand-edited or older file: an unknown mode or a bad number is no choice.
        let odd = ["laptop-mode-power": "ludicrous", "laptop-charge-limit": "eighty"]
        #expect(LaptopChoices(stored: { odd[$0] }).isEmpty)
    }

    @Test func thePlanWritesTheModeOfThePowerSourceInForce() {
        var choices = LaptopChoices(modeOnPower: .turbo, modeOnBattery: .silent, chargeLimit: 80)
        #expect(choices.plan(pluggedIn: true, batterySaver: false) ==
                LaptopPlan(mode: .turbo, overlay: LaptopMode.turbo.overlay, chargeLimit: 80))
        #expect(choices.plan(pluggedIn: false, batterySaver: false).mode == .silent)
        // Battery Saver owns Windows' overlay: the firmware still gets the mode.
        #expect(choices.plan(pluggedIn: false, batterySaver: true) == LaptopPlan(mode: .silent, overlay: nil, chargeLimit: 80))
        // Windows does not know the source: no mode, since either could be wrong; the limit holds either way.
        #expect(choices.plan(pluggedIn: nil, batterySaver: false) == LaptopPlan(mode: nil, overlay: nil, chargeLimit: 80))
        choices.setMode(.balanced, pluggedIn: false)
        #expect(choices.modeOnBattery == .balanced && choices.modeOnPower == .turbo)
        // Nothing chosen: nothing written.
        #expect(LaptopChoices().plan(pluggedIn: true, batterySaver: false) == LaptopPlan(mode: nil, overlay: nil, chargeLimit: nil))
    }

    /// The owner's laptop answered GPU Eco 0x00010000 (Standard), GPUMux 0 (no MUX), display ports 0x00010040 (none
    /// in use); the VivoBook IDs 0xFFFFF82F (absent).
    @Test func gpuStatusesReadAsMeasured() {
        #expect(AsusACPI.ecoOn(0x0001_0000) == false)
        #expect(AsusACPI.ecoOn(0x0001_0001) == true)
        #expect(AsusACPI.ecoOn(0) == nil && AsusACPI.ecoOn(0xFFFF_F82F) == nil)
        #expect(AsusACPI.externalDisplay(0x0001_0040) == false)
        #expect(AsusACPI.externalDisplay(0x0001_0044) == true)   // port 3 exists and is in use
        #expect(AsusACPI.externalDisplay(0x0001_0004) == false)  // "in use" on a port that does not exist
        #expect(AsusACPI.externalDisplay(0xFFFF_F82F) == nil)
    }

    @Test func gpuChoicesFollowGHelperAndThePowerSource() {
        #expect(LaptopGPU(gHelperMode: 1, auto: 0) == .standard)
        #expect(LaptopGPU(gHelperMode: 0, auto: nil) == .eco)
        #expect(LaptopGPU(gHelperMode: 1, auto: 1) == .optimized)
        #expect(LaptopGPU(gHelperMode: 2, auto: 0) == nil && LaptopGPU(gHelperMode: nil, auto: nil) == nil)
        #expect(LaptopGPU.eco.wantsEco(pluggedIn: true) == true && LaptopGPU.standard.wantsEco(pluggedIn: false) == false)
        #expect(LaptopGPU.optimized.wantsEco(pluggedIn: false) == true && LaptopGPU.optimized.wantsEco(pluggedIn: true) == false)
        #expect(LaptopGPU.optimized.wantsEco(pluggedIn: nil) == nil)
        // Only Optimized is written by itself; Eco and Standard stay as the firmware keeps them.
        #expect(LaptopChoices(gpu: .optimized).plan(pluggedIn: false, batterySaver: false).gpuEco == true)
        #expect(LaptopChoices(gpu: .optimized).plan(pluggedIn: true, batterySaver: true).gpuEco == false)
        #expect(LaptopChoices(gpu: .optimized).plan(pluggedIn: nil, batterySaver: false).gpuEco == nil)
        #expect(LaptopChoices(gpu: .eco).plan(pluggedIn: false, batterySaver: false).gpuEco == nil)
        let stored = Dictionary(uniqueKeysWithValues: LaptopChoices(gpu: .optimized).stored)
        #expect(stored == [LaptopChoices.gpuKey: "optimized"] && LaptopChoices(stored: { stored[$0] }).gpu == .optimized)
    }

    /// The owner's panel offered 24-144 Hz at 1920 x 1080 (2026-11-29); a 60 Hz-only panel or one without 60 gets no row.
    @Test func theScreenRowOffersSixtyAndTheHighestRate() {
        #expect(LaptopScreen.highRate(offered: [100, 120, 144, 24, 30, 48, 60, 75]) == 144)
        #expect(LaptopScreen.highRate(offered: [60, 48]) == nil)
        #expect(LaptopScreen.highRate(offered: [50, 100]) == nil)
        #expect(LaptopScreen.highRate(offered: []) == nil)
        #expect(LaptopScreen.allCases == [.low, .high, .auto])
        #expect(LaptopScreen.allCases.map { $0.rate(pluggedIn: true, highRate: 144) } == [60, 144, 144])
        #expect(LaptopScreen.allCases.map { $0.rate(pluggedIn: false, highRate: 144) } == [60, 144, 60])
        #expect(LaptopScreen.auto.rate(pluggedIn: nil, highRate: 144) == nil && LaptopScreen.low.rate(pluggedIn: nil, highRate: 144) == 60)
        #expect(LaptopScreen.allCases.map { $0.overdrive(pluggedIn: true) } == [false, true, true])
        #expect(LaptopScreen.auto.overdrive(pluggedIn: false) == false && LaptopScreen.auto.overdrive(pluggedIn: nil) == nil)
        // The shown pill: Auto while chosen, else the rate in force; a rate set in Windows' Settings shows none.
        #expect(LaptopScreen.shown(choice: .auto, rate: 60, highRate: 144) == .auto)
        #expect(LaptopScreen.shown(choice: .high, rate: 60, highRate: 144) == .low)
        #expect(LaptopScreen.shown(choice: nil, rate: 144, highRate: 144) == .high)
        #expect(LaptopScreen.shown(choice: .low, rate: 120, highRate: 144) == nil)
        #expect(LaptopScreen.shown(choice: nil, rate: nil, highRate: 144) == nil)
        // Overdrive support as measured: 0x00010000 (value 0) has none; value 1 has it; absent has none.
        #expect(!AsusACPI.overdriveSupported(0x0001_0000) && AsusACPI.overdriveSupported(0x0001_0001))
        #expect(!AsusACPI.overdriveSupported(0xFFFF_FFFE))
    }

    /// Only Auto is written by itself, and only with an internal screen in use and a known power source.
    @Test func thePlanWritesTheScreenRateOnlyForAuto() {
        let auto = LaptopChoices(screen: .auto)
        #expect(auto.plan(pluggedIn: true, batterySaver: false, highRate: 144).screenRate == 144)
        #expect(auto.plan(pluggedIn: true, batterySaver: false, highRate: 144).overdrive == true)
        #expect(auto.plan(pluggedIn: false, batterySaver: true, highRate: 144).screenRate == 60)
        #expect(auto.plan(pluggedIn: false, batterySaver: false, highRate: 144).overdrive == false)
        #expect(auto.plan(pluggedIn: nil, batterySaver: false, highRate: 144).screenRate == nil)
        #expect(auto.plan(pluggedIn: nil, batterySaver: false, highRate: 144).overdrive == nil)
        // The lid shut on a desk display: no internal screen, no rate.
        #expect(auto.plan(pluggedIn: true, batterySaver: false, highRate: nil).screenRate == nil)
        #expect(auto.plan(pluggedIn: true, batterySaver: false, highRate: nil).overdrive == nil)
        // A fixed rate stays as Windows keeps it.
        #expect(LaptopChoices(screen: .high).plan(pluggedIn: false, batterySaver: false, highRate: 144).screenRate == nil)
        #expect(LaptopChoices(screen: .low).plan(pluggedIn: true, batterySaver: false, highRate: 144).overdrive == nil)
        let stored = Dictionary(uniqueKeysWithValues: auto.stored)
        #expect(stored == [LaptopChoices.screenKey: "auto"] && LaptopChoices(stored: { stored[$0] }) == auto)
        #expect(LaptopChoices(stored: { $0 == LaptopChoices.screenKey ? "90" : nil }).isEmpty)
    }

    /// The keyboard light as measured: 0x81 written for low read back 0x00050001, 0x83 for high 0x00050003.
    @Test func theKeyboardLightTakesFourLevels() {
        #expect(LaptopKeyboard.allCases.map(\.acpiValue) == [0x80, 0x81, 0x82, 0x83])
        #expect(LaptopKeyboard(status: 0x0005_0003) == .high && LaptopKeyboard(status: 0x0005_0001) == .low)
        #expect(LaptopKeyboard(status: 0x0005_0000) == .off)
        #expect(LaptopKeyboard(status: 0x0005_0004) == nil && LaptopKeyboard(status: 0) == nil && LaptopKeyboard(status: 0xFFFF_FFFE) == nil)
        #expect(LaptopKeyboard(level: 3) == .high && LaptopKeyboard(level: 4) == nil && LaptopKeyboard(level: -1) == nil)
        // One level per power source; the plan writes the one in force, none while the source is unknown.
        var choices = LaptopChoices(keyboardOnPower: .high, keyboardOnBattery: .off)
        #expect(choices.plan(pluggedIn: true, batterySaver: false).keyboard == .high)
        #expect(choices.plan(pluggedIn: false, batterySaver: true).keyboard == .off)
        #expect(choices.plan(pluggedIn: nil, batterySaver: false).keyboard == nil)
        choices.setKeyboard(.medium, pluggedIn: false)
        #expect(choices.keyboardOnBattery == .medium && choices.keyboardOnPower == .high)
        #expect(LaptopChoices().plan(pluggedIn: true, batterySaver: false).keyboard == nil)
        let stored = Dictionary(uniqueKeysWithValues: choices.stored)
        #expect(stored[LaptopChoices.keyboardOnBatteryKey] == "medium" && LaptopChoices(stored: { stored[$0] }) == choices)
        // G-Helper's names are the wrong way round: `keyboard_brightness` is mains power, `_ac` is battery. The owner's
        // config on 2026-11-29: 3 and 0. A level past 3 or a missing key is no choice.
        #expect(LaptopChoices(gHelperConfig: Data(#"{"keyboard_brightness": 3, "keyboard_brightness_ac": 0}"#.utf8)) ==
                LaptopChoices(keyboardOnPower: .high, keyboardOnBattery: .off))
        #expect(LaptopChoices(gHelperConfig: Data(#"{"keyboard_brightness": 7}"#.utf8)).isEmpty)
        #expect(LaptopChoices(keyboardOnPower: .low).filled(from: LaptopChoices(keyboardOnPower: .high, keyboardOnBattery: .off)) ==
                LaptopChoices(keyboardOnPower: .low, keyboardOnBattery: .off))
    }

    /// The TUF lighting write is G-Helper's: [0xB4, effect, R, G, B, speed] after the device, length 4 + 6.
    @Test func theKeyboardLightingIsSixBytesAfterTheDevice() {
        let red = LaptopLighting(effect: .breathe, colour: 0xFF0000, speed: .fast)
        #expect(red.bytes() == [0xB4, 1, 0xFF, 0, 0, 0xF5])
        #expect(red.bytes(first: false).first == 0xB3)
        #expect(LaptopLighting.start.bytes() == [0xB4, 0, 0xFF, 0xFF, 0xFF, 0xEB])
        #expect(AsusACPI.request(method: AsusACPI.devs, device: AsusACPI.keyboardRGB, bytes: LaptopLighting.start.bytes()) ==
                [0x44, 0x45, 0x56, 0x53, 10, 0, 0, 0, 0x56, 0x00, 0x10, 0x00, 0xB4, 0, 0xFF, 0xFF, 0xFF, 0xEB])
        #expect(LaptopEffect.allCases.map(\.acpiValue) == [0, 1, 2, 10, 24])
        #expect(LaptopSpeed.allCases.map(\.acpiValue) == [0xE1, 0xEB, 0xF5])
        #expect(!LaptopEffect.cycle.usesColour && LaptopEffect.strobe.usesColour)
        #expect(!LaptopEffect.staticColour.usesSpeed && LaptopEffect.cycle.usesSpeed)
        // Stored and read back; anything else is no choice.
        #expect(LaptopLighting(stored: red.stored) == red && red.stored == "breathe ff0000 fast ffffff")
        #expect(LaptopLighting(stored: "static fff fast") == nil && LaptopLighting(stored: "rainbow ff0000 fast") == nil)
        #expect(LaptopLighting(stored: "") == nil)
        let choices = LaptopChoices(lighting: red)
        let file = Dictionary(uniqueKeysWithValues: choices.stored)
        #expect(LaptopChoices(stored: { file[$0] }) == choices)
        #expect(choices.plan(pluggedIn: nil, batterySaver: false).lighting == red)
        #expect(LaptopChoices().plan(pluggedIn: true, batterySaver: false).lighting == nil)
    }

    /// When the keyboard is lit is G-Helper's word to 0x00100057: 0xBD, awake always, each state's bits, the keep bit.
    @Test func theKeyboardsLitStatesAreGHelpersWord() {
        #expect(LaptopLightPower.start.word() == 0x00FF_01BD)
        #expect(LaptopLightPower(boot: false, sleep: false, shutdown: false).word() == 0x000C_01BD)
        #expect(LaptopLightPower(boot: false, sleep: false, shutdown: false).word(save: false) == 0x000C_00BD)
        #expect(LaptopLightPower(boot: true, sleep: false, shutdown: false).word() == 0x000F_01BD)
        #expect(LaptopLightPower(boot: false, sleep: true, shutdown: false).word() == 0x003C_01BD)
        #expect(LaptopLightPower(boot: false, sleep: false, shutdown: true).word() == 0x00CC_01BD)
        #expect(AsusACPI.request(method: AsusACPI.devs, device: AsusACPI.keyboardState, value: LaptopLightPower.start.word()) ==
                [0x44, 0x45, 0x56, 0x53, 8, 0, 0, 0, 0x57, 0x00, 0x10, 0x00, 0xBD, 0x01, 0xFF, 0x00])
        // Stored and read back; anything else is no choice.
        let sleepDark = LaptopLightPower(boot: true, sleep: false, shutdown: true)
        #expect(sleepDark.stored == "101" && LaptopLightPower(stored: "101") == sleepDark)
        #expect(LaptopLightPower(stored: "11") == nil && LaptopLightPower(stored: "1a1") == nil && LaptopLightPower(stored: "") == nil)
        let choices = LaptopChoices(lightPower: sleepDark)
        let file = Dictionary(uniqueKeysWithValues: choices.stored)
        #expect(LaptopChoices(stored: { file[$0] }) == choices)
        #expect(choices.plan(pluggedIn: nil, batterySaver: false).lightPower == sleepDark)
        #expect(LaptopChoices().plan(pluggedIn: true, batterySaver: false).lightPower == nil)
    }

    /// G-Helper lights each state unless its key is 0; a config naming none of them takes nothing over (the owner's
    /// config named none, so Steinra writes nothing until he picks).
    @Test func gHelpersLitStatesAreTakenOnlyWhenNamed() {
        #expect(LaptopChoices(gHelperConfig: Data(#"{"keyboard_sleep": 0}"#.utf8)).lightPower ==
                LaptopLightPower(boot: true, sleep: false, shutdown: true))
        #expect(LaptopChoices(gHelperConfig: Data(#"{"keyboard_boot": 1, "keyboard_shutdown": 0}"#.utf8)).lightPower ==
                LaptopLightPower(boot: true, sleep: true, shutdown: false))
        #expect(LaptopChoices(gHelperConfig: Data(#"{"keyboard_brightness": 3, "keyboard_brightness_ac": 0, "aura_color": -1}"#.utf8)).lightPower == nil)
        #expect(LaptopChoices(lightPower: .start).filled(from: LaptopChoices(lightPower: LaptopLightPower(stored: "000"))).lightPower == .start)
    }

    /// G-Helper's aura keys read as G-Helper reads them; the owner's config held only `aura_color` -1 (white).
    @Test func gHelpersLightingIsTakenAsItShowedIt() {
        #expect(LaptopChoices(gHelperConfig: Data(#"{"aura_color": -1}"#.utf8)).lighting == .start)
        #expect(LaptopLighting(gHelperMode: 10, colour: 0xFF00FF00 - 0x1_0000_0000, speed: 2) ==
                LaptopLighting(effect: .strobe, colour: 0x00FF00, speed: .fast))
        #expect(LaptopLighting(gHelperMode: 1, colour: nil, speed: 7) == LaptopLighting(effect: .breathe, colour: 0xFFFFFF, speed: .normal))
        // One of G-Helper's own effects (heat map 20) or no aura key at all: nothing taken.
        #expect(LaptopLighting(gHelperMode: 20, colour: -1, speed: 1) == nil)
        #expect(LaptopLighting(gHelperMode: nil, colour: nil, speed: nil) == nil)
    }

    /// G-Helper's parts fill only what Steinra never chose: a part added later is taken over though others were chosen.
    @Test func gHelperFillsOnlyThePartsNeverChosen() {
        let gHelper = LaptopChoices(modeOnPower: .turbo, modeOnBattery: .silent, chargeLimit: 80, gpu: .standard, screen: .auto)
        let mine = LaptopChoices(modeOnPower: .balanced, chargeLimit: 60, gpu: .eco)
        #expect(mine.filled(from: gHelper) ==
                LaptopChoices(modeOnPower: .balanced, modeOnBattery: .silent, chargeLimit: 60, gpu: .eco, screen: .auto))
        #expect(LaptopChoices().filled(from: gHelper) == gHelper)
        #expect(mine.filled(from: LaptopChoices()) == mine)
        // Auto in G-Helper is taken; a fixed rate there (screen_auto 0 or missing) is not.
        #expect(LaptopChoices(gHelperConfig: Data(#"{"screen_auto": 1}"#.utf8)) == LaptopChoices(screen: .auto))
        #expect(LaptopChoices(gHelperConfig: Data(#"{"screen_auto": 0, "frequency": 144}"#.utf8)).isEmpty)
    }

    /// Turning the separate GPU off: a pick asks when it is busy, its use is unknown or a display hangs off it;
    /// Optimized's own switch waits only on a known busy GPU or a display.
    @Test func turningTheGPUOffAsksOrWaits() {
        #expect(LaptopGPU.utilization(nvidiaSMI: "13\r\n") == 13)
        #expect(LaptopGPU.utilization(nvidiaSMI: " 0\n") == 0)
        #expect(LaptopGPU.utilization(nvidiaSMI: "No devices were found\n") == nil)
        #expect(LaptopGPU.utilization(nvidiaSMI: "") == nil)
        #expect(LaptopGPU.busy(13, 40) == true && LaptopGPU.busy(13, 5) == false && LaptopGPU.busy(0, 0) == false)
        #expect(LaptopGPU.busy(nil, 50) == nil && LaptopGPU.busy(50, nil) == nil)
        #expect(!LaptopGPU.asksFirst(busy: false, externalDisplay: false))
        #expect(!LaptopGPU.asksFirst(busy: false, externalDisplay: nil))
        #expect(LaptopGPU.asksFirst(busy: true, externalDisplay: false))
        #expect(LaptopGPU.asksFirst(busy: nil, externalDisplay: false))
        #expect(LaptopGPU.asksFirst(busy: false, externalDisplay: true))
        #expect(LaptopGPU.waitsForEco(busy: true, externalDisplay: nil))
        #expect(LaptopGPU.waitsForEco(busy: false, externalDisplay: true))
        #expect(!LaptopGPU.waitsForEco(busy: nil, externalDisplay: nil))
        #expect(!LaptopGPU.waitsForEco(busy: false, externalDisplay: false))
    }

    /// Optimized's switch to Eco on unplugging takes the 1.2 s busy check and the firmware's half second; the charger
    /// going back in meanwhile was dropped, leaving the GPU off on mains power until the next change (T113 part 11).
    @Test func aPowerChangeDuringAGPUSwitchIsFollowedWhenItEnds() {
        let optimized = LaptopGPU.optimized
        // Unplugged: the switch aimed at Eco; plugged back in before it ended: Standard next.
        #expect(LaptopGPU.next(target: true, wanted: optimized.wantsEco(pluggedIn: true)) == false)
        // Plugged in: the switch aimed at Standard; unplugged before it ended: Eco next.
        #expect(LaptopGPU.next(target: false, wanted: optimized.wantsEco(pluggedIn: false)) == true)
        // No change: nothing more, so a refused write or a cancelled question is not repeated.
        #expect(LaptopGPU.next(target: true, wanted: optimized.wantsEco(pluggedIn: false)) == nil)
        #expect(LaptopGPU.next(target: true, wanted: LaptopGPU.eco.wantsEco(pluggedIn: true)) == nil)
        // Windows does not know the source: nothing, as the plan writes nothing then.
        #expect(LaptopGPU.next(target: false, wanted: optimized.wantsEco(pluggedIn: nil)) == nil)
    }
}
