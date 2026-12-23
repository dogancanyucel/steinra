import Testing
@testable import PulseCore
@testable import PulseText

/// T223: what a quit from the game frame came to.
@Suite struct WinGamerWordsTests {
    @Test func whatStillRunsIsNamedAndNotCounted() {
        func program(_ name: String) -> WinProgram { WinProgram(name: name, path: "D:\\\(name)", pids: [1], bytes: 100 << 20, hasWindow: false, isForeground: false) }
        #expect(WinGamerPick.answer(windowsAsked: 1, stillRuns: true) == .asked && WinGamerPick.answer(windowsAsked: 0, stillRuns: true) == .open)
        #expect(WinGamerPick.answer(windowsAsked: 0, stillRuns: false) == .gone)
        #expect(WinGamerPick.answer(WinFreeUp.forced(ran: 2, ended: 1)) == .open && WinGamerPick.answer(WinFreeUp.forced(ran: 1, ended: 0)) == .open)
        #expect(WinGamerPick.answer(WinFreeUp.forced(ran: 0, ended: 0)) == .gone && WinGamerPick.answer(WinFreeUp.forced(ran: 2, ended: 2)) == .gone)
        let still = tf(.quitStillOpen, ["app": "b.exe"])
        #expect(WinGamerWords.news([(program("b.exe"), .open)]) == still, "two questions, and then nothing was said")
        let both = WinGamerWords.news([(program("a.exe"), .asked), (program("b.exe"), .open), (program("c.exe"), .gone)])
        #expect(both == tf(.panelAskedToQuit, ["count": "2", "size": Format.bytes(200 << 20)]) + "\n" + still)
        #expect(WinGamerWords.news([]) == nil)
        var other = program("b.exe")
        other.folder = "VendorB"
        #expect(WinGamerWords.news([(other, .open)]) == tf(.quitStillOpen, ["app": "b.exe · VendorB"]), "which of the two")
    }
}
