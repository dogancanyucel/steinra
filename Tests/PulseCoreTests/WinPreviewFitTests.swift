import Testing
@testable import PulseCore

/// T63: the Windows preview keeps the screen's scale while it fits under the strip and shrinks only as far as it must
/// (laptop 2026-12-05: 729 points at 150 % = 1094 px on 1044 px of work area, its top clamped to y = -14).
@Suite struct WinPreviewFitTests {
    @Test func atTheOwnersScaleThePanelKeepsTheScreensScale() {
        // 100 %: 1056 px free under a 24 px strip.
        #expect(WinPreviewFit.scale(dpiScale: 1, points: 729, room: 1056, gapPoints: 6) == 1)
        // 125 %: 1050 px free under a 30 px strip; 735 points * 1.25 = 918.75.
        #expect(WinPreviewFit.scale(dpiScale: 1.25, points: 729, room: 1050, gapPoints: 6) == 1.25)
    }

    @Test func at150PercentOn1080pThePanelShrinksToFitTheWorkArea() {
        let k = WinPreviewFit.scale(dpiScale: 1.5, points: 729, room: 1044, gapPoints: 6)
        #expect(k < 1.5)
        #expect((729 + 6) * k <= 1044, "panel and gap fit under the strip")
        #expect((729 + 6) * k > 1043, "and shrink no further than they must")
    }

    /// T264: the lines are laid out in the letters of the scale they are drawn at, and a smaller one takes more of them.
    @Test func theScaleIsTheOneItsOwnHeightFits() {
        // 1,000 pt at 100 %, and 40 more under 95 %, where two lines wrap.
        let height = { (k: Double) in k < 0.95 ? 1_040.0 : 1_000 }
        let k = WinPreviewFit.scale(dpiScale: 1, room: 950, gapPoints: 6, points: height)
        #expect((height(k) + 6) * k <= 950 * 1.003 && k < 0.92, "\(k)")
        // Two heights that would take turns end at the smaller scale.
        let turns = WinPreviewFit.scale(dpiScale: 1, room: 900, gapPoints: 0, points: { $0 < 0.9 ? 1_000 : 1_100 })
        #expect(abs(turns - 900.0 / 1_100) < 0.001, "\(turns)")
        #expect(WinPreviewFit.scale(dpiScale: 1.5, room: 5_000, gapPoints: 6, points: { _ in 800 }) == 1.5)
    }

    @Test func nothingMeasuredKeepsTheScreensScale() {
        #expect(WinPreviewFit.scale(dpiScale: 1.5, points: 729, room: 0, gapPoints: 6) == 1.5)
        #expect(WinPreviewFit.scale(dpiScale: 0, points: 729, room: 1044, gapPoints: 6) == 1)
    }
}
