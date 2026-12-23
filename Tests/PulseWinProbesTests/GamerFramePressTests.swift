import Foundation
import Testing

/// T113 change scan of T115: the game frame's lines are read again every 5 s while the preview is open, and the jobs
/// and programs move with their CPU and memory. A press found its line by its place in the list read now, so a click
/// that came between a read and its repaint paused (no confirmation) or ticked whatever had moved into that place. The
/// presses and the screen reader's names must take the lists as last drawn.
@Suite struct GamerFramePressTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")

    /// A top-level function's body: from its name to the first line that closes it.
    static func body(_ file: String, of function: String) throws -> String {
        let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
        let start = try #require(text.range(of: "func \(function)("), "\(function) not found in \(file)")
        let end = try #require(text.range(of: "\n}", range: start.upperBound..<text.endIndex)).lowerBound
        return String(text[start.upperBound..<end])
    }

    /// T173: the frame listed the first eight heavy jobs and dropped the rest unsaid, so a ninth could be neither seen
    /// nor paused from it. Every one is a line, as the Mac's GamerSection lists them; the lines scroll.
    @Test func everyHeavyJobIsALine() throws {
        let code = try Self.body("GamerFrame.swift", of: "gamerJobItems")
        #expect(code.contains("joinsOrder"))
        #expect(!code.contains("prefix") && !code.contains("GamerPick.shown"), "the job list is cut")
    }

    /// W4: the preview gave reachable buttons, and looked a press's id up, only in a fixed list eight jobs long; a click
    /// lands on the reachable button, so from the ninth job on Pause and Stop... did nothing (seen 2026-12-20: 12 jobs,
    /// list scrolled, six job lines drawn, three with buttons).
    @Test func everyDrawnButtonIsReachableAndPressable() throws {
        let paint = try Self.body("Preview.swift", of: "paintPreview")
        #expect(paint.contains("for (box, target) in targets"), "a drawn button gets no reachable twin")
        #expect(paint.contains("placedPreviewIDs.subtracting(placed)"), "a button no longer drawn stays reachable")
        #expect(paint.contains("WindowOrder.arrange"), "a job's buttons made late stay last in the Tab order")
        let preview = try String(contentsOf: Self.sources.appendingPathComponent("Preview.swift"), encoding: .utf8)
        #expect(!preview.contains("PreviewTarget.all") && !preview.contains("GamerPick.shown"), "a fixed list is back")
        let start = try #require(preview.range(of: "case UINT(WM_COMMAND):"))
        let end = try #require(preview.range(of: "case UINT(WM_DRAWITEM):", range: start.upperBound..<preview.endIndex))
        let command = String(preview[start.upperBound..<end.lowerBound])
        #expect(command.components(separatedBy: "previewTarget(id:").count == 3, "a press is not looked up among the drawn")
    }

    @Test func aPressReachesTheLineAsDrawn() throws {
        for function in ["toggleGamerJob", "stopGamerJob", "toggleGamerTick"] {
            let code = try Self.body("GamerFrame.swift", of: function)
            #expect(code.contains("gamerShown"), "\(function) does not take the list as drawn")
            #expect(!code.contains("gamerJobs[") && !code.contains("gamerLists.all"), "\(function) reads the list read since")
        }
        let paint = try Self.body("GamerFrame.swift", of: "paintGamerFrame")
        #expect(paint.contains("gamerShownJobs = gamerJobs") && paint.contains("gamerShownPrograms = "),
                "the frame's paint does not keep what it draws")
        // The preview's screen-reader names: the part from the first game frame case to the list's last one.
        let preview = try String(contentsOf: Self.sources.appendingPathComponent("Preview.swift"), encoding: .utf8)
        let names = try #require(preview.range(of: "case .gamerJobPause(let i):\n"))
        let namesEnd = try #require(preview.range(of: "case .gamerPauseAll:", range: names.upperBound..<preview.endIndex))
        let spoken = String(preview[names.upperBound..<namesEnd.lowerBound])
        #expect(!spoken.contains("gamerJobs") && !spoken.contains("gamerLists"), "a name reads the list read since")
    }
}
