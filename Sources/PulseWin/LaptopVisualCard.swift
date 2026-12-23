// The Laptop page's "Visual mode" card (T82 part 4d), under the refresh rate: ASUS's screen colour modes, the colour
// temperature and, where ASUS's colour profiles offer more than one, the gamut, as G-Helper's Visual row sets them
// through ASUS's Splendid tool (PulseWinProbes/SplendidTool.swift). Drawn still like the keyboard cards. The tool takes
// 220-730 ms, so every write runs on a worker thread, one at a time; a pick made meanwhile is written when it ends.
// The flicker-free dimming level of OLED laptops (T82 part 4g, `drawDimming` in LaptopLook.swift) goes through the same
// worker. No preview row: ten modes do not fit one.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The Splendid tool and this laptop's facts, read once at start; nil hides the card.
nonisolated(unsafe) var splendidFacts: SplendidFacts?
/// Windows' HDR (or automatic colour management) was on at the last look: the card's note says why nothing changes.
nonisolated(unsafe) var visualSkipped = false
/// The worker runs the tool (one run at a time); the parts asked for meanwhile wait in `splendidPending`.
nonisolated(unsafe) var visualWriting = false
nonisolated(unsafe) var splendidPending = SplendidWork()

/// Which parts a worker run writes: the mode and temperature, the gamut, the dimming level for the power source in force.
struct SplendidWork: Equatable {
    var mode = false, gamut = false, dimming = false
    var isEmpty: Bool { self == SplendidWork() }
    mutating func add(_ other: SplendidWork) {
        mode = mode || other.mode
        gamut = gamut || other.gamut
        dimming = dimming || other.dimming
    }
}

/// `--force-oled` shows the dimming card on a laptop that is not OLED (a check of the card, never a setting): its
/// writes go to ASUS's tool as on an OLED laptop.
let forceOLED = arguments.contains("--force-oled")
var showsDimming: Bool { splendidFacts?.oled == true }

extension LaptopVisualMode {
    var title: String {
        switch self {
        case .standard: t(.laptopVisualDefault)
        case .racing: t(.laptopVisualRacing)
        case .scenery: t(.laptopVisualScenery)
        case .rts: "RTS/RPG"  // ASUS's own name in every language
        case .fps: "FPS"
        case .cinema: t(.laptopVisualCinema)
        case .vivid: t(.laptopVisualVivid)
        case .manual: t(.laptopVisualManual)
        case .eyecare: t(.laptopVisualEyecare)
        case .eReading: t(.laptopVisualEReading)
        case .disabled: t(.laptopVisualDisabled)
        }
    }
}

extension LaptopGamut {
    var title: String {
        switch self {
        case .native: t(.laptopVisualNative)
        case .sRGB: "sRGB"
        case .dciP3: "DCI-P3"
        case .displayP3: "Display P3"  // not words: a colour space's name
        }
    }
}

/// The seven temperature steps' words, warmest to coolest (`LaptopVisual.temperatures`).
private let temperatureNames: [StringKey] = [.laptopVisualWarmest, .laptopVisualWarmer, .laptopVisualWarm, .laptopVisualNeutral,
                                             .laptopVisualCool, .laptopVisualCooler, .laptopVisualCoolest]

private var showsGamut: Bool { (splendidFacts?.gamuts.count ?? 0) > 1 }
private var visualNote: String { t(visualSkipped ? .laptopVisualHDR : .laptopVisualNote) }

/// The card's rows as drawn in `w`: the label column, then the modes (at most five a row) and the seven temperature
/// steps (all on one row where they fit), each in as many rows as their longest words need (`segmentsPerRow`).
private struct VisualLayout {
    var labelW: Double
    var modesPerRow: Int
    var temperaturesPerRow: Int
    var modeRows: Int
    var temperatureRows: Int
    var rows: Int { modeRows + temperatureRows + (showsGamut ? 1 : 0) }
}

private func visualLayout(_ p: Painter, w: Double) -> VisualLayout {
    let modes = splendidFacts?.modes ?? []
    let labels = [t(.laptopMode), t(.laptopVisualTemp)] + (showsGamut ? [t(.laptopVisualGamut)] : [])
    let labelW = labelColumn(p, labels, minimum: 96, w: w)
    let controlsW = w - inset - labelW - 12 - inset  // drawCard's controls width
    let perMode = segmentsPerRow(p, modes.map(\.title), w: controlsW, most: min(5, max(1, modes.count)), least: 2)
    let perTemperature = segmentsPerRow(p, temperatureNames.map { t($0) }, w: controlsW, most: 7, least: 2)
    func rows(_ count: Int, _ per: Int) -> Int { (count + per - 1) / per }
    // The same rows, filled evenly (seven steps at six a row become four and three, never six and one alone).
    func even(_ count: Int, _ per: Int) -> Int { max(1, (count + rows(count, per) - 1) / max(1, rows(count, per))) }
    let modesPerRow = even(modes.count, perMode), temperaturesPerRow = even(temperatureNames.count, perTemperature)
    return VisualLayout(labelW: labelW, modesPerRow: modesPerRow, temperaturesPerRow: temperaturesPerRow,
                        modeRows: rows(modes.count, modesPerRow), temperatureRows: rows(temperatureNames.count, temperaturesPerRow))
}

func visualCardHeight(_ p: Painter, w: Double) -> Double {
    cardBlockHeight(p, rows: visualLayout(p, w: w).rows, note: visualNote, w: w)
}

func drawVisualCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) {
    guard let facts = splendidFacts else { return }
    let chosen = laptopChoices.visual
    let layout = visualLayout(p, w: w)
    let modes = facts.modes
    let temperatures = temperatureNames.map { t($0) }
    drawCard(p, x: x, y: y, w: w, title: t(.laptopVisual), rows: layout.rows, labelW: layout.labelW, note: visualNote,
             parts: &parts) { top, controlsX, controlsW, parts in
        let step = rowH + rowGap
        var row = 0
        // Rows after the first of a kind carry no label; a shorter last row keeps the others' segment width.
        for start in stride(from: 0, to: modes.count, by: layout.modesPerRow) {
            let part = Array(modes[start..<min(start + layout.modesPerRow, modes.count)])
            segmentRow(p, labelX: x + inset, labelW: layout.labelW, x: controlsX, y: top + step * Double(row),
                       w: segmentRowWidth(controlsW, count: part.count, perRow: layout.modesPerRow), name: t(.laptopMode),
                       titles: part.map(\.title), picked: chosen.flatMap { part.firstIndex(of: $0.mode) }, dimmed: false,
                       parts: &parts, showsLabel: start == 0) { .visualMode(start + $0) }
            row += 1
        }
        let usesTemperature = (chosen ?? .start).mode.usesTemperature(vivo: facts.vivo)
        let picked = chosen.flatMap { LaptopVisual.temperatures.firstIndex(of: $0.temperature) }
        for start in stride(from: 0, to: temperatures.count, by: layout.temperaturesPerRow) {
            let end = min(start + layout.temperaturesPerRow, temperatures.count)
            segmentRow(p, labelX: x + inset, labelW: layout.labelW, x: controlsX, y: top + step * Double(row),
                       w: segmentRowWidth(controlsW, count: end - start, perRow: layout.temperaturesPerRow),
                       name: t(.laptopVisualTemp), titles: Array(temperatures[start..<end]),
                       picked: picked.flatMap { (start..<end).contains($0) ? $0 - start : nil }, dimmed: !usesTemperature,
                       parts: &parts, showsLabel: start == 0) { .visualTemperature(start + $0) }
            row += 1
        }
        if showsGamut {
            segmentRow(p, labelX: x + inset, labelW: layout.labelW, x: controlsX, y: top + step * Double(row), w: controlsW,
                       name: t(.laptopVisualGamut), titles: facts.gamuts.map(\.title),
                       picked: chosen?.gamut.flatMap { facts.gamuts.firstIndex(of: $0) }, dimmed: false, parts: &parts) { .visualGamut($0) }
        }
    }
}

/// A pick changes one part and is written at once (or when the write under way ends). Never chosen, it starts from
/// G-Helper's own start, Default at the neutral temperature.
func pickVisual(_ change: (inout LaptopVisual) -> Void, gamut: Bool = false) {
    guard !measuringCopy else { return }  // a copy beside his Steinra writes nothing of his (T202)
    guard splendidFacts != nil else { return }
    var visual = laptopChoices.visual ?? .start
    change(&visual)
    laptopChoices.visual = visual
    saveLaptopChoices(laptopChoices)
    writeSplendid(SplendidWork(mode: true, gamut: gamut))
    repaintLaptop()
}

func pickVisualMode(_ index: Int) {
    guard let modes = splendidFacts?.modes, modes.indices.contains(index) else { return }
    pickVisual { $0.mode = modes[index] }
}

func pickVisualTemperature(_ index: Int) {
    guard LaptopVisual.temperatures.indices.contains(index) else { return }
    pickVisual { $0.temperature = LaptopVisual.temperatures[index] }
}

func pickVisualGamut(_ index: Int) {
    guard let gamuts = splendidFacts?.gamuts, gamuts.indices.contains(index) else { return }
    pickVisual({ $0.gamut = gamuts[index] }, gamut: true)
}

/// At Steinra's start: the tool found, and the kept choice written as G-Helper's `InitVisual` and `InitGamut` do -
/// nothing for Default at the neutral temperature, nor Disabled on an Intel laptop, nor the Native gamut - and on an
/// OLED laptop the dimming kept for the power source in force, as G-Helper's `InitBrightness`.
func startVisual() {
    guard laptopModel != nil, var facts = SplendidTool.find() else { return }
    if forceOLED { facts.oled = true }
    splendidFacts = facts
    visualSkipped = SplendidTool.shouldSkip()
    var work = SplendidWork()
    if let visual = laptopChoices.visual {
        work.mode = !Splendid.skipsAtStart(visual, amd: facts.amd)
        work.gamut = visual.gamut.map { $0 != .native && facts.gamuts.contains($0) } ?? false
    }
    work.dimming = facts.oled && laptopChoices.dimming(pluggedIn: laptopPluggedIn ?? true) != nil
    if !work.isEmpty { writeSplendid(work) }
}

/// Starts the worker for the parts asked for, or adds them to the waiting ones while a run is under way. Each part
/// writes the choice kept when the run starts, so a pick made meanwhile is the one written.
func writeSplendid(_ asked: SplendidWork) {
    guard let facts = splendidFacts, let strip else { return }
    splendidPending.add(asked)
    if visualWriting || splendidPending.isEmpty { return }
    let work = splendidPending
    splendidPending = SplendidWork()
    let visual = laptopChoices.visual
    let dimming = facts.oled ? laptopChoices.dimming(pluggedIn: laptopPluggedIn ?? true) : nil
    guard (work.mode || work.gamut) && visual != nil || work.dimming && dimming != nil else { return }
    visualWriting = true
    let window = UInt(bitPattern: strip)
    Thread {
        var mode: SplendidOutcome?, gamut: SplendidOutcome?
        if let visual, work.mode { mode = SplendidTool.setVisual(visual, facts) }
        if let chosen = visual?.gamut, work.gamut, mode != .skipped { gamut = SplendidTool.setGamut(chosen, facts) }
        let dimmed = work.dimming ? dimming.map { SplendidTool.setDimming($0, facts) } : nil
        laptopInbox.put(.splendid(visual: mode, gamut: gamut, dimming: dimmed))
        PostMessageW(HWND(bitPattern: window), laptopWorkMessage, 0, 0)
    }.start()
}

/// A worker run's answers, on the strip's thread; the parts asked for while it ran are written now. The gamut's is its own: a refused DCI-P3 lost its
/// notice to the next mode that was taken, and the card went on showing it as picked (T223).
func takeSplendidNews(visual: SplendidOutcome?, gamut: SplendidOutcome?, dimming: SplendidOutcome?) {
    visualWriting = false
    if visual != nil || gamut != nil { visualSkipped = visual == .skipped || gamut == .skipped }
    if let visual { laptopTook(.visual, visual != .refused) }
    if let gamut { laptopTook(.gamut, gamut != .refused) }
    if let dimming { laptopTook(.dimming, dimming != .refused) }
    writeSplendid(SplendidWork())
}

/// One step of the dimming level, kept for the power source in force (mains power when Windows does not know it). A
/// level never chosen steps from 100 %, no dimming.
func stepDimming(up: Bool) {
    guard !measuringCopy else { return }  // a copy beside his Steinra writes nothing of his (T202)
    guard showsDimming else { return }
    let power = AsusLaptop.power()
    // Kept as Windows says it, unknown too: `watchLaptopPower` would take a stored guess for a change of source.
    laptopPluggedIn = power.pluggedIn
    let pluggedIn = power.pluggedIn ?? true
    let percent = LaptopDimming.stepped(laptopChoices.dimming(pluggedIn: pluggedIn) ?? LaptopDimming.none, up: up)
    laptopChoices.setDimming(percent, pluggedIn: pluggedIn)
    saveLaptopChoices(laptopChoices)
    writeSplendid(SplendidWork(dimming: true))
    repaintLaptop()
}
