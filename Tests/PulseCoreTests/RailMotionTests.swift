import Testing
@testable import PulseCore

/// The Windows rail opens on hover and closes when the pointer leaves, like Chrome's vertical tabs (T51, owner
/// 2026-11-22).
@Suite struct RailMotionTests {
    let band = 40.0

    @Test func itStartsClosedAtTheMacsWidth() {
        let rail = RailMotion()
        #expect(rail.width == 64)
        #expect(!rail.showsTitles && !rail.isActive)
    }

    /// T261: at 220 pt "Update drivers & apps" ran past its room, in English too; the window measures its titles and says how wide it opens.
    @Test func itOpensAsWideAsItsTitlesNeed() {
        var rail = RailMotion()
        rail.opensTo = RailFit.open(widest: 240)
        #expect(rail.width == 64 && rail.opensTo == 328)
        rail.pointer(inside: true)
        rail.step(elapsed: 1, animate: false)
        #expect(rail.width == 328 && rail.showsTitles)
        #expect(rail.contains(x: 300, y: 100, titleBand: band) && !rail.contains(x: 329, y: 100, titleBand: band))
        #expect(RailMotion().opensTo == RailFit.open(widest: 0))
    }

    @Test func thePointerOnTheRailOpensItOverTime() {
        var rail = RailMotion()
        rail.pointer(inside: rail.contains(x: 30, y: 100, titleBand: band))
        #expect(rail.wantsOpen)
        let moved = rail.step(elapsed: 0.04, animate: true)
        #expect(moved)
        #expect(rail.width > 64 && rail.width < 220)
        #expect(!rail.showsTitles)  // no title while it moves
        rail.step(elapsed: 0.2, animate: true)
        #expect(rail.width == 220 && rail.showsTitles)
    }

    @Test func leavingClosesIt() {
        var rail = RailMotion()
        rail.pointer(inside: true)
        rail.step(elapsed: 1, animate: true)
        rail.pointer(inside: rail.contains(x: 300, y: 100, titleBand: band))
        #expect(!rail.wantsOpen)
        rail.step(elapsed: 0.05, animate: true)
        #expect(!rail.showsTitles && rail.width < 220)
        rail.step(elapsed: 1, animate: true)
        #expect(rail.width == 64 && !rail.isActive)
    }

    @Test func theOpenRailKeepsThePointerUntilItsOwnEdge() {
        var rail = RailMotion()
        // Closed, a point at 150 pt is on the page; open, the same point is on the rail and keeps it open.
        #expect(!rail.contains(x: 150, y: 100, titleBand: band))
        rail.pointer(inside: true)
        rail.step(elapsed: 1, animate: true)
        #expect(rail.contains(x: 150, y: 100, titleBand: band))
        #expect(!rail.contains(x: 220, y: 100, titleBand: band))
    }

    @Test func theTitleBandIsNotTheRail() {
        // The band drags the window; hovering it must not open the rail.
        #expect(!RailMotion().contains(x: 30, y: 20, titleBand: band))
    }

    @Test func withoutAnimationItJumps() {
        var rail = RailMotion()
        rail.pointer(inside: true)
        let jumped = rail.step(elapsed: 0.001, animate: false)
        #expect(jumped)
        #expect(rail.width == 220 && rail.showsTitles)
        rail.pointer(inside: false)
        rail.step(elapsed: 0.001, animate: false)
        #expect(rail.width == 64)
    }

    @Test func aStillRailReportsNoChange() {
        var rail = RailMotion()
        let moved = rail.step(elapsed: 0.016, animate: true)
        #expect(!moved)
    }

    @Test func comingBackWhileItClosesOpensItAgainFromWhereItIs() {
        var rail = RailMotion()
        rail.pointer(inside: true)
        rail.step(elapsed: 1, animate: true)
        rail.pointer(inside: false)
        rail.step(elapsed: 0.08, animate: true)
        let halfway = rail.width
        rail.pointer(inside: true)
        rail.step(elapsed: 0.016, animate: true)
        #expect(rail.width > halfway && rail.width < 220)
    }

    /// A tall window keeps the Mac's 40 pt step; the smallest window (540 pt of rail) fits all 14 rows and the version
    /// line by drawing them closer.
    @Test func theRowsFitTheWindow() {
        #expect(RailMotion.rowStep(height: 900, rows: 14) == 40)
        let step = RailMotion.rowStep(height: 540, rows: 14)
        #expect(step < 40 && step >= 30)
        #expect(14 * step + RailMotion.topInset + RailMotion.bottomInset + RailMotion.versionHeight <= 540)
        #expect(RailMotion.rowStep(height: 100, rows: 14) == 30)
        #expect(RailMotion.rowStep(height: 600, rows: 0) == 40)
    }
}
