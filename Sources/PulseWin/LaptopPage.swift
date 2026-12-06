// Laptop: G-Helper's job on the owner's ASUS laptop (T82; owner 2026-11-29, DECISIONS "T51 G-Helper's job"), a page of
// Windows' own after the Mac's pages, shown only when the ASUS firmware answers. Mode (Silent / Balanced / Turbo, one
// kept for mains power and one for battery, as G-Helper keeps them), GPU mode (Eco / Standard / Optimized), the screen's
// refresh rate (60 Hz / the highest / Auto), the screen's visual mode (LaptopVisualCard.swift), the keyboard light (a level for each power source), the keyboard's colour
// (effect, colour, speed) and whether it is lit at startup, asleep and shut down (LaptopLightingCard.swift), and the
// battery charge limit. Steinra takes over from G-Helper: each part
// it never chose starts from his G-Helper choice; it writes them at start, on a power-source change and after sleep;
// the page says so while G-Helper still runs. The driver calls: Sources/PulseWinProbes/AsusLaptop.swift; the screen's:
// Sources/PulseWinProbes/InternalScreen.swift.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The laptop's firmware, read once at start; nil on any other machine (no page, no preview row).
nonisolated(unsafe) var laptopModel: AsusModel?
nonisolated(unsafe) var laptopChoices = LaptopChoices()
/// The power source the choices were last written for: a change re-writes them (`watchLaptopPower`).
nonisolated(unsafe) var laptopPluggedIn: Bool?
nonisolated(unsafe) var gHelperRunning = false
/// The last write's answer: the page shows the refusal until a write is taken.
nonisolated(unsafe) var laptopRefused = false
/// GPU Eco as the firmware said last; nil before the first read or on a laptop without it.
nonisolated(unsafe) var gpuEcoNow: Bool?
/// A GPU switch (its check, its question or the firmware's write) is under way: the GPU pills wait.
nonisolated(unsafe) var gpuSwitching = false
/// The Eco state the running switch aims at; `endGPUSwitch` holds it against the want when the switch ends.
nonisolated(unsafe) var gpuTarget: Bool?
/// Since when Optimized's own switch to Eco waits for the separate GPU to be free (GetTickCount64 ms); tried each minute.
nonisolated(unsafe) var gpuWaitingSince: UInt64?
/// The internal screen as last read (start, a display change, the page shown); nil while it is off or absent: no row.
nonisolated(unsafe) var laptopScreen: InternalScreen?
/// The keyboard light's level as the firmware said last (start, a write, the page's 5 s look): the shown pill, so a
/// level changed elsewhere (the keyboard's own keys, G-Helper) shows as it is.
nonisolated(unsafe) var keyboardNow: LaptopKeyboard?

/// The level shown picked: the TUF firmware's answer, or on a laptop whose level goes only over USB (which reports
/// none back, T82 4f) the level kept for the power source in force.
var shownKeyboard: LaptopKeyboard? {
    guard let model = laptopModel else { return nil }
    if model.hasKeyboardLight { return keyboardNow }
    return model.canSetKeyboardLight ? laptopChoices.keyboard(pluggedIn: laptopPluggedIn ?? true) : nil
}

/// A GPU or visual-mode worker's news, taken on the strip's thread (`takeLaptopNews`).
enum LaptopNews {
    case checked(busy: Bool?, externalDisplay: Bool?, automatic: Bool)
    case switched(ecoNow: Bool?, taken: Bool)
    case splendid(visual: SplendidOutcome?, dimming: SplendidOutcome?)
}

final class LaptopInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var news: [LaptopNews] = []
    func put(_ n: LaptopNews) { lock.lock(); news.append(n); lock.unlock() }
    func take() -> [LaptopNews] {
        lock.lock(); defer { lock.unlock() }
        let out = news
        news = []
        return out
    }
}
let laptopInbox = LaptopInbox()
let laptopWorkMessage = UINT(WM_APP) + 17

extension LaptopGPU {
    var title: String {
        switch self {
        case .eco: t(.laptopGPUEco)
        case .standard: t(.laptopGPUStandard)
        case .optimized: t(.laptopGPUOptimized)
        }
    }
}

extension LaptopScreen {
    /// "60 Hz", "144 Hz" or Auto; the highest rate is the screen's own.
    func title(highRate: Int) -> String {
        switch self {
        case .low: tf(.laptopScreenRate, ["rate": Format.axisNumber(Double(Self.lowRate), digits: 0)])
        case .high: tf(.laptopScreenRate, ["rate": Format.axisNumber(Double(highRate), digits: 0)])
        case .auto: t(.laptopScreenAuto)
        }
    }
}

/// The internal screen's highest rate when its row is shown (60 Hz and something faster offered); nil hides the row.
var laptopHighRate: Int? { laptopScreen.flatMap { LaptopScreen.highRate(offered: $0.rates) } }

/// The screen pill shown as chosen (`LaptopScreen.shown`).
var laptopShownScreen: LaptopScreen? {
    guard let screen = laptopScreen, let high = laptopHighRate else { return nil }
    return LaptopScreen.shown(choice: laptopChoices.screen, rate: screen.rate, highRate: high)
}

extension LaptopKeyboard {
    var title: String {
        switch self {
        case .off: t(.laptopKeyboardOff)
        case .low: t(.laptopKeyboardLow)
        case .medium: t(.laptopKeyboardMedium)
        case .high: t(.laptopKeyboardHigh)
        }
    }
}

extension LaptopMode {
    var title: String {
        switch self {
        case .silent: t(.laptopModeSilent)
        case .balanced: t(.laptopModeBalanced)
        case .turbo: t(.laptopModeTurbo)
        }
    }
}

/// `--force-aura-usb` draws the keyboard rows as on a per-key USB Aura keyboard (a check of the second colour row,
/// Gradient and the USB light level and lit states, never a setting; no laptop here has one): the TUF lighting, level
/// and lit states left out and one keyboard and light device that open nowhere, so a pick is written to nothing and
/// reads "did not take".
let forceAuraUSB = arguments.contains("--force-aura-usb")

/// At launch: the model, Steinra's stored choices or, the first time, G-Helper's, written at once.
func startLaptop() {
    guard var model = AsusLaptop.detect() else { return }
    if forceAuraUSB {
        model.hasLighting = false
        model.hasKeyboardLight = false
        model.hasLightPower = false
        model.auraKeyboards = [AuraKeyboard(path: "", outputLength: 0, kind: AuraKeyboardKind(backlight: .perKey))]
        model.auraLightDevices = [AuraLightDevice(path: "", featureLength: 0)]
    }
    laptopModel = model
    let stored = LaptopChoices(stored: Settings.read)
    let choices = stored.filled(from: LaptopChoices(gHelperConfig: AsusLaptop.gHelperConfig()))
    if choices != stored { saveLaptopChoices(choices) }
    laptopChoices = choices
    gHelperRunning = AsusLaptop.gHelperRuns() ?? gHelperRunning   // no process list: as last seen (T108)
    if model.hasGPUEco { gpuEcoNow = AsusLaptop.gpuEcoOn() }
    applyLaptop()
    startVisual()
}

func saveLaptopChoices(_ choices: LaptopChoices) {
    for (key, value) in choices.stored { Settings.write(key, value) }
}

/// Whether the separate GPU should be off now: never while game mode is on (T114), else as the GPU choice wants it for
/// the power source; nil when never chosen or Optimized meets an unknown source. A switch's follow-up asks here, so a
/// switch ending during game mode does not turn the GPU off under the game.
func wantedEco(pluggedIn: Bool?) -> Bool? {
    gameModeOn ? false : laptopChoices.gpu?.wantsEco(pluggedIn: pluggedIn)
}

/// Writes the choices for the power source now in force: game mode's plan while it is on, and with `after` the write
/// that ends it (what game mode changed, back as chosen or as it was).
func applyLaptop(after game: GameModeState? = nil) {
    guard let model = laptopModel else { return }
    let power = AsusLaptop.power()
    laptopPluggedIn = power.pluggedIn
    // Read now, not kept from the last display change: after sleep the lid may have shut on a desk display before
    // Windows said so (about 24 ms).
    laptopScreen = InternalScreens.find()
    let plan = if let game {
        laptopChoices.afterGame(pluggedIn: power.pluggedIn, batterySaver: power.batterySaver, highRate: laptopHighRate,
                                ecoBefore: game.gpuEcoBefore, rateBefore: game.screenRateBefore)
    } else if gameModeOn {
        laptopChoices.gamePlan(pluggedIn: power.pluggedIn, batterySaver: power.batterySaver, highRate: laptopHighRate)
    } else {
        laptopChoices.plan(pluggedIn: power.pluggedIn, batterySaver: power.batterySaver, highRate: laptopHighRate)
    }
    var taken = true
    if let mode = plan.mode { taken = AsusLaptop.setMode(mode, on: model) && taken }
    if let overlay = plan.overlay { taken = AsusLaptop.setOverlay(overlay) && taken }
    if let limit = plan.chargeLimit, model.hasChargeLimit { taken = AsusLaptop.setChargeLimit(limit) && taken }
    if model.canSetKeyboardLight {
        if let level = plan.keyboard { taken = AsusLaptop.setKeyboardLevel(level, on: model) && taken }
        if model.hasKeyboardLight { keyboardNow = AsusLaptop.keyboardNow() }
    }
    // The firmware keeps no lighting it can report back, so the kept one is written each time, as G-Helper does at start.
    if model.canLight, let lighting = plan.lighting {
        taken = AsusLaptop.setColour(lighting, on: model, power: laptopChoices.lightPower ?? .start) && taken
    }
    if model.canSetLightPower, let power = plan.lightPower { taken = AsusLaptop.setLitStates(power, on: model) && taken }
    taken = writeScreen(rate: plan.screenRate, overdrive: plan.overdrive) && taken
    laptopRefused = !taken
    // OLED dimming runs ASUS's tool (about 0.7 s) on the worker; at start the tool is not found yet and `startVisual`
    // writes it.
    if plan.dimming != nil, showsDimming { writeSplendid(SplendidWork(dimming: true)) }
    if let eco = plan.gpuEco { switchGPU(toEco: eco, automatic: true) }
}

/// Each strip tick (2 s): the charger went in or out, so the other mode is written, as G-Helper does; and Optimized's
/// waiting switch to Eco tries again once a minute.
func watchLaptopPower() {
    guard laptopModel != nil else { return }
    if AsusLaptop.power().pluggedIn != laptopPluggedIn {
        applyLaptop()
        repaintLaptop()
    } else if let since = gpuWaitingSince, GetTickCount64() - since >= 60_000, let eco = wantedEco(pluggedIn: laptopPluggedIn) {
        switchGPU(toEco: eco, automatic: true)
    }
}

/// When the page is shown and each 5 s while it is: G-Helper started or quit, the GPU was switched elsewhere (G-Helper,
/// a restart), the keyboard light changed, or the fans and the temperature moved; repainted only on a change.
func lookAtLaptop() {
    let runs = AsusLaptop.gHelperRuns() ?? gHelperRunning   // no process list: as last seen (T108)
    let eco = laptopModel?.hasGPUEco == true && !gpuSwitching ? AsusLaptop.gpuEcoOn() : gpuEcoNow
    let keyboard = laptopModel?.hasKeyboardLight == true ? AsusLaptop.keyboardNow() : nil
    let gauges = laptopModel != nil && readLaptopGauges()
    guard runs != gHelperRunning || eco != gpuEcoNow || keyboard != keyboardNow || gauges else { return }
    gHelperRunning = runs
    gpuEcoNow = eco
    keyboardNow = keyboard
    repaintLaptop()
}

/// Turns the separate GPU off or on when the firmware's state differs. Off is checked first on a worker (is it busy,
/// does a display hang off it): a pick asks before going on, Optimized's own switch waits instead
/// (`LaptopGPU.asksFirst`, `waitsForEco`). G-Helper also closes EA, Epic and an ASUS display tool first; Steinra closes
/// nothing by itself (the owner's first rule).
func switchGPU(toEco: Bool, automatic: Bool) {
    guard laptopModel?.hasGPUEco == true, !gpuSwitching, let strip else { return }
    if gpuEcoNow == toEco {
        gpuWaitingSince = nil
        return
    }
    gpuSwitching = true
    gpuTarget = toEco
    repaintLaptop()
    let window = UInt(bitPattern: strip)
    Thread {
        if toEco {
            laptopInbox.put(.checked(busy: AsusLaptop.gpuBusy(), externalDisplay: AsusLaptop.externalDisplay(), automatic: automatic))
        } else {
            let taken = AsusLaptop.setGPUEco(false)
            laptopInbox.put(.switched(ecoNow: AsusLaptop.gpuEcoOn(), taken: taken))
        }
        PostMessageW(HWND(bitPattern: window), laptopWorkMessage, 0, 0)
    }.start()
}

/// The workers' news, on the strip's thread.
func takeLaptopNews() {
    for news in laptopInbox.take() {
        switch news {
        case .checked(let busy, let display, let automatic):
            if automatic, LaptopGPU.waitsForEco(busy: busy, externalDisplay: display) {
                gpuWaitingSince = GetTickCount64()
                endGPUSwitch()
                continue
            }
            if !automatic, LaptopGPU.asksFirst(busy: busy, externalDisplay: display) {
                let reasons = [busy == true ? t(.laptopGPUBusy) : busy == nil ? tf(.laptopGPUUnknownUse, ["app": ThisApp.name]) : nil,
                               display == true ? t(.laptopGPUExternal) : nil].compactMap { $0 }
                guard confirm(title: t(.laptopGPUOffTitle), body: reasons.joined(separator: " "), action: t(.laptopGPUSwitchToEco)) else {
                    endGPUSwitch()
                    continue
                }
            }
            // The charger went in during the check or the question: Optimized no longer wants Eco.
            guard wantedEco(pluggedIn: AsusLaptop.power().pluggedIn) != false else {
                endGPUSwitch()
                continue
            }
            gpuWaitingSince = nil
            guard let strip else { endGPUSwitch(); continue }
            let window = UInt(bitPattern: strip)
            Thread {
                let taken = AsusLaptop.setGPUEco(true)
                laptopInbox.put(.switched(ecoNow: AsusLaptop.gpuEcoOn(), taken: taken))
                PostMessageW(HWND(bitPattern: window), laptopWorkMessage, 0, 0)
            }.start()
        case .switched(let now, let taken):
            gpuEcoNow = now
            laptopRefused = !taken
            endGPUSwitch()
        case .splendid(let visual, let dimming):
            takeSplendidNews(visual: visual, dimming: dimming)
        }
    }
    repaintLaptop()
}

/// A GPU switch ended (written, refused, cancelled or left waiting). `switchGPU` drops an ask while one runs, so the
/// charger going in or out meanwhile is followed now (`LaptopGPU.next`).
func endGPUSwitch() {
    gpuSwitching = false
    guard let target = gpuTarget else { return }
    gpuTarget = nil
    if let next = LaptopGPU.next(target: target, wanted: wantedEco(pluggedIn: AsusLaptop.power().pluggedIn)) {
        switchGPU(toEco: next, automatic: true)
    }
}

/// Writes a refresh rate and its overdrive when given; true when nothing was refused. The rate is read back, since the
/// row shows the rate in force.
func writeScreen(rate: Int?, overdrive: Bool?) -> Bool {
    guard let screen = laptopScreen else { return true }
    var taken = true
    if let rate, rate != screen.rate {
        taken = InternalScreens.setRate(rate, on: screen.device)
        laptopScreen = InternalScreens.find()
    }
    if let overdrive, laptopModel?.hasOverdrive == true { taken = AsusLaptop.setOverdrive(overdrive) && taken }
    return taken
}

/// After Windows says the displays changed (a rate set in Settings, the lid, a desk display): read the screen again.
/// Nothing is written then, so a rate the owner sets in Windows' Settings is never set back at once.
func lookAtScreen() {
    guard laptopModel != nil else { return }
    let now = InternalScreens.find()
    guard now != laptopScreen else { return }
    laptopScreen = now
    repaintLaptop()
}

/// A screen pick is kept and written at once: Auto follows the power source in force (mains power when Windows does not
/// know it).
func pickLaptopScreen(_ choice: LaptopScreen) {
    guard let high = laptopHighRate else { return }
    laptopChoices.screen = choice
    saveLaptopChoices(laptopChoices)
    let pluggedIn = AsusLaptop.power().pluggedIn ?? true
    let rate = choice.rate(pluggedIn: pluggedIn, highRate: high)
    laptopRefused = !writeScreen(rate: rate, overdrive: choice.overdrive(pluggedIn: pluggedIn))
    // Picked during game mode (T114): its end keeps this rate instead of the one before game mode.
    if var state = gameMode, let rate {
        state.ownerPicked(rate: rate)
        gameMode = state
        saveGameMode()
    }
    repaintLaptop()
}

/// A GPU pick is kept and acted on at once: Optimized follows the power source in force (mains power when Windows does
/// not know it).
func pickLaptopGPU(_ choice: LaptopGPU) {
    guard laptopModel?.hasGPUEco == true, !gpuSwitching else { return }
    laptopChoices.gpu = choice
    saveLaptopChoices(laptopChoices)
    gpuWaitingSince = nil
    // Game mode holds the separate GPU on (T114): the pick is kept and written when game mode ends, never switched off
    // and back on under the game.
    guard !gameModeOn else { repaintLaptop(); return }
    switchGPU(toEco: choice.wantsEco(pluggedIn: AsusLaptop.power().pluggedIn ?? true) ?? false, automatic: false)
    repaintLaptop()
}

/// The GPU pill shown as chosen: Optimized while it is the choice, else what the firmware says.
var laptopShownGPU: LaptopGPU? {
    if laptopChoices.gpu == .optimized { return .optimized }
    return gpuEcoNow.map { $0 ? .eco : .standard }
}

func repaintLaptop() {
    if let mainWindow, currentPage == .laptop { InvalidateRect(mainWindow, nil, false) }
    if let preview, IsWindowVisible(preview) { InvalidateRect(preview, nil, false) }
}

/// A pick is written at once and kept for the power source in force; one picked while Windows does not know the source
/// is kept for mains power, the laptop's usual state, and still written now.
func pickLaptopMode(_ mode: LaptopMode) {
    guard let model = laptopModel else { return }
    let power = AsusLaptop.power()
    laptopPluggedIn = power.pluggedIn
    laptopChoices.setMode(mode, pluggedIn: power.pluggedIn ?? true)
    saveLaptopChoices(laptopChoices)
    let taken = AsusLaptop.setMode(mode, on: model) && (power.batterySaver || AsusLaptop.setOverlay(mode.overlay))
    laptopRefused = !taken
    repaintLaptop()
}

/// A keyboard level is written at once and kept for the power source in force (mains power when Windows does not know
/// it), as a mode pick.
func pickLaptopKeyboard(_ level: LaptopKeyboard) {
    guard let model = laptopModel, model.canSetKeyboardLight else { return }
    laptopChoices.setKeyboard(level, pluggedIn: AsusLaptop.power().pluggedIn ?? true)
    saveLaptopChoices(laptopChoices)
    laptopRefused = !AsusLaptop.setKeyboardLevel(level, on: model)
    if model.hasKeyboardLight { keyboardNow = AsusLaptop.keyboardNow() }
    repaintLaptop()
}

/// A keyboard colour pick changes one part of the lighting and writes the whole at once. Lighting never chosen (no
/// G-Helper colour taken over) starts from G-Helper's own start, white and static, so a first speed pick does not also
/// pick a colour nobody saw.
func pickLighting(_ change: (inout LaptopLighting) -> Void) {
    guard let model = laptopModel, model.canLight else { return }
    var lighting = laptopChoices.lighting ?? .start
    change(&lighting)
    laptopChoices.lighting = lighting
    saveLaptopChoices(laptopChoices)
    laptopRefused = !AsusLaptop.setColour(lighting, on: model, power: laptopChoices.lightPower ?? .start)
    repaintLaptop()
}

/// A pick of when the keyboard is lit changes one state and writes all three at once; never chosen, it starts from
/// G-Helper's own, every state lit.
func pickLightPower(_ change: (inout LaptopLightPower) -> Void) {
    guard let model = laptopModel, model.canSetLightPower else { return }
    var power = laptopChoices.lightPower ?? .start
    change(&power)
    laptopChoices.lightPower = power
    saveLaptopChoices(laptopChoices)
    laptopRefused = !AsusLaptop.setLitStates(power, on: model)
    repaintLaptop()
}

/// One step of the charge limit. A limit never chosen (no G-Helper, nothing picked) steps from 100 %, the firmware's
/// own "charge to full".
func stepChargeLimit(up: Bool) {
    guard laptopModel?.hasChargeLimit == true else { return }
    let limit = LaptopChargeLimit.stepped(laptopChoices.chargeLimit ?? LaptopChargeLimit.range.upperBound, up: up)
    laptopChoices.chargeLimit = limit
    saveLaptopChoices(laptopChoices)
    laptopRefused = !AsusLaptop.setChargeLimit(limit)
    repaintLaptop()
}

/// The mode shown as chosen: the one kept for the power source in force; none when nothing was ever chosen for it.
var laptopShownMode: LaptopMode? { laptopChoices.mode(pluggedIn: laptopPluggedIn ?? true) }
