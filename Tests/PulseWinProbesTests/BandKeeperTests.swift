import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T201: real windows, made off every screen (y 3000 on the laptop's one 1080 px screen) under a band placed there, so
/// nothing shows on the owner's desktop: the one whose title bar lies in the band comes down to the work area's top,
/// keeping its size; a borderless one and an always-on-top one stay.
@Suite(.serialized) struct BandKeeperTests {
    static let band = StripBand.Box(left: 0, top: 3000, right: 1600, bottom: 3024)
    static let work = StripBand.Box(left: 0, top: 3024, right: 1600, bottom: 4000)

    /// A shown, not activated top-level window at (200, `top`) in physical pixels.
    func window(style: UInt32, extended: UInt32 = 0, top: Int32) throws -> HWND {
        // Steinra is per-monitor aware: the test's window is made and read the same way.
        let before = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))
        defer { SetThreadDpiAwarenessContext(before) }
        let made = try #require(withWide("STATIC") { kind in withWide("band test") {
            CreateWindowExW(DWORD(extended), kind, $0, DWORD(style), 200, top, 500, 300, nil, nil, nil, nil)
        }})
        ShowWindow(made, SW_SHOWNOACTIVATE)
        return made
    }

    func frame(_ window: HWND) -> RECT {
        var r = RECT()
        DwmGetWindowAttribute(window, 9, &r, DWORD(MemoryLayout<RECT>.size))
        return r
    }

    @Test func aTitledWindowInTheBandComesDownKeepingItsSize() throws {
        let before = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))
        defer { SetThreadDpiAwarenessContext(before) }
        let w = try window(style: UInt32(WS_OVERLAPPEDWINDOW), top: 3010)
        defer { DestroyWindow(w) }
        let was = frame(w)
        #expect(was.top >= 3000 && was.top < 3024, "set-up: frame top \(was.top) is not in the band")
        var moves = StripBand.Moves()
        #expect(BandKeeper.keepClear(w, band: Self.band, work: Self.work, moves: &moves, now: 0))
        let now = frame(w)
        #expect(now.top == 3024, "frame top \(now.top)")
        #expect(now.bottom - now.top == was.bottom - was.top && now.left == was.left && now.right == was.right)
        // Below the band now: the next sweep leaves it.
        #expect(!BandKeeper.keepClear(w, band: Self.band, work: Self.work, moves: &moves, now: 1))
    }

    @Test func borderlessAndAlwaysOnTopWindowsStay() throws {
        let before = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))
        defer { SetThreadDpiAwarenessContext(before) }
        let bare = try window(style: UInt32(WS_POPUP), top: 3010)
        defer { DestroyWindow(bare) }
        let pinned = try window(style: UInt32(WS_OVERLAPPEDWINDOW), extended: UInt32(WS_EX_TOPMOST), top: 3010)
        defer { DestroyWindow(pinned) }
        var moves = StripBand.Moves()
        for w in [bare, pinned] {
            let was = frame(w)
            #expect(was.top >= 3000 && was.top < 3024, "set-up: frame top \(was.top) is not in the band")
            #expect(!BandKeeper.keepClear(w, band: Self.band, work: Self.work, moves: &moves, now: 0))
            #expect(frame(w).top == was.top)
        }
    }
}
