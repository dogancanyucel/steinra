import Foundation
import Testing
@testable import PulseCore

/// T185: the Windows captions and count tiles at the 820 pt window minimum (rail 64 pt, page sides 24 pt: a row 708 pt wide).
@Suite struct CaptionFitTests {
    @Test func aCaptionThatFitsKeepsItsTracking() {
        #expect(CaptionFit.choose(tracked: 90, plain: 80, room: 112) == .tracked)
        #expect(CaptionFit.choose(tracked: 112, plain: 100, room: 112) == .tracked, "exactly its room still fits")
    }

    @Test func theTrackingGoesBeforeTheWords() {
        #expect(CaptionFit.choose(tracked: 120, plain: 104, room: 112) == .plain)
    }

    @Test func wordsWiderThanTheRoomWrap() {
        #expect(CaptionFit.choose(tracked: 150, plain: 130, room: 112) == .wrapped)
    }

    @Test func fourTilesShareTheRowAndKeepTheirSides() {
        let row = TileRow(count: 4, width: 708)
        #expect(row.tileWidth == 168)
        #expect(row.captionRoom == 134, "the dot stands before it")
        #expect(4 * row.tileWidth + 3 * TileRow.gap == 708)
    }

    @Test func aRowIsAsTallAsItsTallestCaption() {
        let row = TileRow(count: 4, width: 708)
        #expect(row.height(captions: [14, 14, 14, 14]) == 78, "one line each: the tile the Mac draws")
        #expect(row.height(captions: [14, 28, 14, 14]) == 92, "one caption on two lines grows the whole row")
        #expect(row.height(captions: []) == 78)
    }

    @Test func aTitleThatFitsKeepsItsSize() {
        #expect(FontFit.size(26, smallest: 14) { _ in true } == 26)
    }

    @Test func aLongTitleShrinksToTheFirstSizeThatFits() {
        // Tamil's Updates title: 780 pt at 26 pt in a 484 pt room, about 30 pt of width a point of size.
        var asked: [Int32] = []
        let size = FontFit.size(26, smallest: 14) { asked.append($0); return Double($0) * 30 <= 484 }
        #expect(size == 16)
        #expect(asked == [26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16])
    }

    @Test func theMacsScaleFactorSetsTheSmallest() {
        #expect(FontFit.smallest(of: 22) == 16, "0.7 of 22 is 15.4, rounded up as the Mac never draws under 0.7")
        #expect(FontFit.smallest(of: 12) == 9)
    }

    @Test func aTitleThatNeverFitsStopsAtTheSmallest() {
        #expect(FontFit.size(26, smallest: 14) { _ in false } == 14)
    }

    @Test func aReadingsWidestShapeHasEightsForItsDigits() {
        #expect(FontFit.widestDigits("5,700 kuzungulira/mphindi") == "8,888 kuzungulira/mphindi")
        #expect(FontFit.widestDigits("11,6 გიგაბაიტი") == "88,8 გიგაბაიტი")
        #expect(FontFit.widestDigits("١٢ GB") == "١٢ GB", "only ASCII digits: another script's digits stay its own")
    }

    @Test func pillsShareWhatTheirWordsLeave() {
        // The preview's mode row: 276 pt, 6 apart; Russian's three modes with their padding.
        let widths = PillRow.widths(natural: [52, 140, 60], total: 276, gap: 6)
        #expect(widths == [56, 144, 64])
        #expect(widths.map { $0.reduce(0, +) + 12 } == 276, "the row is filled exactly")
    }

    @Test func pillsThatAllFitAnEqualShareStayEqual() {
        #expect(PillRow.widths(natural: [60, 80, 50], total: 276, gap: 6) == [88, 88, 88], "English keeps its even row")
    }

    @Test func pillsThatNeedMoreThanTheRowAskForASmallerSize() {
        #expect(PillRow.widths(natural: [100, 140, 40], total: 276, gap: 6) == nil)
        #expect(PillRow.widths(natural: [], total: 276, gap: 6) == [])
    }

    @Test func twoTilesHalveTheRow() {
        let row = TileRow(count: 2, width: 708)
        #expect(row.tileWidth == 348)
    }

    @Test func aCauseOnOneLineKeepsTheCardItWasDrawnIn() {
        #expect(CauseCard.textTop(caption: 14) == 33, "the sentence's old place under the caption")
        #expect(CauseCard.height(caption: 14, text: 19) == 70)
    }

    @Test func aCauseOnThreeLinesGrowsTheCard() {
        // The stuck reporter's sentence at 820 pt: three lines of 14 pt semibold, about 19 pt each.
        #expect(CauseCard.height(caption: 14, text: 57) == 33 + 57 + 15)
        #expect(CauseCard.height(caption: 28, text: 57) == 47 + 57 + 15, "a wrapped caption pushes the sentence down")
    }
}
