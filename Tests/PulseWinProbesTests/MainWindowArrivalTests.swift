import Foundation
import Testing

/// A page reads again when it comes to the front, as the Mac's does when it appears. Two ways bring it there: a pick on
/// the rail (`showPage`) and the window shown again with the page it had (WM_SHOWWINDOW). Each had its own list, and the
/// show's lacked Uninstall apps, Weekly report and Crashes, which came back hours old (T113 part 12, 2026-12-06). This
/// reads MainWindow.swift: both ways call the one list, `readOnArrival`, and neither starts a read of its own.
@Suite struct MainWindowArrivalTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin/MainWindow.swift")

    /// The text from `start` up to the first `end` after it.
    static func window(_ text: String, from start: String, to end: String) throws -> String {
        let begin = try #require(text.range(of: start))
        let stop = text.range(of: end, range: begin.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
        return String(text[begin.upperBound..<stop])
    }

    static func ownReads(_ code: String) -> [String] {
        ["startLoginRead(", "startHealthRead(", "startUninstallRead(", "startGoneScan(", "startBackgroundRead(",
         "startGroupHistoryRead(", "startReportRead(", "startCrashRead(", "lookAtLaptop("].filter { code.contains($0) }
    }

    @Test func bothWaysToAPageReadTheOneList() throws {
        let text = try String(contentsOf: Self.file, encoding: .utf8)
        // The show branch: from WM_SHOWWINDOW's case to its `} else {` (the hide branch).
        let shown = try Self.window(text, from: "case UINT(WM_SHOWWINDOW):", to: "} else {")
        #expect(shown.contains("readOnArrival(currentPage)"), "the window's show does not read the page in front")
        #expect(Self.ownReads(shown).isEmpty, "the window's show starts reads of its own: \(Self.ownReads(shown))")
        // showPage: up to the next top-level function.
        let picked = try Self.window(text, from: "func showPage(", to: "\nfunc ")
        #expect(picked.contains("readOnArrival(page)"), "a rail pick does not read the page")
        #expect(Self.ownReads(picked).isEmpty, "showPage starts reads of its own: \(Self.ownReads(picked))")
        // The list itself names every page that reads on arrival.
        let list = try Self.window(text, from: "func readOnArrival(", to: "\n}")
        #expect(Self.ownReads(list).count == 9, "readOnArrival lists \(Self.ownReads(list))")
    }
}
