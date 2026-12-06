import Foundation
import Testing
@testable import PulseCore

/// T115: Windows' game frame takes the Mac's gamer lists (`WinGamerPick`, the twin of `GamerPick`), and while game mode
/// is on the conductor eases jobs off on red but undoes nothing on calm (the Mac's `Conductor.step(hold:)`).
@Suite struct WinGamerPickTests {
    static let windows = "C:\\WINDOWS"

    static func program(_ name: String, _ path: String, _ mb: UInt64, window: Bool = true) -> WinProgram {
        WinProgram(name: name, path: path, pids: [1], bytes: mb << 20, hasWindow: window, isForeground: false)
    }

    /// Free up memory's rows, biggest first, as the frame reads them.
    static func rows(_ programs: [WinProgram]) -> [WinFreeUp.Row] {
        WinFreeUp.rows(programs.sorted { $0.bytes > $1.bytes }, windowsFolder: windows, ownName: "Steinra.exe")
    }

    /// Apps are the programs with a Quit; background ones are windowless programs outside Windows' folder - never
    /// Windows' own, Steinra, Claude, a program that may run a job, a launcher, anti-cheat or a voice program.
    @Test func theListsHoldWhatMayBeQuitAndLeaveOutWhatMustNot() {
        let programs = [
            Self.program("chrome.exe", "C:\\Program Files\\Google\\chrome.exe", 900),
            Self.program("notepad.exe", "C:\\WINDOWS\\notepad.exe", 50),  // Windows' own
            Self.program("Steinra.exe", "C:\\Users\\o\\AppData\\Local\\Programs\\Steinra\\Steinra.exe", 40),
            Self.program("claude.exe", "C:\\Users\\o\\AppData\\Local\\claude\\claude.exe", 800),
            Self.program("OneDrive.exe", "C:\\Users\\o\\AppData\\Local\\Microsoft\\OneDrive\\OneDrive.exe", 300, window: false),
            Self.program("python.exe", "C:\\Python315\\python.exe", 700, window: false),  // may hold a job
            Self.program("steam.exe", "C:\\Program Files (x86)\\Steam\\steam.exe", 400, window: false),  // a launcher
            Self.program("EasyAntiCheat.exe", "C:\\Program Files (x86)\\EasyAntiCheat\\EasyAntiCheat.exe", 60, window: false),
            Self.program("svchost.exe", "C:\\WINDOWS\\System32\\svchost.exe", 200, window: false),
            Self.program("blender.exe", "C:\\Program Files\\Blender\\blender.exe", 600, window: false),  // protected
        ]
        let lists = WinGamerPick.lists(Self.rows(programs))
        #expect(lists.apps.map(\.name) == ["chrome.exe"])
        #expect(lists.background.map(\.name) == ["OneDrive.exe"])
    }

    /// Each list shows the biggest eight; Quit ticked asks only ticked lines still on the lists, by path.
    @Test func eightEachBiggestFirstAndTicksArePaths() {
        let apps = (1...10).map { Self.program("app\($0).exe", "C:\\Apps\\app\($0).exe", UInt64(100 + $0)) }
        let tray = (1...9).map { Self.program("tray\($0).exe", "C:\\Tray\\tray\($0).exe", UInt64(50 + $0), window: false) }
        let lists = WinGamerPick.lists(Self.rows(apps + tray))
        #expect(lists.apps.count == GamerPick.shown && lists.background.count == GamerPick.shown)
        #expect(lists.apps.first?.name == "app10.exe" && lists.background.first?.name == "tray9.exe")
        // "app1" is not shown (the ninth and tenth biggest are left out): a tick on it asks nothing.
        let chosen = WinGamerPick.chosen(lists, ticked: ["c:\\apps\\app10.exe", "c:\\apps\\app1.exe", "c:\\tray\\tray9.exe"])
        #expect(chosen.apps.map(\.name) == ["app10.exe"])
        #expect(chosen.background.map(\.name) == ["tray9.exe"])
    }

    /// The saved choice is offered from every program running now, each in the list it belongs to today; a saved line
    /// not running is not offered, and one that became Windows' own or protected is never offered.
    @Test func theSavedChoiceIsOfferedFromWhatRunsNow() {
        let saved = GamerPick.Saved(ids: ["c:\\apps\\editor.exe", "c:\\apps\\gone.exe", "c:\\tray\\sync.exe",
                                          "c:\\windows\\notepad.exe"], pauseJobs: true)
        let small = (1...9).map { Self.program("big\($0).exe", "C:\\Big\\big\($0).exe", UInt64(1000 + $0)) }
        let programs = small + [
            Self.program("editor.exe", "C:\\Apps\\editor.exe", 10),  // past the shown eight, still offered
            Self.program("sync.exe", "C:\\Tray\\sync.exe", 20, window: false),
            Self.program("notepad.exe", "C:\\WINDOWS\\notepad.exe", 30),
        ]
        let offer = WinGamerPick.offer(saved, rows: Self.rows(programs))
        #expect(offer.apps.map(\.name) == ["editor.exe"])
        #expect(offer.background.map(\.name) == ["sync.exe"])
        #expect(WinGamerPick.offer(.none, rows: Self.rows(programs)).apps.isEmpty)
    }

    /// The run order and the gate read the laptop's room with gamerMode: nothing starts, whatever the room.
    @Test func gameModeHoldsEveryNewJob() {
        let roomy = GateReading(availableRAM: 20 << 30, pressure: .normal, gpuBusy: 0, totalRAM: 32 << 30, gamerMode: true)
        #expect(Gate.room(need: 1 << 30, gpu: false, reading: roomy, loading: []) == .gamerMode)
        var off = roomy
        off.gamerMode = false
        #expect(Gate.room(need: 1 << 30, gpu: false, reading: off, loading: []) == nil)
    }
}
