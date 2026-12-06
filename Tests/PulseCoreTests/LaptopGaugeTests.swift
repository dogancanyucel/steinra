import Foundation
import Testing
@testable import PulseCore

/// The Laptop page's live readings (T87): fan rpm from the firmware.
@Suite struct LaptopGaugeTests {
    /// The values measured on the owner's laptop (PLAN.md "T51 G-Helper's job"): hundreds of rpm in the low 16 bits.
    @Test func fanSpeedIsTheFirmwaresHundredsOfRPM() {
        #expect(AsusACPI.fanRPM(0x0001_002F) == 4700)
        #expect(AsusACPI.fanRPM(0x0001_0017) == 2300)
        #expect(AsusACPI.fanRPM(0x0001_0000) == 0)       // a standing fan is 0, not unknown
        #expect(AsusACPI.fanRPM(0) == nil)               // absent
        #expect(AsusACPI.fanRPM(0x0001_0065) == nil)     // 10,100 rpm: past G-Helper's ceiling, a misread
        #expect(AsusACPI.fanRPM(0x0001_0064) == 10_000)
    }
}

@Suite struct LaptopIconTests {
    @Test func everyPointLiesOnTheGridWithRoomForTheLine() {
        for icon in LaptopIcon.allCases {
            #expect(!icon.strokes.isEmpty)
            for stroke in icon.strokes {
                for p in stroke.points {
                    let margin = stroke.width / 2
                    #expect(p.x - margin >= 0 && p.x + margin <= LineIcon.grid, "\(icon) \(p)")
                    #expect(p.y - margin >= 0 && p.y + margin <= LineIcon.grid, "\(icon) \(p)")
                }
            }
        }
    }

    /// Each card's icon is a real drawing and differs from the others.
    @Test func iconsHaveInkAndDiffer() {
        let masks = LaptopIcon.allCases.map { $0.mask(size: 30) }
        for (icon, mask) in zip(LaptopIcon.allCases, masks) {
            let ink = mask.reduce(0, +) / Float(mask.count)
            #expect(ink > 0.04 && ink < 0.6, "\(icon) \(ink)")
        }
        #expect(Set(masks.map { $0.map { ($0 * 10).rounded() } }).count == masks.count)
    }

    /// The moon's two arcs meet at both ends, so its outline is closed.
    @Test func theMoonIsClosed() {
        let points = LaptopIcon.moon.strokes[0].points
        let first = points[0], last = points[points.count - 1]
        #expect(abs(first.x - last.x) < 0.1 && abs(first.y - last.y) < 0.1)
    }
}
