import Foundation
import Testing
import WinSDK
@testable import PulseWinProbes

/// What a thread of its own is asked, and what it found.
private final class Asked<T>: @unchecked Sendable {
    let look: () -> T
    var found: T?
    init(_ look: @escaping () -> T) { self.look = look }
}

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

    static let heading = WindowOrder.Part(id: 1, place: RECT(left: 0, top: 0, right: 90, bottom: 40), pressable: false)
    static let pill = WindowOrder.Part(id: 2, place: RECT(left: 60, top: 5, right: 80, bottom: 25), pressable: true)
    static let row = WindowOrder.Part(id: 3, place: RECT(left: 0, top: 50, right: 90, bottom: 90), pressable: true)
    static let minus = WindowOrder.Part(id: 4, place: RECT(left: 70, top: 60, right: 85, bottom: 80), pressable: true)

    /// A click belongs to the last pressable part drawn there: a pill on a heading, a row's own button on the row (T223).
    @Test func aClickIsTheLastPressablePartsThere() {
        let parts = [Self.heading, Self.pill, Self.row, Self.minus]
        func at(_ x: Int32, _ y: Int32) -> Int32? { WindowOrder.pressed(at: POINT(x: x, y: y), parts) }
        #expect(at(70, 10) == 2 && at(10, 10) == nil, "the heading itself takes none")
        #expect(at(75, 70) == 4 && at(10, 70) == 3, "the minus ticked the folder it was to take off the list")
        #expect(at(60, 5) == 2 && at(80, 5) == nil && at(60, 25) == nil, "the edges as Windows counts them")
    }

    /// T223, W5: what Windows says of notifications, taken for what it says of a full-screen program.
    @Test func onlyAFullScreenAnswerSpeaksOfOne() {
        #expect([2, 3].allSatisfy { WindowOrder.fullScreenOpen(notificationState: $0, was: false) } && [5, 6].allSatisfy { !WindowOrder.fullScreenOpen(notificationState: $0, was: true) })
        for says in [0, 1, 4, 7, 99] as [Int32] { #expect(WindowOrder.fullScreenOpen(notificationState: says, was: true) && !WindowOrder.fullScreenOpen(notificationState: says, was: false), "\(says)") }
    }

    /// What `look` finds on a desktop of its own, made for it and gone with it. On his, another program's window that stays on top, a full-screen one or the lock
    /// screen lay over the test's windows and took the click meant for them (red three times on 2026-12-23), and they flashed on his screen. Windows lets a thread
    /// without windows change its desktop, so `look` has a thread to itself; what it found is judged outside it, where `#expect` knows its test.
    static func onADesktopOfItsOwn<T>(_ look: @escaping () -> T) throws -> T {
        let asked = Asked(look), done = DispatchSemaphore(value: 0)
        Thread {
            let his = GetThreadDesktop(GetCurrentThreadId())
            if let own = withWide("steinra-test-" + UUID().uuidString, { CreateDesktopW($0, nil, nil, 0, DWORD(GENERIC_ALL), nil) }) {
                if SetThreadDesktop(own) { asked.found = asked.look() }
                SetThreadDesktop(his)
                CloseDesktop(own)
            }
            done.signal()
        }.start()
        done.wait()
        return try #require(asked.found, "Windows gave no desktop")
    }

    /// The same asked of Windows itself: real buttons in drawn order, answering as Steinra's do.
    @Test func windowsGivesTheClickToThatButton() throws {
        let answers: SUBCLASSPROC = { button, message, wParam, lParam, _, _ in
            if message == UINT(WM_NCHITTEST), let button, WindowOrder.passesOn(button, lParam, [WindowOrderTests.heading, WindowOrderTests.pill, WindowOrderTests.row, WindowOrderTests.minus]) {
                return LRESULT(HTTRANSPARENT)
            }
            return DefSubclassProc(button, message, wParam, lParam)
        }
        let points: [(Int32, Int32)] = [(70, 10), (75, 70), (10, 10), (10, 70)]
        let found = try Self.onADesktopOfItsOwn { () -> [[Int32]] in
            guard let parent = window(100, 100) else { return [] }
            defer { DestroyWindow(parent) }
            let made = [Self.heading, Self.pill, Self.row, Self.minus].map { part -> HWND in
                let one = button(parent, Int(part.id)), place = part.place
                SetWindowPos(one, nil, place.left, place.top, place.right - place.left, place.bottom - place.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
                return one
            }
            /// Windows' own way: the top child at the point is asked, and the next one under it when that one lets the click through.
            func clicked() -> [Int32] {
                points.map { x, y in
                    var point = POINT(x: x, y: y)
                    ClientToScreen(parent, &point)
                    return WindowFromPoint(point).map { GetDlgCtrlID($0) } ?? -1
                }
            }
            let drawn = clicked()
            for one in made { SetWindowSubclass(one, answers, 1, 0) }
            return [drawn, clicked(), WindowOrder.children(of: parent).map { GetDlgCtrlID($0) }]
        }
        try #require(found.count == 3)
        #expect(found[0] == [1, 3, 1, 3], "in drawn order the first drawn lies on top: the fault")
        #expect(found[1] == [2, 4, 1, 3], "the pill's and the minus's clicks are theirs, the rest is where it was")
        #expect(found[2] == [1, 2, 3, 4], "Tab and a screen reader go as drawn")
    }

    /// T223, D4: Windows calls a program that covers the strip and a layer that lets clicks through the same thing, full screen; only under the first one is it
    /// out of sight.
    @Test func aBarUnderAClickThroughLayerIsInSight() throws {
        let place = RECT(left: 40, top: 40, right: 100, bottom: 60)
        let seen = try Self.onADesktopOfItsOwn { () -> [Bool] in
            guard let bar = window(60, 20) else { return [] }
            defer { DestroyWindow(bar) }
            SetWindowPos(button(bar, 1), nil, 0, 0, 60, 20, UINT(SWP_NOZORDER | SWP_NOACTIVATE))  // the label's own
            var seen = [WindowOrder.isInSight(bar, at: place)]
            guard let layer = window(60, 20, WS_EX_LAYERED | WS_EX_TRANSPARENT) else { return seen }
            SetLayeredWindowAttributes(layer, 0, 5, DWORD(LWA_ALPHA))
            seen.append(WindowOrder.isInSight(bar, at: place))
            DestroyWindow(layer)
            guard let film = window(60, 20) else { return seen }
            defer { DestroyWindow(film) }
            return seen + [WindowOrder.isInSight(bar, at: place)]
        }
        #expect(seen == [true, true, false], "alone, under a layer that lets clicks through (its glass would have stood still for as long as the layer did), under a film")
    }

    /// T267: a click on the strip took the keyboard. The click itself is tried live by `scripts/windows/focus-probe.ps1`: Windows alone decides whom one brings to the front.
    @Test func noClickBringsTheStripToTheFront() {
        #expect(WindowOrder.stripStyle & DWORD(WS_EX_NOACTIVATE) != 0)
        #expect(WindowOrder.stripStyle & DWORD(WS_EX_TOPMOST) != 0 && WindowOrder.stripStyle & DWORD(WS_EX_TOOLWINDOW) != 0, "over the others, and in no taskbar")
    }

    /// T267: Windows' own button takes the focus as it is pressed, and its window is the active one, the strip's style or not; so the label answers its clicks itself.
    @Test func aClickOnTheLabelLeavesTheKeyboardWhereItIs() throws {
        let quiet: SUBCLASSPROC = { button, message, wParam, lParam, _, _ in
            guard let button, [UINT(WM_LBUTTONDOWN), UINT(WM_LBUTTONUP)].contains(message) else { return DefSubclassProc(button, message, wParam, lParam) }
            return WindowOrder.quietClick(button, message, lParam)
        }
        let counts: SUBCLASSPROC = { window, message, wParam, lParam, _, _ in
            if message == UINT(WM_COMMAND), wParam == 7 { WindowOrderTests.clicks += 1 }
            return DefSubclassProc(window, message, wParam, lParam)
        }
        let inside = LPARAM(5 << 16 | 5), beside = LPARAM(5 << 16 | 500)
        let found = try Self.onADesktopOfItsOwn { () -> [String] in
            [false, true].map { isQuiet in
                func made(_ style: DWORD) -> HWND? {
                    withWide("STATIC") { kind in withWide("") { CreateWindowExW(style, kind, $0, DWORD(WS_POPUP) | DWORD(WS_VISIBLE), 40, 40, 60, 20, nil, nil, nil, nil) } }
                }
                guard let program = made(0), let strip = made(WindowOrder.stripStyle) else { return "no windows" }
                defer { DestroyWindow(strip); DestroyWindow(program) }
                SetWindowSubclass(strip, counts, 1, 0)
                let label = button(strip, 7)
                SetWindowPos(label, nil, 0, 0, 60, 20, UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW))
                if isQuiet { SetWindowSubclass(label, quiet, 1, 0) }
                SetActiveWindow(program)
                guard GetActiveWindow() == program else { return "the program never had it" }
                WindowOrderTests.clicks = 0
                SendMessageW(label, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), inside)
                SendMessageW(label, UINT(WM_LBUTTONUP), 0, inside)
                let one = WindowOrderTests.clicks, active = GetActiveWindow()
                SendMessageW(label, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), inside)
                SendMessageW(label, UINT(WM_LBUTTONUP), 0, beside)
                return "\(active == strip ? "the strip" : active == program ? "the program" : "nobody"), clicks \(one) and \(WindowOrderTests.clicks - one)"
            }
        }
        // Windows' own hears of a release beside it by the mouse's move there, which nobody sends here: only whose keyboard it is counts of that one.
        #expect(found.first?.hasPrefix("the strip, clicks 1") == true, "the cause: \(found)")
        #expect(found.last == "the program, clicks 1 and 0", "\(found)")
    }
    nonisolated(unsafe) static var clicks = 0

    /// A window that stays on top and takes clicks, 40 points in from the desktop's corner.
    func window(_ width: Int32, _ height: Int32, _ more: Int32 = 0) -> HWND? {
        withWide("STATIC") { kind in withWide("") {
            CreateWindowExW(DWORD(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST | more), kind, $0, DWORD(WS_POPUP) | DWORD(WS_VISIBLE) | 0x100, 40, 40, width, height, nil, nil, nil, nil)
        }}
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
