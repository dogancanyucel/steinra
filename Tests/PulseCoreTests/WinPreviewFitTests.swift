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

    @Test func nothingMeasuredKeepsTheScreensScale() {
        #expect(WinPreviewFit.scale(dpiScale: 1.5, points: 729, room: 0, gapPoints: 6) == 1.5)
        #expect(WinPreviewFit.scale(dpiScale: 0, points: 729, room: 1044, gapPoints: 6) == 1)
    }
}
