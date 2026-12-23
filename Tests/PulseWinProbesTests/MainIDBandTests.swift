import Foundation
import PulseWinProbes
import Testing

/// T202 (G5-4): the main window's row bands had no end, so a long list ran into the next band and a press reached
/// another row's button (the 600th Clean up disk row was Uninstall app's first). Bands are now disjoint, end below
/// WM_COMMAND's 16 bits, miss every fixed id, and a row past its band gets no id at all.
@Suite struct MainIDBandTests {
    static let window = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin/MainWindow.swift")

    func range(_ band: MainIDBand) -> ClosedRange<Int32> {
        let l = band.layout
        return l.start...(l.start + l.stride * l.capacity - 1)
    }

    @Test func bandsAreDisjointAndFitSixteenBits() {
        let all = MainIDBand.allCases
        for (i, a) in all.enumerated() {
            #expect(range(a).upperBound <= 0xFFFF, "\(a)")
            for b in all[(i + 1)...] { #expect(!range(a).overlaps(range(b)), "\(a) meets \(b)") }
        }
    }

    @Test func aRowPastItsBandHasNoId() {
        for band in MainIDBand.allCases {
            let l = band.layout
            #expect(band.id(Int(l.capacity) - 1, l.stride - 1) == range(band).upperBound)
            #expect(band.id(Int(l.capacity)) == MainIDBand.none, "\(band)")
            #expect(band.id(-1) == MainIDBand.none && band.id(0, l.stride) == MainIDBand.none, "\(band)")
        }
    }

    /// Every fixed id in the window's switch lies outside every band.
    @Test func noFixedIdLiesInABand() throws {
        let text = try String(contentsOf: Self.window, encoding: .utf8)
        let start = try #require(text.range(of: "    var id: Int32 {"))
        let end = try #require(text.range(of: "\n    }\n}", range: start.upperBound..<text.endIndex))
        let fixed = text[start.upperBound..<end.lowerBound].split(separator: "\n").compactMap { line -> Int32? in
            guard let colon = line.range(of: ": ") else { return nil }
            return Int32(line[colon.upperBound...].prefix { $0.isNumber })
        }
        #expect(fixed.count >= 60, "the id switch was not read: \(fixed.count)")
        for id in fixed {
            #expect(!MainIDBand.allCases.contains { range($0).contains(id) }, "fixed id \(id) lies in a band")
        }
    }
}
