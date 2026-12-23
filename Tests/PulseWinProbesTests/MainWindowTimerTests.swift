import Foundation
import Testing

/// The main window reads nothing while hidden (`refreshMain` returns at once), so a timer of its own left running then
/// only wakes the machine. Free up memory's 1 s quit timer did, each second until the window came back (T113 part 5,
/// 2026-12-06). This reads the PulseWin sources: every timer set on the main window is stopped where it hides.
@Suite struct MainWindowTimerTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")

    @Test func everyMainWindowTimerStopsWhenTheWindowHides() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".swift") }
        var timers: Set<String> = []
        for name in files {
            let text = try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8)
            for line in text.components(separatedBy: "\n") {
                let code = line.components(separatedBy: "//").first ?? ""
                // SetTimer(mainWindow, <id>, ...) anywhere, SetTimer(window, <id>, ...) inside the main window's file.
                for owner in ["SetTimer(mainWindow, ", name == "MainWindow.swift" ? "SetTimer(window, " : nil].compactMap({ $0 }) {
                    guard let start = code.range(of: owner) else { continue }
                    timers.insert(String(code[start.upperBound...].prefix { $0 != "," }))
                }
            }
        }
        #expect(timers.contains("quitTimer") && timers.contains("runningTimer"), "timers not found: \(timers)")
        let main = try String(contentsOf: Self.sources.appendingPathComponent("MainWindow.swift"), encoding: .utf8)
        // The hide branch: from WM_SHOWWINDOW's `} else {` up to the next case of the window procedure.
        let show = try #require(main.range(of: "case UINT(WM_SHOWWINDOW):"))
        let rest = main[show.upperBound...]
        let hide = try #require(rest.range(of: "} else {"))
        // Required: with no next case the window ran to the file's end, and any KillTimer there would have passed it.
        let end = try #require(rest.range(of: "case UINT(", range: hide.upperBound..<rest.endIndex)).lowerBound
        let branch = String(rest[hide.upperBound..<end])
        // resetRail stops the rail's own timer.
        let missing = timers.filter { !branch.contains("KillTimer(window, \($0))") && !($0 == "railTimer" && branch.contains("resetRail(window)")) }
        #expect(missing.isEmpty, "a main window timer left running while the window is hidden: \(missing.sorted())")
        // Minimized, the window gets no WM_SHOWWINDOW and still counts as visible: the same timers stop there (G5-11).
        let small = try MeasuringCopyTests.window(try MeasuringCopyTests.source("MainWindow.swift"),
                                                  from: "if wParam == WPARAM(SIZE_MINIMIZED) {", to: "return 0")
        let left = timers.filter { !small.contains("KillTimer(window, \($0))") && !($0 == "railTimer" && small.contains("resetRail(window)")) }
        #expect(left.isEmpty, "a main window timer left running while the window is minimized: \(left.sorted())")
        let source = try MeasuringCopyTests.source("MainWindow.swift")
        #expect(source.contains("var mainSeen: Bool { mainWindow.map { IsWindowVisible($0) && !IsIconic($0) } ?? false }"))
        let refresh = try MeasuringCopyTests.window(source, from: "func refreshMain() {", to: "\n}\n")
        #expect(refresh.contains("guard mainSeen else { return }"), "a minimized window still walks every process")
        // T223, D5: a page shown in a minimized window was read there, and again as the window came back.
        #expect(try MeasuringCopyTests.window(source, from: "func showPage(_ page: RailPage) {", to: "\n}\n").contains("if mainSeen { readOnArrival(page) }"))
        // D6: back from the taskbar all of it starts again but the rail's timer, which its next move starts.
        let back = try MeasuringCopyTests.window(source, from: "if mainMinimized {\n", to: "\n        }\n")
        #expect(back.contains("mainMinimized = false") && back.contains("readOnArrival(currentPage)"))
        for timer in timers where timer != "railTimer" && small.contains("KillTimer(window, \(timer))") { #expect(back.contains("SetTimer(window, \(timer), "), "\(timer) stands still for good") }
    }
}
