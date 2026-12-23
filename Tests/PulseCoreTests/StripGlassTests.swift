import Foundation
import Testing
@testable import PulseCore

/// T219 (owner 2026-12-22): on some desktop photos the clear strip's words could not be read; now they stand on frosted glass.
@Suite struct StripGlassTests {
    static func light(_ colour: UInt32) -> Double {
        func linear(_ c: UInt32) -> Double {
            let v = Double(c & 0xFF) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(colour >> 16) + 0.7152 * linear(colour >> 8) + 0.0722 * linear(colour)
    }
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// Every colour a photo can have, in steps of 17, on either glass: a dark patch lies under pale glass too when the rest is light.
    @Test func theWordsReadOverAnyPhoto() {
        let steps = stride(from: UInt32(0), through: 255, by: 17)
        var worst = 99.0
        for r in steps { for g in steps { for b in steps {
            let colour = r << 16 | g << 8 | b
            // A few columns of it in a photo that is otherwise all white, or all black.
            for around in [UInt32(0xFF_FFFF), 0] {
                let glass = StripGlass.over([UInt32](repeating: around, count: 40) + [colour, colour, colour], blur: 1)
                #expect(glass.isLight == (around != 0))
                worst = min(worst, Self.contrast(glass.ink, glass.capsule[41]))
            }
        } } }
        #expect(worst >= 4.5, "\(worst)")
    }

    /// The photo of his report: pale stone at the left, dark woods under the values, snow at the right end. Its ink was picked at the left.
    @Test func aBusyPhotoUnderTheWordsIsOneGlass() {
        let photo = [UInt32](repeating: 0x3A_2F45, count: 200) + [UInt32](repeating: 0xF2_F0F6, count: 30) + [UInt32](repeating: 0x22_2A18, count: 30)
        let glass = StripGlass.over(photo, blur: 20)
        #expect(!glass.isLight && glass.capsule.count == photo.count)
        #expect(glass.capsule.allSatisfy { Self.contrast($0, glass.ink) >= 4.5 })
        // Frosted: the snow's hard edge is a slope. Neighbouring columns differ by a few of 255.
        let green = glass.capsule.map { Int(($0 >> 8) & 0xFF) }
        #expect(zip(green, green.dropFirst()).allSatisfy { abs($0 - $1) <= 4 })
        #expect(green[215] > green[100] + 15, "and it still shows through")
    }

    @Test func theGlassTurnsOnceAndDoesNotFlicker() {
        func grey(_ v: Double) -> [UInt32] { let c = UInt32((v * 255).rounded()); return [c << 16 | c << 8 | c] }
        #expect(StripGlass.over(grey(0.7), blur: 5, wasLight: false).isLight && !StripGlass.over(grey(0.4), blur: 5, wasLight: true).isLight)
        #expect(StripGlass.over(grey(0.57), blur: 5, wasLight: true).isLight && !StripGlass.over(grey(0.57), blur: 5, wasLight: false).isLight)
        #expect(StripGlass.over(grey(0.6), blur: 5).isLight && !StripGlass.over(grey(0.53), blur: 5).isLight)
    }

    /// Two layers the eye can tell apart, and the photo's own colour in both.
    @Test func aCapsuleStandsOutOfTheDockAndKeepsTheColour() {
        let night = StripGlass.over([0x10_1830], blur: 5), sky = StripGlass.over([0x9C_C6D2], blur: 5)
        #expect(Self.light(night.capsule[0]) > Self.light(night.dock[0]) && Self.light(sky.capsule[0]) > Self.light(sky.dock[0]))
        for glass in [night, sky] {
            for layer in [glass.dock[0], glass.capsule[0]] { #expect(layer & 0xFF > (layer >> 16) & 0xFF, "bluer than red, as the photo") }
        }
    }

    @Test func aColumnPastTheEndHasTheLastColour() {
        #expect(StripGlass.at(-3, [1, 2, 3]) == 1 && StripGlass.at(1, [1, 2, 3]) == 2 && StripGlass.at(9, [1, 2, 3]) == 3 && StripGlass.at(0, []) == 0)
        #expect(StripGlass.over([], blur: 5).capsule.count == 1, "nothing read yet: dark glass")
    }
}
