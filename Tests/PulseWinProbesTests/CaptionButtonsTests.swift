import Foundation
import Testing
@testable import PulseWinProbes

/// T325 (found 2026-12-26 looking at Glass maximized): a maximized window's Minimize, Restore and Close took no click, and Steinra's marks stood 8 px over Windows' own.
@Suite struct CaptionButtonsTests {
    /// The bounds as DWM gave them at 100 %: 1,040 x 780 normal, 1,888 x 1,072 maximized.
    private static func normal(mirrored: Bool = false) -> CaptionButtons? {
        CaptionButtons(left: 887, top: 0, right: 1033, bottom: 30, side: 8, clientTop: 0, isMaximized: false, isMirrored: mirrored, scale: 1)
    }
    private static func maximized(mirrored: Bool = false) -> CaptionButtons? {
        CaptionButtons(left: 1733, top: 0, right: 1879, bottom: 30, side: 8, clientTop: 8, isMaximized: true, isMirrored: mirrored, scale: 1)
    }

    /// Windows' own answer for the normal window, point by point: 885 to 932, 932 to 978, 978 to 1,025, and 1 to 31 from the top.
    @Test func aPointIsOnTheButtonWindowsSays() throws {
        let b = try #require(Self.normal())
        #expect(b.button(x: 884, y: 14) == nil && b.button(x: 885, y: 14) == .minimize && b.button(x: 931, y: 14) == .minimize)
        #expect(b.button(x: 932, y: 14) == .maximize && b.button(x: 978, y: 14) == .maximize && b.button(x: 979, y: 14) == .close && b.button(x: 1_024, y: 14) == .close)
        #expect(b.button(x: 1_000, y: 30) == nil && b.button(x: 1_000, y: 29) == .close)
    }

    @Test func maximizedTheyLieAtTheTopOfTheScreen() throws {
        let b = try #require(Self.maximized())
        #expect(b.y == 0 && b.h == 28 && b.x == 1_725 && b.x + b.w == 1_871)
        // The marks as they are seen there, 1,751 to 1,851 from the client area's corner and 9 to 18 from its top.
        #expect(b.button(x: 1_756, y: 13) == .minimize && b.button(x: 1_801, y: 13) == .maximize && b.button(x: 1_846, y: 13) == .close)
        #expect(b.button(x: 1_846, y: 0) == .close && b.button(x: 1_871, y: 0) == .close, "the screen's corner closes, as everywhere in Windows")
        #expect(b.button(x: 1_846, y: 28) == nil && b.button(x: 1_700, y: 13) == nil && b.button(x: 1_846, y: -1) == nil)
        #expect(try #require(Self.maximized(mirrored: true)).x == 1_723 && #require(Self.normal(mirrored: true)).x == 879)
    }

    @Test func noBoundsAreNoButtons() {
        #expect(CaptionButtons(left: 0, top: 0, right: 0, bottom: 0, side: 8, clientTop: 8, isMaximized: true, isMirrored: false, scale: 1) == nil)
    }

    /// The window asks it where Windows' own test finds nothing, and does what the pressed one is for. The app target has no test module: its source is read.
    @Test func theMaximizedWindowAnswersForItsButtons() throws {
        let window = try String(contentsOf: GraphiteLookTests.sources.appendingPathComponent("MainWindow.swift"), encoding: .utf8)
        #expect(window.contains("        if IsZoomed(window), let button = captionButtons(window)?.button(x: Double(point.x), y: Double(point.y)) { return button.hit }\n"))
        #expect(window.contains("        PostMessageW(window, UINT(WM_SYSCOMMAND), WPARAM(pressed.command), lParam)\n"))
        for line in ["case .minimize: SC_MINIMIZE", "case .maximize: SC_RESTORE", "case .close: SC_CLOSE", "case .minimize: LRESULT(HTMINBUTTON)", "case .maximize: LRESULT(HTMAXBUTTON)", "case .close: LRESULT(HTCLOSE)"] {
            #expect(window.contains(line), "\(line)")
        }
    }
}
