// The Laptop page's look (T87; the owner chose the still `build/t87-mockup/laptop-mockup.html` on 2026-11-29, DECISIONS
// "T87"): an ASUS-only page drawn like ASUS's own gaming tool in the window's ROG look (RogKit.swift, every page since
// T88) - big cut cards, the fans and the laptop's temperature - drawn still (owner 2026-11-29, T91: Steinra is there to
// optimize, so nothing moves): a picked card stands larger with a glow and a warm edge, a turning fan is warm and a
// standing one dark, the charge limit fills a battery, the separate GPU's line is lit while it is on and dark in Eco. The
// page's state and the driver's calls: LaptopPage.swift.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The fans' rpm and the temperature as last read (the page shown, then each 5 s while it is); nil = not reported.
struct LaptopGauges: Equatable {
    var cpuRPM: Int?, gpuRPM: Int?, celsius: Double?
}

nonisolated(unsafe) var laptopGauges = LaptopGauges()

/// Reads the fans from the firmware and the strip's temperature; true when a shown value changed.
func readLaptopGauges() -> Bool {
    let fans = AsusLaptop.fans()
    let now = LaptopGauges(cpuRPM: fans.cpu, gpuRPM: fans.gpu, celsius: readings.celsius?.rounded())
    defer { laptopGauges = now }
    return now != laptopGauges
}

// MARK: - Shapes

extension GlassPixels {
    /// A LaptopIcon in `colour`, `size` px square; masks kept per size.
    func laptopIcon(_ icon: LaptopIcon, x: Double, y: Double, size: Double, _ colour: UInt32) {
        let pixels = Int(size.rounded())
        guard pixels > 0, !drawsNothing else { return }
        let key = "laptop-\(icon)-\(pixels)"
        let mask: [Float]
        if let known = iconMasks[key] {
            mask = known
        } else {
            mask = icon.mask(size: pixels)
            iconMasks[key] = mask
        }
        let left = Int32(x.rounded()), top = Int32(y.rounded())
        for row in 0..<pixels {
            for column in 0..<pixels {
                let cover = mask[row * pixels + column]
                if cover > 0 { blend(left + Int32(column), top + Int32(row), colour, Double(cover)) }
            }
        }
    }
}

// MARK: - The page

/// Words the page formats, kept by kind, language and text or value: Foundation's number formatting and capitals for
/// every card on every paint cost more than drawing them (2026-11-29). At most 400 kept.
nonisolated(unsafe) var laptopWords: [String: String] = [:]

func laptopWord(_ kind: String, _ text: String, _ make: () -> String) -> String {
    let key = kind + "|" + Language.current.rawValue + "|" + text
    if let known = laptopWords[key] { return known }
    let made = make()
    if laptopWords.count >= 400 { laptopWords.removeAll() }
    laptopWords[key] = made
    return made
}

private func rpmWords(_ rpm: Int) -> String {
    laptopWord("rpm", String(rpm)) { tf(.laptopRPM, ["value": Format.axisNumber(Double(rpm), digits: 0)]) }
}

private func celsiusWords(_ celsius: Double) -> String { laptopWord("celsius", String(celsius)) { Format.celsius(celsius) } }

/// Wrapped heights by sentence and width: measuring the notes' text on every paint cost more than drawing them.
nonisolated(unsafe) var laptopHeights: [String: Double] = [:]

func heightOf(_ p: Painter, _ sentence: String, _ size: Int32, width: Double) -> Double {
    let key = "\(size)|\(Int(width * p.k))|\(sentence)"
    if let known = laptopHeights[key] { return known }
    let h = wrappedHeight(p.context, sentence, p.f(size, FW_NORMAL), width: width * p.k) / p.k
    laptopHeights[key] = h
    return h
}

func drawLaptop(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, w = min(width - 2 * pad, 640)
    let k = p.k
    // The ground and its warmth are the window's (`drawRogGround`, under every page since T88).

    var y = pad
    // Title, its slash, and the power source with the mode in force at the right.
    // Each text and icon is drawn only when its own box shows (`isVisible`): text draws are most of a paint.
    let power = laptopPluggedIn == false ? t(.laptopModeOnBattery) : t(.laptopModeOnPower)
    let title = laptopWord("caps", RailPage.laptop.title) { capitals(RailPage.laptop.title) }
    let modeWords = laptopShownMode?.title ?? ""
    let modeWidth = modeWords.isEmpty ? 0 : p.width(modeWords, 12, FW_SEMIBOLD) + 10
    // The power words take what they need, leaving the title at least 200 pt, which shrinks to fit the rest: the
    // title's 60 % and the power's half overlapped, and Somali's power words were cut at 820 pt (T185).
    let powerW = min(p.width(power, 12, FW_NORMAL) + 4, w - modeWidth - 200)
    let titleW = w - modeWidth - powerW - 12
    if p.isVisible(p.box(pad, y, titleW, 34)) { p.fitted(title, p.box(pad, y, titleW, 34), 26, FW_HEAVY, Ink.white, smallest: 14) }
    if p.isVisible(p.box(pad, y, w, 34)) {
        p.text(modeWords, p.box(pad + w - modeWidth, y + 10, modeWidth, 20), 12, FW_SEMIBOLD, Rog.warm, DT_RIGHT | DT_VCENTER)
        p.fitted(power, p.box(pad + w - modeWidth - powerW, y + 10, powerW, 20), 12, FW_NORMAL, Rog.dim, DT_RIGHT | DT_VCENTER)
    }
    parts.append(Drawn(box: p.box(pad + w - modeWidth - powerW, y + 10, modeWidth + powerW, 20), target: .message) { [power, modeWords].filter { !$0.isEmpty }.joined(separator: ", ") })
    y += 38
    p.canvas.slash(p.box(pad, y, 110, 3), slant: 3 * k, Rog.accent)
    y += 3 + 18

    // G-Helper still running, Optimized waiting, or the firmware said no: one line each.
    let notices = [(gHelperRunning, tf(.laptopGHelperRuns, ["app": ThisApp.name]), Ink.amber), (gpuWaitingSince != nil, t(.laptopGPUWaits), Ink.amber),
                   (laptopRefused, t(.laptopRefused), Ink.red)]
    for (shows, sentence, colour) in notices where shows {
        let h = heightOf(p, sentence, 12, width: w - 36) + 24
        let b = p.box(pad, y, w, h)
        if p.isVisible(b) {
            p.canvas.fillCut(b, cut: Rog.cut * k, Rog.panel) { _ in 1 }
            p.canvas.fillRounded(p.box(pad, y + Rog.cut, 3, h - Rog.cut), radius: 0, colour, alpha: 1)
            p.wrapped(sentence, x: pad + 20, y: y + 12, w: w - 36, 12, FW_NORMAL, Ink.white)
        }
        parts.append(Drawn(box: b, target: .message) { sentence })
        y += h + 12
    }

    // Live readings: the two fans with the temperature and the separate GPU's state beside them.
    let gaugeW = (w - 10) / 2
    let ecoOff = laptopModel?.hasGPUEco == true ? gpuEcoNow : nil
    let gauges: [(String, Int?, String, String, UInt32)] = [
        (t(.laptopFanCPU), laptopGauges.cpuRPM, t(.cardTemperature), laptopGauges.celsius.map(celsiusWords) ?? "\u{2014}", Rog.warm),
        (t(.laptopFanGPU), laptopGauges.gpuRPM, t(.cardGPU),
         ecoOff.map { off in laptopWord("caps", t(off ? .commonOff : .commonOn)) { capitals(t(off ? .commonOff : .commonOn)) } } ?? "\u{2014}", ecoOff == false ? Rog.warm : Rog.dim),
    ]
    // The side takes what its words need, from 84 pt up to half of what the fan leaves; the fan's name wraps and both
    // cards grow alike. At 820 pt Shona's ON was 159 pt in 84 and French's CPU fan 203 in 141 (T185).
    let wordsLeft = 16 + 44 + 14.0, wordsAndSide = gaugeW - wordsLeft - 16
    let sides = gauges.map { gauge in
        min(max(84, max(p.width(gauge.3, 20, FW_BOLD), p.width(capitals(gauge.2), 10, FW_SEMIBOLD)) + 2), wordsAndSide / 2)
    }
    let nameH = zip(gauges, sides).map { gauge, sideW in p.eyebrowHeight(gauge.0, room: wordsAndSide - sideW) }.max() ?? 14
    // A fan's speed too wide at 0.7 of its size wraps there, the unit under the number (Chichewa's rpm words), laid out
    // by the widest speed so the cards keep their height while the fans change pace.
    let speedSample = FontFit.widestDigits(rpmWords(5000))
    let valueH = sides.map { p.fittedHeight(speedSample, w: wordsAndSide - $0, h: 26, 18, FW_BOLD) }.max() ?? 26
    let nameGrow = nameH - 14, grow = nameGrow + valueH - 26, gaugeH = 76 + grow
    for (index, (name, rpm, sideName, sideValue, sideInk)) in gauges.enumerated() {
        let x = pad + Double(index) * (gaugeW + 10)
        let card = p.box(x, y, gaugeW, gaugeH)
        let fan = p.box(x + 16, y + 16 + grow / 2, 44, 44)
        let wordsX = x + wordsLeft, sideW = sides[index], wordsW = wordsAndSide - sideW
        let words = p.box(wordsX, y + 30 + nameGrow, wordsW, valueH + 12), side = p.box(x + gaugeW - 16 - sideW, y + 30 + nameGrow, sideW, 26)
        let value = rpm.map(rpmWords) ?? "\u{2014}"
        if p.isVisible(card) {
            p.canvas.fillCut(card, cut: Rog.cut * k, Rog.panel) { _ in 1 }
            p.canvas.fillRounded(p.box(x, y + Rog.cut, 3, gaugeH - Rog.cut), radius: 0, Rog.accent, alpha: 1)
            if p.isVisible(fan) { drawFan(p.canvas, fan, rpm: rpm) }
            if p.isVisible(p.box(wordsX, y + 14, wordsW, nameH)) { p.eyebrow(name, x: wordsX, y: y + 14, room: wordsW) }
            if p.isVisible(words) {
                p.fittedOrWrapped(value, x: wordsX, y: y + 30 + nameGrow, w: wordsW, h: 26, 18, FW_BOLD, Ink.white, sample: speedSample)
                let fraction = min(Double(rpm ?? 0) / 6000, 1)
                let barInk = fraction > 0.75 ? Rog.accent : fraction > 0.5 ? Rog.warm : Rog.charge
                p.canvas.fillRounded(p.box(wordsX, y + 60 + grow, wordsW, 4), radius: 0, Rog.line, alpha: 1)
                if fraction > 0 { p.canvas.fillRounded(p.box(wordsX, y + 60 + grow, wordsW * fraction, 4), radius: 0, barInk, alpha: 1) }
            }
            if p.isVisible(p.box(x + gaugeW - 16 - sideW, y + 14, sideW, 14)) {
                p.fitted(laptopWord("caps", sideName) { capitals(sideName) }, p.box(x + gaugeW - 16 - sideW, y + 12, sideW, 16), 10, FW_SEMIBOLD, Rog.dim, DT_RIGHT | DT_VCENTER)
            }
            if p.isVisible(side) { p.fitted(sideValue, side, 20, FW_BOLD, sideInk, DT_RIGHT | DT_VCENTER) }
        }
        parts.append(Drawn(box: card, target: .message) { [name, value, sideName, sideValue].joined(separator: ", ") })
    }
    y += gaugeH + 22

    // Mode and GPU mode: three big cards each.
    let modeIcons: [LaptopIcon] = [.moon, .balance, .flame]
    let modeLines: [StringKey] = [.laptopModeSilentShort, .laptopModeBalancedShort, .laptopModeTurboShort]
    y = drawCardRow(p, x: pad, y: y, w: w, label: t(.laptopMode), note: tf(.laptopModeNote, ["app": ThisApp.name]),
                    cards: LaptopMode.allCases.enumerated().map { index, mode in
                        (mode.title, t(modeLines[index]), modeIcons[index], mode == laptopShownMode, MainTarget.laptopMode(index), power)
                    },
                    dimmed: false, parts: &parts)
    if laptopModel?.hasGPUEco == true {
        let shown = laptopShownGPU
        let gpuIcons: [LaptopIcon] = [.leaf, .graphicsCard, .bolt]
        let gpuLines: [StringKey] = [.laptopGPUOff, .laptopGPUOn, .laptopGPUFollows]
        y = drawCardRow(p, x: pad, y: y, w: w, label: t(.laptopGPU), note: nil,
                        cards: LaptopGPU.allCases.enumerated().map { index, gpu in
                            (gpu.title, t(gpuLines[index]), gpuIcons[index], gpu == shown, MainTarget.laptopGPU(index), nil)
                        },
                        dimmed: gpuSwitching, parts: &parts, aside: gpuSwitching ? t(.laptopGPUSwitching) : nil)
        // The separate GPU's line: lit while the card is on, dark in Eco.
        let line = p.box(pad, y + 2, w, 6)
        if p.isVisible(line) { drawGPULine(p.canvas, line, lit: gpuEcoNow == false) }
        y += 8 + 10
        let note = t(.laptopGPUNote)
        let noteH = heightOf(p, note, 11, width: w)
        if p.isVisible(p.box(pad, y, w, noteH)) { p.wrapped(note, x: pad, y: y, w: w, 11, FW_NORMAL, Rog.dim) }
        parts.append(Drawn(box: p.box(pad, y, w, noteH), target: .message) { note })
        y += noteH + 22
    }

    // The screen's refresh rate: three cards, shown while the internal screen is in use and offers more than 60 Hz.
    if let high = laptopHighRate {
        let note = laptopWord("hz-note", String(high)) { tf(.laptopScreenNote, ["rate": Format.axisNumber(Double(high), digits: 0)]) }
        let shown = laptopShownScreen
        let screenIcons: [LaptopIcon] = [.leaf, .display, .bolt]
        let screenLines: [StringKey] = [.laptopScreenSlowShort, .laptopScreenFastShort, .laptopGPUFollows]
        y = drawCardRow(p, x: pad, y: y, w: w, label: t(.laptopScreen), note: note,
                        cards: LaptopScreen.allCases.enumerated().map { index, screen in
                            (laptopWord("hz", String(high) + screen.rawValue) { screen.title(highRate: high) }, t(screenLines[index]),
                             screenIcons[index], screen == shown, MainTarget.laptopScreen(index), nil)
                        },
                        dimmed: false, parts: &parts, keepsCase: [0, 1])
    }

    // ASUS's visual mode, colour temperature and gamut (LaptopVisualCard.swift), where the Splendid tool is installed.
    if splendidFacts != nil {
        drawVisualCard(p, x: pad, y: y, w: w, parts: &parts)
        y += visualCardHeight(p, w: w)
    }

    // OLED flicker-free dimming, under the visual mode (G-Helper's slider sits in its Visual row).
    if showsDimming {
        y = drawDimming(p, x: pad, y: y, w: w, power: power, parts: &parts) + 22
    }

    // The keyboard light: four cards, the level the firmware reports picked; the power source in force beside the label.
    if laptopModel?.canSetKeyboardLight == true {
        y = drawCardRow(p, x: pad, y: y, w: w, label: t(.laptopKeyboard), note: tf(.laptopKeyboardNote, ["app": ThisApp.name]),
                        cards: LaptopKeyboard.allCases.enumerated().map { index, level in
                            (level.title, "", LaptopIcon.keyboard(level), level == shownKeyboard, MainTarget.laptopKeyboard(index), power)
                        },
                        dimmed: false, parts: &parts, aside: power)
    }

    // The keyboard's colour and when it is lit, under its light (LaptopLightingCard.swift).
    if laptopModel?.canLight == true {
        drawLightingCard(p, x: pad, y: y, w: w, parts: &parts)
        y += lightingCardHeight(p, w: w)
    }
    if laptopModel?.canSetLightPower == true {
        drawLightPowerCard(p, x: pad, y: y, w: w, parts: &parts)
        y += lightPowerCardHeight(p, w: w)
    }

    if laptopModel?.hasChargeLimit == true {
        y = drawCharge(p, x: pad, y: y, w: w, parts: &parts)
    } else {
        y -= 22
    }
    return (y + pad, parts)
}

/// An eyebrow, three or four cut cards (icon, title in capitals, one line) and an optional note; returns the bottom.
/// The picked card stands 3 points larger with a glow, a warm wash and an edge running from the accent to warm. A card
/// in `keepsCase` draws its title as given: a unit symbol in capitals is another unit ("144 HZ", Russian "ГЦ").
private func drawCardRow(_ p: Painter, x: Double, y: Double, w: Double, label: String, note: String?,
                         cards: [(String, String, LaptopIcon, Bool, MainTarget, String?)],
                         dimmed: Bool, parts: inout [Drawn], aside: String? = nil, keepsCase: Set<Int> = []) -> Double {
    let k = p.k
    var y = y
    let labelRoom = aside.map { w - p.width($0, 11, FW_NORMAL) - 12 } ?? w
    let labelH = p.eyebrowHeight(label, room: labelRoom)
    if p.isVisible(p.box(x, y, w, labelH)) {
        p.eyebrow(label, x: x, y: y, room: labelRoom)
        if let aside { p.text(aside, p.box(x + w / 2, y - 2, w / 2, 18), 11, FW_NORMAL, Rog.dim, DT_RIGHT | DT_VCENTER) }
    }
    if let aside { parts.append(Drawn(box: p.box(x + w / 2, y - 2, w / 2, 18), target: .message) { aside }) }
    y += labelH + 10
    // Each card's line wraps and the row grows to the longest: Malayalam's Turbo line is 242 pt in 185 at 820 (T185).
    let count = Double(cards.count), cardW = (w - 10 * (count - 1)) / count
    let lineH = cards.map { heightOf(p, $0.1, 11, width: cardW - 28) }.max() ?? 16
    let cardH = 112 + max(0, lineH - 16)
    // The picked card last, so its glow lies over its neighbours' gap and not under them.
    let order = cards.indices.sorted { (cards[$0].3 ? 1 : 0) < (cards[$1].3 ? 1 : 0) }
    var cardParts: [Drawn] = []
    for index in order {
        let (title, line, icon, picked, target, spokenAfter) = cards[index]
        let base = p.box(x + Double(index) * (cardW + 10), y, cardW, cardH)
        let card = picked ? base.inset(-3 * k) : base
        if p.isVisible(card.inset(-10 * k)) {
            if picked {
                for ring in 1...5 {
                    p.canvas.strokeCut(card.inset(-Double(ring) * k), cut: Rog.cut * k + Double(ring) * k * 0.4, Rog.accent,
                                       alpha: 0.10 * (1 - Double(ring) / 6), lineWidth: 1 * k)
                }
                p.canvas.fillCut(card, cut: Rog.cut * k, Rog.raised) { _ in 1 }
                p.canvas.fillCut(card, cut: Rog.cut * k, Rog.accent) { row in 0.22 * max(1 - (row - card.y) / (card.h * 0.7), 0) }
                p.canvas.strokeCutBlend(card, cut: Rog.cut * k, lineWidth: 1.5 * k)
            } else {
                p.canvas.fillCut(card, cut: Rog.cut * k, Rog.panel) { _ in 1 }
                p.canvas.strokeCut(card, cut: Rog.cut * k, Ink.white, alpha: 0.06, lineWidth: 1 * k)
            }
            let ink = dimmed ? Rog.line : picked ? Rog.warm : Rog.dim
            if p.isVisible(Box(x: card.x + 14 * k, y: card.y + 16 * k, w: 30 * k, h: 30 * k)) {
                p.canvas.laptopIcon(icon, x: card.x + 14 * k, y: card.y + 16 * k, size: 30 * k, ink)
            }
            let textX = card.x / k - p.originX + 14
            let textW = card.w / k - 28
            let titleBox = p.box(textX, card.y / k - p.originY + 56, textW, 22)
            let lineBox = p.box(textX, card.y / k - p.originY + 80, textW, max(lineH, 16) + 2)
            let shownTitle = keepsCase.contains(index) ? title : laptopWord("caps", title) { capitals(title) }
            if p.isVisible(titleBox) { p.fitted(shownTitle, titleBox, 15, FW_BOLD, dimmed ? Rog.dim : Ink.white) }
            if p.isVisible(lineBox) { drawWrapped(p.context, line, p.f(11, FW_NORMAL), lineBox, Rog.dim, centred: false) }
        }
        cardParts.append(Drawn(box: base, target: target) {
            [title, line, t(picked ? .commonSelected : .commonNotSelected), spokenAfter].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        })
    }
    // The cards' places in the reading order are left to right, whatever order they were painted in.
    parts += cardParts.sorted { $0.box.x < $1.box.x }
    y += cardH + 10
    guard let note else { return y }
    let noteH = heightOf(p, note, 11, width: w)
    if p.isVisible(p.box(x, y, w, noteH)) { p.wrapped(note, x: x, y: y, w: w, 11, FW_NORMAL, Rog.dim) }
    parts.append(Drawn(box: p.box(x, y, w, noteH), target: .message) { note })
    return y + noteH + 22
}

/// A fan's icon at `box` (window pixels): warm while it turns, dark while it stands.
func drawFan(_ canvas: GlassPixels, _ box: Box, rpm: Int?) {
    canvas.laptopIcon(.fan, x: box.x, y: box.y, size: box.w, (rpm ?? 0) > 0 ? Rog.warm : Rog.line)
}

/// The separate GPU's line: a dark track, with the accent's wash while the card is on.
func drawGPULine(_ canvas: GlassPixels, _ line: Box, lit: Bool) {
    canvas.fillRounded(line, radius: 0, Rog.line, alpha: 1)
    if lit { canvas.fillRounded(line, radius: 0, Rog.accent, alpha: 0.30) }
}

/// The charge limit: a battery filled to the limit, a mark at the limit, lower and raise, the value, and why. Returns
/// the bottom.
private func drawCharge(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let limit = laptopChoices.chargeLimit ?? LaptopChargeLimit.range.upperBound
    return drawLevelCard(p, x: x, y: y, w: w, title: t(.laptopChargeTitle), aside: nil,
                         value: laptopChoices.chargeLimit.map { percentText($0) } ?? "\u{2014}",
                         lower: (.chargeDown, t(.laptopChargeLower), limit > LaptopChargeLimit.range.lowerBound),
                         raise: (.chargeUp, t(.laptopChargeRaise), limit < LaptopChargeLimit.range.upperBound),
                         note: t(.laptopChargeNote), parts: &parts) { battery in
        let k = p.k
        p.canvas.strokeRounded(battery, radius: 3 * k, Rog.dim, alpha: 1, lineWidth: 2 * k)
        p.canvas.fillRounded(Box(x: battery.x + battery.w + 2 * k, y: battery.y + 13 * k, w: 5 * k, h: 16 * k), radius: 1.5 * k,
                             Rog.dim, alpha: 1)
        // Twenty cells of 5 %, filled up to the limit.
        let inner = battery.inset(5 * k), cell = inner.w / 20
        for index in 0..<20 {
            let filled = min(max((Double(limit) - Double(index) * 5) / 5, 0), 1)
            guard filled > 0 else { break }
            p.canvas.fillRounded(Box(x: inner.x + Double(index) * cell, y: inner.y, w: (cell - 2 * k) * filled, h: inner.h),
                                 radius: 1 * k, Rog.charge, alpha: 1)
        }
        let mark = inner.x + inner.w * Double(min(max(limit, 0), 100)) / 100
        p.canvas.fillRounded(Box(x: mark - 1 * k, y: battery.y - 6 * k, w: 2 * k, h: battery.h + 12 * k), radius: 0, Rog.warm, alpha: 1)
    }
}

/// OLED flicker-free dimming (T82 4g): ten cells lit up to the level for the power source in force, named beside the
/// eyebrow as the keyboard light's; dim and brighten, the value, and why. Returns the bottom.
func drawDimming(_ p: Painter, x: Double, y: Double, w: Double, power: String, parts: inout [Drawn]) -> Double {
    let chosen = laptopChoices.dimming(pluggedIn: laptopPluggedIn ?? true)
    let percent = chosen ?? LaptopDimming.none
    return drawLevelCard(p, x: x, y: y, w: w, title: t(.laptopDimming), aside: power,
                         value: chosen.map { percentText($0) } ?? "\u{2014}",
                         lower: (.dimmingDown, t(.laptopDimmingLower), percent > LaptopDimming.range.lowerBound),
                         raise: (.dimmingUp, t(.laptopDimmingRaise), percent < LaptopDimming.range.upperBound),
                         note: tf(.laptopDimmingNote, ["app": ThisApp.name]), parts: &parts) { bar in
        let k = p.k
        let cell = bar.w / 10
        for index in 0..<10 {
            let lit = Double(percent) > Double(index) * 10
            p.canvas.fillRounded(Box(x: bar.x + Double(index) * cell, y: bar.y + 6 * k, w: cell - 4 * k, h: bar.h - 12 * k),
                                 radius: 1 * k, lit ? Rog.warm : Rog.raised, alpha: lit ? 0.35 + 0.65 * Double(index + 1) / 10 : 1)
        }
    }
}

/// A level card: an eyebrow (the power source in force at its right end when `aside` is given), a gauge drawn by
/// `gauge` in the card's left part, lower and raise (44 points square, the smallest target the design language allows),
/// the value, and a note. Returns the bottom.
private func drawLevelCard(_ p: Painter, x: Double, y: Double, w: Double, title: String, aside: String?, value: String,
                           lower: (MainTarget, String, Bool), raise: (MainTarget, String, Bool), note: String,
                           parts: inout [Drawn], gauge: (Box) -> Void) -> Double {
    let k = p.k
    var y = y
    let titleRoom = aside.map { w - p.width($0, 11, FW_NORMAL) - 12 } ?? w
    let titleH = p.eyebrowHeight(title, room: titleRoom)
    if p.isVisible(p.box(x, y, w, titleH)) {
        p.eyebrow(title, x: x, y: y, room: titleRoom)
        if let aside { p.text(aside, p.box(x + w / 2, y - 2, w / 2, 18), 11, FW_NORMAL, Rog.dim, DT_RIGHT | DT_VCENTER) }
    }
    if let aside { parts.append(Drawn(box: p.box(x + w / 2, y - 2, w / 2, 18), target: .message) { aside }) }
    y += titleH + 10
    let cardH = 74.0
    let card = p.box(x, y, w, cardH)
    let button = 44.0, buttonY = y + (cardH - button) / 2
    let raiseBox = p.box(x + w - 16 - button, buttonY, button, button)
    let valueBox = p.box(x + w - 16 - button - 8 - 64, buttonY, 64, button)
    let lowerBox = p.box(x + w - 16 - button - 8 - 64 - 8 - button, buttonY, button, button)
    let gaugeBox = p.box(x + 16, y + 16, w - 16 - button - 8 - 64 - 8 - button - 24 - 16, 42)
    if p.isVisible(card) {
        p.canvas.fillCut(card, cut: Rog.cut * k, Rog.panel) { _ in 1 }
        if p.isVisible(gaugeBox.inset(-8 * k)) { gauge(gaugeBox) }
    }
    for (b, glyph, button) in [(lowerBox, "\u{E738}", lower), (raiseBox, "\u{E710}", raise)] {
        let (target, name, usable) = button
        if p.isVisible(b) {
            p.canvas.fillRounded(b, radius: 0, Rog.raised, alpha: 1)
            p.canvas.strokeRounded(b, radius: 0, usable ? Rog.line : Rog.panel, alpha: 1, lineWidth: 1 * k)
            drawText(p.context, glyph, p.f(12, FW_NORMAL, Face.icons), b, DT_CENTER | DT_VCENTER, usable ? Ink.white : Rog.line)
        }
        parts.append(Drawn(box: b, target: target) { name + ", " + title + " " + value })
    }
    if p.isVisible(valueBox) { drawText(p.context, value, p.f(22, FW_HEAVY), valueBox, DT_CENTER | DT_VCENTER, Ink.white) }
    parts.append(Drawn(box: valueBox, target: .message) { title + ": " + value })
    y += cardH + 10
    let noteH = heightOf(p, note, 11, width: w)
    if p.isVisible(p.box(x, y, w, noteH)) { p.wrapped(note, x: x, y: y, w: w, 11, FW_NORMAL, Rog.dim) }
    parts.append(Drawn(box: p.box(x, y, w, noteH), target: .message) { note })
    return y + noteH
}
