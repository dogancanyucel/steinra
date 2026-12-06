import Foundation  // not CoreGraphics: PulseCore's tests run on Windows too
import Testing
@testable import PulseCore

/// T74: the preview's window after Optimize's list closed — 612 pt tall around a 499 pt panel (measured 2026-11-22).
@Suite struct PanelFitTests {
    /// Screen coordinates, y up: the window hangs from y = 1932 under the external screen's menu bar.
    static let grown = CGRect(x: 2796, y: 1932 - 612, width: 280, height: 612)

    @Test func shrinksToThePanelKeepingTheTopEdge() throws {
        let r = try #require(PanelFit.contentRect(current: Self.grown, height: 499))
        #expect(r.height == 499)
        #expect(r.maxY == Self.grown.maxY)
        #expect(r.minX == Self.grown.minX && r.width == 280)
    }

    @Test func growsDownwardWhenARowArrives() throws {
        let small = CGRect(x: 10, y: 500, width: 280, height: 499)
        let r = try #require(PanelFit.contentRect(current: small, height: 612))
        #expect(r.maxY == small.maxY && r.minY == small.maxY - 612)
    }

    @Test func leavesAFittingWindowAlone() {
        #expect(PanelFit.contentRect(current: Self.grown, height: 612) == nil)
        #expect(PanelFit.contentRect(current: Self.grown, height: 612.3) == nil)
    }

    /// Before the first layout the measured height is 0; the window must not collapse to nothing.
    @Test func ignoresAnUnmeasuredHeight() {
        #expect(PanelFit.contentRect(current: Self.grown, height: 0) == nil)
    }

    /// T101: the gamer lists get what the laptop's 897 pt screen leaves under their start and above the buttons, and
    /// never under the minimum on a crowded preview.
    @Test func theGamerListsTakeOnlyWhatTheScreenLeaves() {
        #expect(PanelFit.listRoom(screen: 897, top: 580, below: 100) == CGFloat(897 - 580 - 100 - 16))
        #expect(PanelFit.listRoom(screen: 897, top: 800, below: 100) == PanelFit.listMinimum)
    }
}
