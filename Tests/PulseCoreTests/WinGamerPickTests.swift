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

    /// T202 (G3-2): a windowless program holding a My jobs row's process - a render's ffmpeg, Git Bash's bash, the
    /// py launcher, none on the name list - is the job's, never offered for Force Quit; and a saved choice of it is not
    /// offered either. The same programs with no job are still offered.
    @Test func aProgramHoldingAJobsProcessIsNeverOffered() {
        var ffmpeg = Self.program("ffmpeg.exe", "C:\\tools\\ffmpeg.exe", 800, window: false)
        ffmpeg.pids = [4242]
        var bash = Self.program("bash.exe", "C:\\Program Files\\Git\\usr\\bin\\bash.exe", 20, window: false)
        bash.pids = [5151, 5152]
        let rows = Self.rows([ffmpeg, bash])
        #expect(Self.lists(rows).background.map(\.name) == ["ffmpeg.exe", "bash.exe"], "no job: offered")
        let held = Self.lists(rows, jobPIDs: [4242, 5152])
        #expect(held.all.isEmpty, "\(held.all.map(\.name))")
        let saved = GamerPick.Saved(ids: [WinGamerPick.id(ffmpeg), WinGamerPick.id(bash)], pauseJobs: false)
        #expect(Self.offer(saved, rows, jobPIDs: [4242, 5152]).background.isEmpty)
        // T223: never read yet is not "no job's".
        #expect(Self.lists(rows, jobPIDs: nil).all.isEmpty && Self.offer(saved, rows, jobPIDs: nil).background.isEmpty)
    }

    static func offer(_ saved: GamerPick.Saved, _ rows: [WinFreeUp.Row], jobPIDs: Set<UInt32>? = []) -> (apps: [WinProgram], background: [WinProgram]) {
        WinGamerPick.offer(saved, rows: rows, jobPIDs: jobPIDs, windowsFolder: windows, ownName: "Steinra.exe")
    }

    static func lists(_ rows: [WinFreeUp.Row], jobPIDs: Set<UInt32>? = [], ticked: Set<String> = []) -> WinGamerPick.Lists {
        WinGamerPick.lists(rows, jobPIDs: jobPIDs, ticked: ticked, windowsFolder: windows, ownName: "Steinra.exe")
    }

    /// T277: his saved choice is offered from every program that runs, and the ones past the eighth place had no line: seen and unticked nowhere, offered each time.
    @Test func whatIsTickedHasALine() {
        let apps = (1...10).map { Self.program("app\($0).exe", "C:\\Apps\\app\($0).exe", UInt64(100 + $0)) }
        let tray = (1...9).map { Self.program("tray\($0).exe", "C:\\Tray\\tray\($0).exe", UInt64(50 + $0), window: false) }
        let ticked: Set = ["c:\\apps\\app1.exe", "c:\\apps\\app9.exe", "c:\\tray\\tray1.exe", "c:\\apps\\gone.exe"], lists = Self.lists(Self.rows(apps + tray), ticked: ticked)
        #expect(lists.apps.map(\.name) == (3...10).reversed().map { "app\($0).exe" } + ["app1.exe"], "after the biggest eight, among which app9 has its line already")
        #expect(lists.background.map(\.name) == (2...9).reversed().map { "tray\($0).exe" } + ["tray1.exe"])
        let offer = Self.offer(GamerPick.Saved(ids: ticked.sorted(), pauseJobs: false), Self.rows(apps + tray)), chosen = WinGamerPick.chosen(lists, ticked: ticked)
        #expect(chosen.apps == offer.apps && chosen.background == offer.background, "Quit ticked asks what the offer did")
        #expect(Self.lists(Self.rows(apps), jobPIDs: [1], ticked: ticked).all.isEmpty, "a job's program is not offered, ticked or not")
    }

    /// T277: Quit ticked first, Save choice then: the next game offered nothing.
    @Test func whatTheFrameHasClosedIsStillOfHisChoice() {
        var ticked: Set = ["c:\\b.exe"], closed: Set = ["c:\\game bar.exe", "c:\\chat.exe"]
        #expect(WinGamerPick.saving(ticked: ticked, closed: closed) == ["c:\\b.exe", "c:\\chat.exe", "c:\\game bar.exe"])
        // It stayed open, or runs again: his tick and untick take it out, as they do any line.
        WinGamerPick.toggle("c:\\chat.exe", ticked: &ticked, closed: &closed)
        #expect(ticked == ["c:\\b.exe", "c:\\chat.exe"] && closed.count == 2)
        WinGamerPick.toggle("c:\\chat.exe", ticked: &ticked, closed: &closed)
        #expect(WinGamerPick.saving(ticked: ticked, closed: closed) == ["c:\\b.exe", "c:\\game bar.exe"])
    }

    @Test func untickAllLeavesNothing() {
        let lists = Self.lists(Self.rows([Self.program("a.exe", "C:\\a.exe", 9), Self.program("b.exe", "C:\\b.exe", 5, window: false)]))
        let some = WinGamerPick.tickAll(lists, ticked: ["c:\\a.exe", "c:\\gone.exe"])
        #expect(some == ["c:\\a.exe", "c:\\b.exe", "c:\\gone.exe"], "a saved line that does not run now stays his")
        #expect(WinGamerPick.tickAll(lists, ticked: some).isEmpty)
        #expect(WinGamerPick.tickAll(Self.lists([]), ticked: ["c:\\gone.exe"]) == ["c:\\gone.exe"], "no line, nothing to untick")
    }

    /// Two programs of one file name as Windows' list shows them: process 1 runs from the first place, 2 from the second, the bigger one.
    static func twoMakers(_ a: String = "C:\\VendorA\\", _ b: String = "C:\\VendorB\\") -> WinProgram {
        var helper = program("crash_handler.exe", a + "crash_handler.exe", 60, window: false)
        helper.pids = [1, 2]
        helper.each = [1: .init(path: helper.path, bytes: 10, hasWindow: false), 2: .init(path: b + "crash_handler.exe", bytes: 50, hasWindow: false)]
        return helper
    }

    /// T223: the frame's own lines. One line for both makers' stood under the first one's path, and his saved tick on it ended the other one's too.
    @Test func twoMakersProgramsAreTwoLines() {
        let lists = Self.lists(Self.rows([Self.twoMakers(), Self.program("a.exe", "C:\\a.exe", 0, window: false)]))
        #expect(lists.background.map(\.pids) == [[2], [1], [1]], "each with its own size, the biggest first")
        #expect(lists.background.map(\.label) == ["crash_handler.exe · VendorB", "crash_handler.exe · VendorA", "a.exe"], "and he can tell which is which")
        for (saved, pid) in [("vendora", 1), ("vendorb", 2)] as [(String, UInt32)] {
            #expect(WinGamerPick.chosen(lists, ticked: ["c:\\\(saved)\\crash_handler.exe"]).background.map(\.pids) == [[pid]], "\(saved)")
        }
        #expect(Self.lists(Self.rows([Self.twoMakers()]), jobPIDs: [2]).background.map(\.pids) == [[1]], "the job is the other one's")
        // The folder nearest to the file that differs, and the whole place where one lies above the other.
        #expect(Self.twoMakers("C:\\Apps\\A\\bin\\", "C:\\Apps\\B\\bin\\").byPlace.map(\.folder) == ["A", "B"])
        #expect(Self.twoMakers("C:\\bin\\", "C:\\bin\\old\\bin\\").byPlace.map(\.folder) == ["C:", "old"])
        // One Windows gives no path for is on neither line; one maker's processes stay one.
        var unknown = Self.twoMakers()
        unknown.each[2]?.path = ""
        #expect(unknown.byPlace.map(\.pids) == [[1]] && unknown.byPlace.first?.folder == nil && unknown.byPlace.first?.others == [2])
        #expect(Self.twoMakers("C:\\A\\", "c:\\a\\").byPlace.map(\.pids) == [[1, 2]])
    }

    /// T223: two makers' programs of one file name. His choice is one place, and only what runs from there is offered.
    @Test func theSavedPlaceIsOfferedAndNotTheOtherMakersProgram() {
        let rows = Self.rows([Self.twoMakers()])
        let a = Self.offer(GamerPick.Saved(ids: ["c:\\vendora\\crash_handler.exe"], pauseJobs: false), rows), b = Self.offer(GamerPick.Saved(ids: ["c:\\vendorb\\crash_handler.exe"], pauseJobs: false), rows)
        #expect(a.background.map(\.pids) == [[1]] && b.background.map(\.pids) == [[2]])
        #expect(b.background.first?.bytes == 50 && Self.offer(GamerPick.Saved(ids: ["c:\\vendorc\\crash_handler.exe"], pauseJobs: false), rows).background.isEmpty)
        // The job is the other one's: this one may still go.
        #expect(Self.offer(GamerPick.Saved(ids: ["c:\\vendora\\crash_handler.exe"], pauseJobs: false), rows, jobPIDs: [2]).background.map(\.pids) == [[1]])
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
        let lists = Self.lists(Self.rows(programs))
        #expect(lists.apps.map(\.name) == ["chrome.exe"])
        #expect(lists.background.map(\.name) == ["OneDrive.exe"])
    }

    /// Each list shows the biggest eight; Quit ticked asks only ticked lines still on the lists, by path.
    @Test func eightEachBiggestFirstAndTicksArePaths() {
        let apps = (1...10).map { Self.program("app\($0).exe", "C:\\Apps\\app\($0).exe", UInt64(100 + $0)) }
        let tray = (1...9).map { Self.program("tray\($0).exe", "C:\\Tray\\tray\($0).exe", UInt64(50 + $0), window: false) }
        let lists = Self.lists(Self.rows(apps + tray))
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
        let offer = Self.offer(saved, Self.rows(programs))
        #expect(offer.apps.map(\.name) == ["editor.exe"])
        #expect(offer.background.map(\.name) == ["sync.exe"])
        #expect(Self.offer(.none, Self.rows(programs)).apps.isEmpty)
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
