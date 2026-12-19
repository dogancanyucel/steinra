import Foundation
import Testing
@testable import PulseCore

/// T173: a My jobs row's controls at the 820 pt window minimum (row text from 38 pt, controls to 704 pt), with an
/// arriving job's four controls as Segoe UI measures them on the laptop: Stop…, Leave running, Add now, joins in 10 s.
@Suite struct RowControlsTests {
    static let left = 38.0, end = 704.0

    func layout(_ widths: [Double]) -> RowControls {
        RowControls(widths: widths, left: Self.left, end: Self.end, minimum: 160)
    }

    func neverPastTheLeftEdge(_ widths: [Double], _ row: RowControls) {
        for (wide, place) in zip(widths, row.places) { #expect(place.right - wide >= Self.left && place.right <= Self.end) }
    }

    @Test func englishStaysBesideTheName() {
        let widths = [66.0, 116, 83, 153]
        let row = layout(widths)
        #expect(row.inline && row.lines == 0)
        #expect(row.places.map(\.right) == [704, 630, 506, 415])
        #expect(row.textRight == 254, "the name keeps 216 pt")
        neverPastTheLeftEdge(widths, row)
    }

    @Test func russianGoesUnderTheNameOnOneLine() {
        let widths = [112.0, 173, 136, 200]   // beside the name it left -85 pt: the controls covered it
        let row = layout(widths)
        #expect(!row.inline && row.lines == 1)
        #expect(row.places.map(\.line) == [0, 0, 0, 0])
        #expect(row.textRight == Self.end, "the name has the whole row")
        neverPastTheLeftEdge(widths, row)
    }

    @Test func malayalamTakesASecondLine() {
        let widths = [113.0, 147, 165, 225]
        let row = layout(widths)
        #expect(!row.inline && row.lines == 2)
        #expect(row.places.map(\.line) == [0, 0, 0, 1])
        #expect(row.places[3].right == Self.end, "a new line starts at the right edge again")
        neverPastTheLeftEdge(widths, row)
    }

    @Test func noControlsLeaveTheNameTheRow() {
        let row = layout([])
        #expect(row.inline && row.places.isEmpty && row.textRight == Self.end)
    }
}
