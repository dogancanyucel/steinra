/// The top strip's frosted glass on Windows (T219, owner 2026-12-22: a dock of frosted glass as iOS has, each value on its own frosted
/// capsule). The clear strip's words lay on the desktop photo itself, in one ink picked from the photo beside them: over a busy photo a part
/// of them could not be read. Steinra makes the glass itself: Windows' own blur drew black on the strip's window (T63).
/// Colours are 0xRRGGBB; one for each column of the strip, since it is a few points high and the blur is wider than that.
public struct StripGlass: Sendable, Equatable {
    /// Pale glass with dark words over a light photo, dark glass with white words over a dark one.
    public let isLight: Bool
    public let dock: [UInt32]
    public let capsule: [UInt32]

    public var ink: UInt32 { isLight ? 0x1C_1C1E : 0xFF_FFFF }
    /// The free dot: the strip's green pales on the pale glass.
    public var free: UInt32 { isLight ? 0x1F_9E4A : 0x33_D666 }
    /// The light edge, at its top; it fades downwards, as light from above leaves it. Fainter around the dock over a dark photo, where two
    /// bright lines, one in the other, are all the eye sees.
    public var dockEdge: Double { isLight ? 0.8 : 0.24 }
    public var capsuleEdge: Double { isLight ? 0.9 : 0.42 }

    /// The mean luminance (0-1) from which the glass turns pale, and under which it turns dark; between them it stays, so a photo near the
    /// middle does not make it flicker.
    static let turnsLight = 0.62, turnsDark = 0.52
    /// How much of the photo's own colour a layer keeps, and what the rest is. White words on the dark capsule and dark ones on the pale one
    /// read at 4.5 : 1 or better over any photo there is (StripGlassTests): a brighter layer would lose it.
    static let paleCapsule = (keeps: 0.38, over: 255.0), darkCapsule = (keeps: 0.38, over: 34.0)
    static let paleDock = (keeps: 0.70, over: 255.0), darkDock = (keeps: 0.52, over: 14.0)
    /// The blurred colours lifted, as iOS lifts them: blur and material grey them.
    static let lift = 1.6

    /// - photo: what shows through at each column; one colour stands for a photo of one colour. - blur: the blur's reach in columns.
    /// - wasLight: the glass there is now; nil before the first.
    public static func over(_ photo: [UInt32], blur: Int, wasLight: Bool? = nil) -> StripGlass {
        let photo = photo.isEmpty ? [0] : photo
        let soft = [16, 8, 0].map { shift in smooth(smooth(photo.map { Double(($0 >> UInt32(shift)) & 0xFF) }, blur), blur) }
        let light = photo.indices.map { luminance(soft[0][$0], soft[1][$0], soft[2][$0]) }
        let mean = light.reduce(0, +) / Double(light.count) / 255
        let isLight = mean > turnsLight || mean >= turnsDark && (wasLight ?? (mean > (turnsLight + turnsDark) / 2))
        func layer(_ m: (keeps: Double, over: Double)) -> [UInt32] {
            photo.indices.map { i in
                soft.reduce(UInt32(0)) { sum, channel in
                    let lifted = min(max(light[i] + (channel[i] - light[i]) * lift, 0), 255)
                    return sum << 8 | UInt32((lifted * m.keeps + m.over * (1 - m.keeps)).rounded())
                }
            }
        }
        return StripGlass(isLight: isLight, dock: layer(isLight ? paleDock : darkDock), capsule: layer(isLight ? paleCapsule : darkCapsule))
    }

    /// The colour of `layer` at a column; past either end, the last one there.
    public static func at(_ column: Int, _ layer: [UInt32]) -> UInt32 { layer.isEmpty ? 0 : layer[min(max(column, 0), layer.count - 1)] }

    private static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    /// The mean of the columns up to `reach` away, fewer at the ends.
    private static func smooth(_ line: [Double], _ reach: Int) -> [Double] {
        var sums = [0.0]
        for value in line { sums.append(sums[sums.count - 1] + value) }
        return line.indices.map { i in
            let from = max(i - reach, 0), to = min(i + reach + 1, line.count)
            return (sums[to] - sums[from]) / Double(to - from)
        }
    }
}
