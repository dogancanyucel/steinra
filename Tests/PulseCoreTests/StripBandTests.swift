import Testing
@testable import PulseCore

/// T201 (owner 2026-12-20): no title bar stays under the always-on-top strip. The laptop's numbers: band 48-1920 x 0-24
/// (a 48 px taskbar on the left), work area from 24; Windows' Snap left a restored window's top at 12.
@Suite struct StripBandTests {
    static let band = StripBand.Box(left: 48, top: 0, right: 1920, bottom: 24)
    static let work = StripBand.Box(left: 48, top: 24, right: 1920, bottom: 1080)

    static func window(top: Int32, left: Int32 = 455, bottom: Int32? = nil, restored: Bool = true, movable: Bool = true,
                       onPurpose: Bool = false) -> StripBand.Seen {
        StripBand.Seen(frame: StripBand.Box(left: left, top: top, right: left + 686, bottom: bottom ?? top + 393),
                       restored: restored, movable: movable, placedOnPurpose: onPurpose)
    }

    @Test func aWindowWhoseTopLiesInTheBandComesDownToTheWorkArea() {
        // The measured case: Snap's restore place, 12 px down the band.
        #expect(StripBand.newTop(Self.window(top: 12), band: Self.band, work: Self.work) == 24)
        #expect(StripBand.newTop(Self.window(top: 0), band: Self.band, work: Self.work) == 24)
        #expect(StripBand.newTop(Self.window(top: 23), band: Self.band, work: Self.work) == 24)
        // Overlapping the band only at its left end still hides the title bar's end.
        #expect(StripBand.newTop(Self.window(top: 5, left: -600), band: Self.band, work: Self.work) == 24)
    }

    @Test func windowsBelowBesideOrAboveTheBandStay() {
        #expect(StripBand.newTop(Self.window(top: 24), band: Self.band, work: Self.work) == nil)
        #expect(StripBand.newTop(Self.window(top: 300), band: Self.band, work: Self.work) == nil)
        // Beside it: over the left taskbar's column only.
        #expect(StripBand.newTop(Self.window(top: 5, left: -700), band: Self.band, work: Self.work) == nil)
        // On a screen above whose bottom dips into the band: its title bar is up there, not under the strip.
        #expect(StripBand.newTop(Self.window(top: -500, bottom: 10), band: Self.band, work: Self.work) == nil)
    }

    @Test func onlyRestoredWindowsMovedByHandAreMoved() {
        // Maximized or minimized: the shell places it. Borderless (a game, a splash): no title bar to reach.
        #expect(StripBand.newTop(Self.window(top: 12, restored: false), band: Self.band, work: Self.work) == nil)
        #expect(StripBand.newTop(Self.window(top: 12, movable: false), band: Self.band, work: Self.work) == nil)
        // Always on top or a tool window: another bar, an overlay, placed there on purpose.
        #expect(StripBand.newTop(Self.window(top: 12, onPurpose: true), band: Self.band, work: Self.work) == nil)
    }

    @Test func nothingMovesWhileTheBandIsNotReserved() {
        // Steinra away (an install, a restart) or the shell not answering: the work area starts at the screen's top.
        let open = StripBand.Box(left: 48, top: 0, right: 1920, bottom: 1080)
        #expect(StripBand.newTop(Self.window(top: 12), band: Self.band, work: open) == nil)
        #expect(StripBand.newTop(Self.window(top: 12), band: StripBand.Box(left: 0, top: 0, right: 0, bottom: 0),
                                 work: Self.work) == nil)
    }

    @Test func aWindowItsProgramPutsRightBackIsLeftAloneForAWhile() {
        var moves = StripBand.Moves()
        // A program that puts it back at once: the 2 s sweep moves it at 0, 2, 4; the fourth is refused.
        let firstThree = [0.0, 2, 4].map { moves.mayMove(7, now: $0) }
        #expect(firstThree == [true, true, true])
        let fourth = moves.mayMove(7, now: 6)
        #expect(!fourth, "a third quick return in a row fights the program")
        let soon = moves.mayMove(7, now: 300)
        #expect(!soon, "left alone for ten minutes")
        let after = moves.mayMove(7, now: 607)
        #expect(after, "a closed window's handle goes to a new one: tried again after ten minutes")
        // Another window is not held by it.
        let other = moves.mayMove(8, now: 6)
        #expect(other)
    }

    /// Measured 2026-12-20 on the first build: three restores of one window in a minute, each moved down by Steinra,
    /// left the fourth restore under the band for good. The owner's own snaps are never a program's fight.
    @Test func theOwnersSnapsAndRestoresAreMovedEveryTime() {
        var moves = StripBand.Moves()
        // Restored, moved; snapped and restored again a few seconds later, again and again.
        let restores = [0.0, 5, 10, 15, 20, 25, 30, 40, 50].map { moves.mayMove(9, now: $0) }
        #expect(restores == Array(repeating: true, count: 9))
        // One quick return between slow ones does not add up: 0, 2 (quick), 10, 12 (quick), 20, 22 (quick).
        let mixed = [100.0, 102, 110, 112, 120, 122].map { moves.mayMove(10, now: $0) }
        #expect(mixed == Array(repeating: true, count: 6))
        // The record keeps only windows moved within the last 3 s.
        #expect(moves.last.keys.sorted() == [10])
    }
}
