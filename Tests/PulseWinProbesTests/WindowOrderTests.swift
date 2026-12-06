import Testing
import WinSDK
@testable import PulseWinProbes

/// T51-tab: a button made later is put back in the drawn order, which Tab and UI Automation follow.
@Suite struct WindowOrderTests {
    func button(_ parent: HWND, _ id: Int) -> HWND {
        withWide("BUTTON") { kind in withWide("") {
            CreateWindowExW(0, kind, $0, DWORD(WS_CHILD | WS_TABSTOP | WS_VISIBLE), 0, 0, 10, 10, parent, HMENU(bitPattern: id), nil, nil)
        }}!
    }

    @Test func childrenTakeTheArrangedOrderAndTabFollowsIt() throws {
        let parent = try #require(withWide("STATIC") { kind in withWide("") {
            CreateWindowExW(0, kind, $0, DWORD(WS_POPUP), 0, 0, 100, 100, nil, nil, nil, nil)
        }})
        defer { DestroyWindow(parent) }
        let first = button(parent, 1), second = button(parent, 2), late = button(parent, 3)
        // Made in this order, they read in it: the late one last.
        #expect(WindowOrder.children(of: parent) == [first, second, late])
        WindowOrder.arrange([first, late, second])
        #expect(WindowOrder.children(of: parent) == [first, late, second])
        // The dialog manager's Tab from the first goes to the late one now.
        #expect(GetNextDlgTabItem(parent, first, false) == late)
        WindowOrder.arrange([late, first, second])
        #expect(WindowOrder.children(of: parent) == [late, first, second])
    }

    func popup(topmost: Bool) throws -> HWND {
        try #require(withWide("STATIC") { kind in withWide("") {
            CreateWindowExW(DWORD(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | (topmost ? WS_EX_TOPMOST : 0)), kind, $0,
                            DWORD(WS_POPUP) | DWORD(WS_VISIBLE), -3000, -3000, 10, 10, nil, nil, nil, nil)
        }})
    }

    /// Top-level windows' places in Windows' Z-order, top first.
    func place(_ window: HWND) -> Int {
        var index = 0
        var next = GetTopWindow(nil)
        while let current = next {
            if current == window { return index }
            index += 1
            next = GetWindow(current, UINT(GW_HWNDNEXT))
        }
        return -1
    }

    func isTopmost(_ window: HWND) -> Bool { GetWindowLongW(window, GWL_EXSTYLE) & WS_EX_TOPMOST != 0 }

    /// T63, 2026-12-06: while Windows reports a full-screen program the strip goes under every window and stays shown
    /// (a click-through full-screen frame made it vanish when it was hidden), and is on top again once the report ends.
    @Test func barStepsUnderAFullScreenProgramShownAndComesBackOnTop() throws {
        let bar = try popup(topmost: true)
        defer { DestroyWindow(bar) }
        let program = try popup(topmost: false)
        defer { DestroyWindow(program) }
        #expect(isTopmost(bar) && place(bar) < place(program))

        WindowOrder.stepAside(bar, fullScreenOpen: true)
        #expect(IsWindowVisible(bar))
        #expect(!isTopmost(bar))
        #expect(place(program) < place(bar), "a full-screen program covers the bar")

        WindowOrder.stepAside(bar, fullScreenOpen: false)
        #expect(IsWindowVisible(bar))
        #expect(isTopmost(bar))
        #expect(place(bar) < place(program))
    }
}
