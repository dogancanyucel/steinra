import Testing
@testable import PulseCore

/// T51 right-to-left on Windows: a page is drawn mirrored, a chart's box is moved but kept left to right inside.
@Suite struct MirrorMapTests {
    let map = MirrorMap(width: 1000)

    @Test func everyColumnLandsMirrored() {
        #expect(map.pixel(0) == 999)
        #expect(map.pixel(999) == 0)
        #expect(map.pixel(100) == 899)
        #expect(map.span(10, 19) == (980, 989))
        #expect(map.turnsText)
    }

    @Test func aBoxLandsAtItsMirroredPlace() {
        // The rail, 60 px at the left, moves to the right edge.
        #expect(map.left(0, width: 60) == 940)
        #expect(map.left(300, width: 200) == 500)
    }

    @Test func aKeptChartMovesButDoesNotTurn() {
        // A chart at 100..<400 lands at 600..<900, its first column first.
        let chart = map.keeping(100..<400)
        #expect(chart.pixel(100) == 600)
        #expect(chart.pixel(399) == 899)
        #expect(chart.span(100, 109) == (600, 609))
        #expect(chart.left(150, width: 44) == 650)
        #expect(!chart.turnsText)
        // Outside it the page is still mirrored.
        #expect(chart.pixel(0) == 999)
        #expect(chart.left(0, width: 60) == 940)
    }

    @Test func aGaugeInsideAKeptChartKeepsTheChartsMap() {
        let chart = map.keeping(100..<400)
        #expect(chart.keeping(200..<250) == chart)
    }

    @Test func aPartOfTheWindowFindsTheColumnsThatLandInIt() {
        // Pixel runs inside, across and outside a kept chart's place (600..<900): every logical column landing in the
        // run lies in the span found, as a part paint's loop needs.
        let chart = map.keeping(100..<400)
        for (from, through): (Int32, Int32) in [(650, 659), (590, 610), (890, 905), (10, 19), (0, 999)] {
            let (lo, hi) = chart.logicalSpan(from, through)
            for x: Int32 in 0..<1000 where (from...through).contains(chart.pixel(x)) {
                #expect((lo...hi).contains(x), "column \(x) lands at \(chart.pixel(x)), outside \(lo)...\(hi)")
            }
        }
        // Inside the kept place, the chart's own columns, not their mirror image.
        #expect(chart.logicalSpan(650, 659).0 <= 150)
        #expect(map.logicalSpan(10, 19) == (980, 989))
    }

    @Test func mirroredTwiceIsWhereItStarted() {
        for x: Int32 in [0, 1, 499, 500, 998, 999] { #expect(map.pixel(map.pixel(x)) == x) }
    }
}
