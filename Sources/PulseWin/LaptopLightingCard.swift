// The Laptop page's keyboard cards under the keyboard light row, drawn still (owner 2026-11-29, T91: no motion
// anywhere). "Keyboard color" (T82 part 4b; owner 2026-11-29: his keyboard is RGB): the effect, colour and speed the
// keyboard's firmware runs itself, and Breathing's second colour on a USB Aura keyboard (T93). "Keyboard light when not in use" (T82 part 4c): whether the keyboard is lit at
// startup, while asleep and while shut down. The firmware reports neither back, so nothing is picked until a choice was
// made or taken over from G-Helper. The picks and their writes: `pickLighting`, `pickLightPower` in LaptopPage.swift.
import Foundation
import PulseCore
import PulseText
import WinSDK

extension LaptopEffect {
    var title: String {
        switch self {
        case .staticColour: t(.laptopEffectStatic)
        case .breathe: t(.laptopEffectBreathe)
        case .cycle: t(.laptopEffectCycle)
        case .strobe: t(.laptopEffectStrobe)
        case .gradient: t(.laptopEffectGradient)
        }
    }
}

extension LaptopSpeed {
    var title: String {
        switch self {
        case .slow: t(.laptopSpeedSlow)
        case .normal: t(.laptopSpeedNormal)
        case .fast: t(.laptopSpeedFast)
        }
    }
}

/// Each swatch's spoken name, in `LaptopColours.swatches`' order (red to white).
private let swatchNames: [StringKey] = [.laptopColourRed, .laptopColourOrange, .laptopColourYellow, .laptopColourGreen,
                                        .laptopColourCyan, .laptopColourBlue, .laptopColourPurple, .laptopColourWhite]

/// Rows of 44 points (the smallest target the design language allows), 10 apart, 16 inside the card, beside a label
/// column of at least 96 (lighting) or 150 (lit states, whose labels are longer), wider for a longer label.
let rowH = 44.0, rowGap = 10.0, inset = 16.0

func cardHeight(rows: Int) -> Double { inset * 2 + rowH * Double(rows) + rowGap * Double(rows - 1) }

/// A label column as wide as its widest label in capitals (no "..." in French "DEUXIEME COULEUR" or the long lit-state
/// labels), never under `minimum` and never past a third of the card, where a longer one still ends in "...".
func labelColumn(_ p: Painter, _ names: [String], minimum: Double, w: Double) -> Double {
    let widest = names.map { name in p.width(laptopWord("caps", name) { capitals(name) }, 11, FW_SEMIBOLD) }.max() ?? 0
    return min(max(minimum, widest.rounded(.up) + 4), w / 3)
}

/// A card's whole height with its eyebrow, note and the gap under it: what the page moves past.
func cardBlockHeight(_ p: Painter, rows: Int, note: String, w: Double) -> Double {
    14 + 10 + cardHeight(rows: rows) + 10 + heightOf(p, note, 11, width: w) + 22
}

/// The effects the card offers: Gradient only with a Strix keyboard that has zones (T93 part 2).
var offeredEffects: [LaptopEffect] { LaptopEffect.offered(zones: laptopModel?.auraZones == true) }

/// The colour card's rows: effect, colour, speed, and Breathing's second colour where the keyboard takes it (T93).
private var lightingRows: Int { laptopModel?.hasSecondColour == true ? 4 : 3 }

private var lightingNote: String {
    guard laptopModel?.hasSecondColour == true else { return t(.laptopLightingNote) }
    return t(laptopModel?.auraZones == true ? .laptopLightingNoteZones : .laptopLightingNoteTwo)
}

func lightingCardHeight(_ p: Painter, w: Double) -> Double { cardBlockHeight(p, rows: lightingRows, note: lightingNote, w: w) }

func lightPowerCardHeight(_ p: Painter, w: Double) -> Double { cardBlockHeight(p, rows: 3, note: t(.laptopLightStatesNote), w: w) }

/// A card's frame: eyebrow, the cut card, and the note under it; `rows` draws the rows from the card's first row top
/// and the controls' left edge and width.
func drawCard(_ p: Painter, x: Double, y: Double, w: Double, title: String, rows: Int, labelW: Double, note: String,
                      parts: inout [Drawn], _ drawRows: (_ top: Double, _ controlsX: Double, _ controlsW: Double, _ parts: inout [Drawn]) -> Void) {
    var y = y
    let titleH = p.eyebrowHeight(title, room: w)
    if p.isVisible(p.box(x, y, w, titleH)) { p.eyebrow(title, x: x, y: y, room: w) }
    y += titleH + 10
    let height = cardHeight(rows: rows)
    let card = p.box(x, y, w, height)
    if p.isVisible(card) { p.card(card) }
    let controlsX = x + inset + labelW + 12
    drawRows(y + inset, controlsX, w - (controlsX - x) - inset, &parts)
    y += height + 10
    let noteH = heightOf(p, note, 11, width: w)
    if p.isVisible(p.box(x, y, w, noteH)) { p.wrapped(note, x: x, y: y, w: w, 11, FW_NORMAL, Rog.dim) }
    parts.append(Drawn(box: p.box(x, y, w, noteH), target: .message) { note })
}

/// Whether every title fits a segment `segW` points wide in the segments' 12-point semibold: on one line, or on two
/// lines with no word wider than the segment (a word is never broken, so a longer one would be cut).
func titlesFit(_ p: Painter, _ titles: [String], segW: Double) -> Bool {
    let room = segW - 8
    let font = p.f(12, FW_SEMIBOLD)
    let twoLines = wrappedHeight(p.context, "A", font, width: room * p.k) / p.k * 2
    return titles.allSatisfy { words in
        if p.width(words, 12, FW_SEMIBOLD) <= room { return true }
        let longest = words.split(separator: " ").map { p.width(String($0), 12, FW_SEMIBOLD) }.max() ?? 0
        return longest <= room && wrappedHeight(p.context, words, font, width: room * p.k) / p.k <= twoLines
    }
}

/// Segment rows' fits by language, titles and width: measuring them on every paint would cost more than drawing.
nonisolated(unsafe) var segmentFits: [String: Int] = [:]

/// The most segments one row of `titles` takes in `w` points, `most` at best and `least` at worst, so each title
/// fits (`titlesFit`): long words (Kinyarwanda's temperature steps) take more rows instead of being cut.
func segmentsPerRow(_ p: Painter, _ titles: [String], w: Double, most: Int, least: Int) -> Int {
    let key = "\(Int(w * p.k))|\(most)|" + titles.joined(separator: "|")
    if let known = segmentFits[key] { return known }
    var fit = least
    for n in stride(from: most, through: least, by: -1) where titlesFit(p, titles, segW: (w - 6 * Double(n - 1)) / Double(n)) {
        fit = n
        break
    }
    segmentFits[key] = fit
    return fit
}

/// The width a row of `count` segments takes when its rows hold `perRow` each: a shorter last row keeps the others'
/// segment width (segmentRow's 6-point gap).
func segmentRowWidth(_ w: Double, count: Int, perRow: Int) -> Double {
    let segW = (w - 6 * Double(perRow - 1)) / Double(perRow)
    return Double(count) * segW + Double(count - 1) * 6
}

/// One row: its label at the left, then equal cut segments; the picked one in the accent (faint when `dimmed`).
func segmentRow(_ p: Painter, labelX: Double, labelW: Double, x: Double, y: Double, w: Double, name: String,
                        titles: [String], picked: Int?, dimmed: Bool, parts: inout [Drawn], showsLabel: Bool = true,
                        target: (Int) -> MainTarget) {
    let k = p.k
    let label = p.box(labelX, y, labelW, rowH)
    if showsLabel, p.isVisible(label) { p.fitted(laptopWord("caps", name) { capitals(name) }, label, 11, FW_SEMIBOLD, Rog.dim) }
    let gap = 6.0, count = Double(titles.count), segW = (w - gap * (count - 1)) / count
    for (index, words) in titles.enumerated() {
        let b = p.box(x + Double(index) * (segW + gap), y, segW, rowH)
        let isPicked = index == picked
        if p.isVisible(b) {
            p.canvas.fillCut(b, cut: Rog.smallCut * k, Rog.raised) { _ in 1 }
            if isPicked {
                p.canvas.fillCut(b, cut: Rog.smallCut * k, Rog.accent) { _ in dimmed ? 0.10 : 0.22 }
                p.canvas.strokeCut(b, cut: Rog.smallCut * k, dimmed ? Rog.dim : Rog.accent, alpha: 1, lineWidth: 1.5 * k)
            } else {
                p.canvas.strokeCut(b, cut: Rog.smallCut * k, Ink.white, alpha: 0.06, lineWidth: 1 * k)
            }
            let ink = isPicked && !dimmed ? Ink.white : Rog.dim
            // Words wider than the segment (Shona's Color cycle) take two centred lines rather than ending in "...".
            if p.width(words, 12, FW_SEMIBOLD) > segW - 8 {
                // Smaller where a word is still too long: five effects leave each 81 pt (T261).
                let room = b.inset(4 * k)
                let size = FontFit.size(12, smallest: FontFit.smallest(of: 12)) { let s = wrappedSize(p.context, words, p.f($0, FW_SEMIBOLD), width: room.w); return s.w <= room.w && s.h <= room.h }
                drawWrapped(p.context, words, p.f(size, FW_SEMIBOLD), room, ink, centred: true, align: DT_CENTER)
            } else {
                p.fitted(words, b, 12, FW_SEMIBOLD, ink, DT_CENTER | DT_VCENTER)
            }
        }
        parts.append(Drawn(box: b, target: target(index)) {
            name + ": " + words + ", " + t(isPicked ? .commonSelected : .commonNotSelected)
        })
    }
}

/// One row of colour swatches, the picked one ringed in white (an accent ring would vanish round the red swatch); all
/// faint when the effect does not use the row.
private func swatchRow(_ p: Painter, labelX: Double, labelW: Double, x: Double, y: Double, w: Double, name: String,
                       picked: UInt32?, dimmed: Bool, parts: inout [Drawn], target: @escaping (Int) -> MainTarget) {
    let k = p.k
    let label = p.box(labelX, y, labelW, rowH)
    if p.isVisible(label) { p.fitted(laptopWord("caps", name) { capitals(name) }, label, 11, FW_SEMIBOLD, Rog.dim) }
    let swatchGap = 8.0, swatches = LaptopColours.swatches
    let swatchW = (w - swatchGap * Double(swatches.count - 1)) / Double(swatches.count)
    for (index, colour) in swatches.enumerated() {
        let b = p.box(x + Double(index) * (swatchW + swatchGap), y, swatchW, rowH)
        let isPicked = picked == colour
        if p.isVisible(b) {
            let chip = b.inset(6 * k)
            p.canvas.fillCut(chip, cut: Rog.smallCut * k, colour) { _ in dimmed ? 0.3 : 1 }
            if isPicked { p.canvas.strokeCut(chip.inset(-3 * k), cut: Rog.smallCut * k, Ink.white, alpha: dimmed ? 0.5 : 1, lineWidth: 2 * k) }
        }
        parts.append(Drawn(box: b, target: target(index)) {
            name + ": " + t(swatchNames[index]) + ", " + t(isPicked ? .commonSelected : .commonNotSelected)
        })
    }
}

func drawLightingCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) {
    let chosen = laptopChoices.lighting
    // What a pick would change: lighting never chosen starts from `LaptopLighting.start` (static), so its speed is dimmed.
    let effect = (chosen ?? .start).effect
    let rows = lightingRows
    let labelW = labelColumn(p, [t(.laptopLightingEffect), t(.laptopLightingColour), t(.laptopLightingSpeed)]
                             + (rows == 4 ? [t(.laptopLightingColour2)] : []), minimum: 96, w: w)
    drawCard(p, x: x, y: y, w: w, title: t(.laptopLighting), rows: rows, labelW: labelW, note: lightingNote,
             parts: &parts) { top, controlsX, controlsW, parts in
        let step = rowH + rowGap
        segmentRow(p, labelX: x + inset, labelW: labelW, x: controlsX, y: top, w: controlsW, name: t(.laptopLightingEffect),
                   titles: offeredEffects.map(\.title), picked: chosen.flatMap { offeredEffects.firstIndex(of: $0.effect) },
                   dimmed: false, parts: &parts) { .lightingEffect($0) }
        swatchRow(p, labelX: x + inset, labelW: labelW, x: controlsX, y: top + step, w: controlsW, name: t(.laptopLightingColour),
                  picked: chosen?.colour, dimmed: !effect.usesColour, parts: &parts) { .lightingColour($0) }
        segmentRow(p, labelX: x + inset, labelW: labelW, x: controlsX, y: top + step * 2, w: controlsW,
                   name: t(.laptopLightingSpeed), titles: LaptopSpeed.allCases.map(\.title),
                   picked: chosen.flatMap { LaptopSpeed.allCases.firstIndex(of: $0.speed) }, dimmed: !effect.usesSpeed,
                   parts: &parts) { .lightingSpeed($0) }
        if rows == 4 {
            swatchRow(p, labelX: x + inset, labelW: labelW, x: controlsX, y: top + step * 3, w: controlsW,
                      name: t(.laptopLightingColour2), picked: chosen?.colour2, dimmed: !effect.usesColour2,
                      parts: &parts) { .lightingColour2($0) }
        }
    }
}

/// The three lit states' rows, in `MainTarget.lightState`'s order: startup, asleep, shut down.
private let lightStateNames: [StringKey] = [.laptopLightBoot, .laptopLightSleep, .laptopLightShutdown]

/// The state row `row` sets (`MainTarget.lightState(row * 2 + (on ? 0 : 1))`).
func lightStatePath(_ row: Int) -> WritableKeyPath<LaptopLightPower, Bool> {
    switch row {
    case 0: \.boot
    case 1: \.sleep
    default: \.shutdown
    }
}

func drawLightPowerCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) {
    let labelW = labelColumn(p, lightStateNames.map { t($0) }, minimum: 150, w: w)
    let chosen = laptopChoices.lightPower
    // In capitals, as the GPU gauge's ON / OFF: the catalog's words are lower case, written for inside a sentence.
    let onOff = [t(.commonOn), t(.commonOff)].map { words in laptopWord("caps", words) { capitals(words) } }
    drawCard(p, x: x, y: y, w: w, title: t(.laptopLightStates), rows: 3, labelW: labelW, note: t(.laptopLightStatesNote),
             parts: &parts) { top, controlsX, controlsW, parts in
        for (row, name) in lightStateNames.enumerated() {
            let path = lightStatePath(row)
            segmentRow(p, labelX: x + inset, labelW: labelW, x: controlsX, y: top + Double(row) * (rowH + rowGap), w: controlsW,
                       name: t(name), titles: onOff, picked: chosen.map { $0[keyPath: path] ? 0 : 1 }, dimmed: false,
                       parts: &parts) { .lightState(row * 2 + $0) }
        }
    }
}
