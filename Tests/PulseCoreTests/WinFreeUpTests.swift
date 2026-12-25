import Testing
@testable import PulseCore

/// Free up memory on Windows (T51): Quit only where a normal quit is safe and can reach the program, suggestions
/// only among those, and a Quit's outcome told from process ids.
@Suite struct WinFreeUpTests {
    /// T301: the biggest five that hold a hundred megabytes there, each with all of its processes; Windows' own with the reason it has no Quit.
    @Test func whoseMemoryIsInThePageFile() {
        func row(_ name: String, _ pids: [UInt32], quits: Bool = true) -> WinFreeUp.Row {
            WinFreeUp.Row(program: WinProgram(name: name, path: "C:\\\(name).exe", pids: pids, bytes: 1 << 20, hasWindow: true, isForeground: false), canQuit: quits, note: quits ? nil : .partOfWindows)
        }
        let mb: UInt64 = 1 << 20, all = [row("a", [1]), row("b", [2, 3, 4]), row("c", [5], quits: false), row("d", [6]), row("e", [7]), row("f", [8]), row("g", [9])]
        func paged(_ held: [UInt32: UInt64]) -> [WinFreeUp.Paged] { WinFreeUp.paged(all, held: held.mapValues { .init(bytes: $0 * mb) }) }
        let found = paged([1: 99, 2: 60, 3: 40, 5: 900, 6: 200, 7: 200, 8: 101, 9: 300, 77: 5_000])
        #expect(found.map(\.row.program.name) == ["c", "g", "d", "e", "f"] && found.map(\.bytes) == [900, 300, 200, 200, 101].map { $0 * mb })
        #expect(found[0].row.note == .partOfWindows && !found[0].row.canQuit)
        #expect(paged([2: 60, 3: 40]).map(\.bytes) == [100 * mb] && paged([:]).isEmpty)
    }

    /// F5336: two minutes lie between two looks. A program that began meanwhile under the number of one that had ended was shown with that one's gigabytes, and a Quit beside them.
    @Test func whatAnEndedProcessHeldIsNotTheNextOnesOfItsNumber() {
        let gb: UInt64 = 1 << 30
        func row(_ starts: [UInt32: Double]) -> WinFreeUp.Row {
            var p = WinProgram(name: "node", path: "C:\\node.exe", pids: [7, 8], bytes: 1, hasWindow: true, isForeground: false)
            p.starts = starts
            return WinFreeUp.Row(program: p, canQuit: true, note: nil)
        }
        let held: [UInt32: WinFreeUp.Held] = [7: .init(bytes: 2 * gb, started: 100), 8: .init(bytes: gb, started: 200)]
        #expect(WinFreeUp.paged([row([7: 100, 8: 200])], held: held).map(\.bytes) == [3 * gb])
        #expect(WinFreeUp.paged([row([7: 460, 8: 200])], held: held).map(\.bytes) == [gb], "7 is another process by now")
        #expect(WinFreeUp.paged([row([7: 460, 8: 470])], held: held).isEmpty)
        #expect(WinFreeUp.paged([row([8: 200])], held: held).map(\.bytes) == [gb], "a start that is not known is no proof")
    }

    /// T302: a terminal with a chat in it says that the chat ends; what nobody could read is not "nothing runs in it".
    @Test func aQuitsQuestionKnowsWhatRunsInTheProgram() {
        let p = WinProgram(name: "Terminal", path: "C:\\Terminal.exe", pids: [7, 8], bytes: 1, hasWindow: true, isForeground: false)
        #expect(WinFreeUp.work(in: p, sessions: [], jobs: [9]) == nil)
        #expect(WinFreeUp.work(in: p, sessions: [9], jobs: [8, 9]) == .mayRunAJob)
        #expect(WinFreeUp.work(in: p, sessions: [7], jobs: [7, 8]) == .endsClaudeSessions)
        #expect(WinFreeUp.work(in: p, sessions: nil, jobs: []) == .mayRunAJob && WinFreeUp.work(in: p, sessions: [], jobs: nil) == .mayRunAJob)
    }

    let windows = "C:\\WINDOWS"
    let gb: UInt64 = 1 << 30

    func program(_ name: String, _ path: String, bytes: UInt64, window: Bool = true, front: Bool = false,
                 pids: [UInt32] = [10]) -> WinProgram {
        WinProgram(name: name, path: path, pids: pids, bytes: bytes, hasWindow: window, isForeground: front)
    }

    func row(_ name: String, in rows: [WinFreeUp.Row]) -> WinFreeUp.Row? { rows.first { $0.program.name == name } }

    /// T205: a Force Quit is done only when all of it ended; one that closed by itself while the question stood has quit.
    @Test func aForceQuitSaysWhatCameOfIt() {
        #expect(WinFreeUp.forced(ran: 2, ended: 2) == .done && WinFreeUp.forced(ran: 2, ended: 1) == .stillOpen)
        #expect(WinFreeUp.forced(ran: 1, ended: 0) == .stillOpen && WinFreeUp.forced(ran: 0, ended: 0) == .wasGone)
    }

    @Test func anIdleBigProgramWithAWindowIsSuggestedAndQuittable() {
        let rows = WinFreeUp.rows([program("chrome.exe", "C:\\Program Files\\Google\\Chrome\\chrome.exe", bytes: 2 * gb)],
                                  windowsFolder: windows, ownName: "Steinra.exe")
        #expect(rows.count == 1)
        #expect(rows[0].canQuit && rows[0].note == .suggested)
        #expect(WinFreeUp.freedBytes(rows) == 2 * gb)
    }

    /// T203 (the Mac's a0b6a4d3): a terminal or an editor over a job or a session was suggested; by name when known, and by
    /// the processes the jobs run under whatever it is called.
    @Test func aProgramAJobRunsInIsNeverSuggested() {
        let some = program("NewTerm.exe", "C:\\Tools\\NewTerm.exe", bytes: 2 * gb, pids: [10, 11])
        let free = WinFreeUp.rows([some], windowsFolder: windows, ownName: "Steinra.exe")
        #expect(free[0].note == .suggested, "the setup: without a job in it, it is suggested")
        let held = WinFreeUp.rows([some], windowsFolder: windows, ownName: "Steinra.exe", hosts: [11, 99])
        #expect(held[0].canQuit && held[0].note == .mayRunAJob && WinFreeUp.freedBytes(held) == 0)
        for name in ["Cursor.exe", "wezterm-gui.exe", "rider64.exe"] {
            let row = WinFreeUp.rows([program(name, "C:\\Tools\\" + name, bytes: 2 * gb)], windowsFolder: windows, ownName: "Steinra.exe")[0]
            #expect(row.canQuit && row.note == .mayRunAJob, "\(name)")
        }
    }

    @Test func windowsOwnProgramsHaveNoQuit() {
        let rows = WinFreeUp.rows([
            program("svchost.exe", "C:\\Windows\\System32\\svchost.exe", bytes: 3 * gb),
            program("explorer.exe", "C:\\Windows\\explorer.exe", bytes: gb),
        ], windowsFolder: windows, ownName: "Steinra.exe")
        for r in rows {
            #expect(!r.canQuit, "\(r.program.name) is Windows' own")
            #expect(r.note == .partOfWindows)
        }
        #expect(WinFreeUp.freedBytes(rows) == 0)
    }

    @Test func aFolderThatOnlyStartsLikeWindowsIsNotWindows() {
        #expect(!WinFreeUp.isInside("C:\\WINDOWS2\\tool.exe", folder: windows))
        #expect(WinFreeUp.isInside("c:\\windows\\system32\\x.exe", folder: windows))
        #expect(!WinFreeUp.isInside("C:\\x.exe", folder: ""))
    }

    @Test func aProgramWithoutAWindowHasNoQuitEvenWhenBig() {
        let rows = WinFreeUp.rows([program("ollama.exe", "C:\\Users\\me\\ollama.exe", bytes: 4 * gb, window: false)],
                                  windowsFolder: windows, ownName: "Steinra.exe")
        #expect(!rows[0].canQuit && rows[0].note == .noWindow)
    }

    @Test func steinraAndClaudeAreKept() {
        let rows = WinFreeUp.rows([
            program("Steinra.exe", "C:\\Users\\me\\Steinra.exe", bytes: gb),
            program("claude.exe", "C:\\Users\\me\\AppData\\Local\\AnthropicClaude\\claude.exe", bytes: 2 * gb),
        ], windowsFolder: windows, ownName: "steinra.exe")
        #expect(row("Steinra.exe", in: rows)?.canQuit == false && row("Steinra.exe", in: rows)?.note == .keptRunning)
        #expect(row("claude.exe", in: rows)?.canQuit == false && row("claude.exe", in: rows)?.note == .endsClaudeSessions)
    }

    /// Blender, Unreal and the shells keep Quit (a normal quit asks to save) but are never suggested.
    @Test func jobProgramsKeepQuitButAreNeverSuggested() {
        let rows = WinFreeUp.rows([
            program("blender.exe", "C:\\Program Files\\Blender\\blender.exe", bytes: 6 * gb),
            program("UnrealEditor.exe", "D:\\UE\\UnrealEditor.exe", bytes: 5 * gb),
            program("WindowsTerminal.exe", "C:\\Program Files\\WindowsApps\\WindowsTerminal.exe", bytes: gb),
            program("pwsh.exe", "C:\\Program Files\\PowerShell\\7\\pwsh.exe", bytes: gb),
            program("python.exe", "C:\\Python\\python.exe", bytes: 3 * gb),
        ], windowsFolder: windows, ownName: "Steinra.exe")
        for r in rows {
            #expect(r.canQuit, "\(r.program.name) lost its Quit")
            #expect(r.note == .mayRunAJob, "\(r.program.name): \(String(describing: r.note))")
        }
        #expect(WinFreeUp.freedBytes(rows) == 0)
    }

    @Test func theProgramInFrontAndSmallOnesAreNotSuggested() {
        let rows = WinFreeUp.rows([
            program("word.exe", "C:\\Office\\word.exe", bytes: 2 * gb, front: true),
            program("notes.exe", "C:\\Apps\\notes.exe", bytes: 200 << 20),
        ], windowsFolder: windows, ownName: "Steinra.exe")
        for r in rows { #expect(r.canQuit && r.note == nil, "\(r.program.name)") }
    }

    @Test func anUnreadablePathGetsNoQuit() {
        let rows = WinFreeUp.rows([program("mystery.exe", "", bytes: 2 * gb)], windowsFolder: windows, ownName: "Steinra.exe")
        #expect(!rows[0].canQuit && rows[0].note == .keptRunning)
    }

    @Test func theOutcomeComesFromProcessIDs() {
        #expect(WinFreeUp.outcome(asked: [1, 2], runningNow: []) == .gone)
        #expect(WinFreeUp.outcome(asked: [1, 2], runningNow: [2]) == .stillOpen)
        #expect(WinFreeUp.outcome(asked: [1, 2], runningNow: [7]) == .cameBack)
    }
}

/// Overview's memory by kind on Windows: programs into the Mac's groups by name and folder, biggest first.
@Suite struct WinGroupsTests {
    let windows = "C:\\WINDOWS"

    func program(_ name: String, _ path: String, _ bytes: UInt64, pids: [UInt32] = [1]) -> WinProgram {
        WinProgram(name: name, path: path, pids: pids, bytes: bytes, hasWindow: true, isForeground: false)
    }

    @Test func programsLandInTheMacsGroups() {
        let cases: [(WinProgram, AppGroup)] = [
            (program("claude.exe", "C:\\Users\\me\\claude.exe", 1), .claude),
            (program("chrome.exe", "C:\\Program Files\\Google\\chrome.exe", 1), .browsers),
            (program("msedgewebview2.exe", "C:\\Program Files (x86)\\Microsoft\\msedgewebview2.exe", 1), .browsers),
            (program("python.exe", "C:\\Python\\python.exe", 1), .pythonAI),
            (program("ollama.exe", "C:\\Users\\me\\ollama.exe", 1), .pythonAI),
            (program("blender.exe", "C:\\Program Files\\Blender\\blender.exe", 1), .blenderUnreal),
            (program("UnrealEditor.exe", "D:\\UE\\UnrealEditor.exe", 1), .blenderUnreal),
            (program("svchost.exe", "C:\\Windows\\System32\\svchost.exe", 1), .system),
            (program("mystery.exe", "", 1), .system),
            (program("WhatsApp.exe", "C:\\Program Files\\WindowsApps\\WhatsApp.exe", 1), .apps),
        ]
        for (p, expected) in cases {
            #expect(WinGroups.group(p, windowsFolder: windows) == expected, "\(p.name)")
        }
    }

    @Test func groupsAreSummedBiggestFirst() {
        let groups = WinGroups.summarize([
            program("chrome.exe", "C:\\Chrome\\chrome.exe", 300, pids: [1, 2]),
            program("msedge.exe", "C:\\Edge\\msedge.exe", 200),
            program("claude.exe", "C:\\Claude\\claude.exe", 400),
        ], windowsFolder: windows)
        #expect(groups.map(\.group) == [.browsers, .claude])
        #expect(groups[0].bytes == 500)
        #expect(groups[0].items.map(\.name) == ["chrome.exe", "msedge.exe"])
        #expect(groups[0].items[0].processCount == 2)
    }

    /// T223: two lists of terminals; Rio stood on My jobs' alone and was suggested with vim in it.
    @Test func everyTerminalMyJobsKnowsMayRunAJob() {
        let names = WinWork.terminals.filter { $0 != "explorer.exe" }.sorted()
        let rows = WinFreeUp.rows(names.map { program($0, "D:\\T\\" + $0, 900 << 20) }, windowsFolder: windows, ownName: "Steinra.exe")
        #expect(rows.count > 8 && rows.allSatisfy { $0.canQuit && $0.note == .mayRunAJob }, "\(rows.filter { $0.note != .mayRunAJob }.map(\.program.name))")
    }

    /// T223: what the jobs run in could not be read: nothing is suggested, every Quit stays.
    @Test func nothingIsSuggestedWhileTheJobsAreUnknown() {
        let reader = [program("reader.exe", "D:\\E\\reader.exe", 900 << 20)]
        #expect(WinFreeUp.rows(reader, windowsFolder: windows, ownName: "Steinra.exe").first?.note == .suggested, "set up")
        let unknown = WinFreeUp.rows(reader, windowsFolder: windows, ownName: "Steinra.exe", hosts: nil)
        #expect(unknown.first?.note == nil && unknown.first?.canQuit == true)
    }

    /// T223: a name with one process in Windows' folder is Windows' own, whichever is listed first.
    @Test func aNameWindowsUsesTooIsNeverQuit() {
        var ssh = program("ssh.exe", "C:\\Program Files\\Git\\usr\\bin\\ssh.exe", 20 << 20)
        ssh.pids = [1, 2]
        ssh.each = [1: .init(path: ssh.path, bytes: 1, hasWindow: true), 2: .init(path: windows + "\\System32\\OpenSSH\\ssh.exe", bytes: 1, hasWindow: false)]
        let row = WinFreeUp.rows([ssh], windowsFolder: windows, ownName: "Steinra.exe")[0]
        #expect(!row.canQuit && row.note == .partOfWindows)
    }

    /// T51-msg: a Quit's answer sits beside the program's rows on screen (a suggestion and its running row both), and
    /// goes to the page top only when no row on screen is that program.
    @Test func aQuitsAnswerShowsBesideItsRowsElseAtTheTop() {
        let shown = ["chrome.exe", "Code.exe", "CHROME.EXE", "blender.exe"]
        #expect(WinFreeUp.answerRows(quitName: "Chrome.exe", shown: shown) == [0, 2])
        #expect(WinFreeUp.answerRows(quitName: "blender.exe", shown: shown) == [3])
        // It ended, or its row is folded away: no row carries it.
        #expect(WinFreeUp.answerRows(quitName: "slack.exe", shown: shown).isEmpty)
        #expect(WinFreeUp.answerRows(quitName: nil, shown: shown).isEmpty)
        // T223: VendorA's and VendorB's Launcher.exe are two rows of Open at login; B was asked.
        #expect(WinFreeUp.answerRows(asked: [20, 21], shown: [[10], [21, 22], []]) == [1] && WinFreeUp.answerRows(asked: [20], shown: [[10], [30]]).isEmpty)
        #expect(WinFreeUp.answerRows(quitName: "", shown: [""]).isEmpty)
    }

    /// T111, Calculator on the laptop (2026-12-05): ApplicationFrameHost 14708 owns the frame, CalculatorApp 22948 the
    /// content. Open, the frame holds the content window; minimized, the content stands alone with the frame's title.
    @Test func aUWPFrameIsItsAppsWindowOpenOrMinimized() {
        typealias F = WinAppFrames
        let host: UInt32 = 14708, calc: UInt32 = 22948, other: UInt32 = 500
        let open = [F.Seen(id: 0, pid: host, className: F.frameClass, title: "Calculator", onTaskbar: true, contentPids: [calc]),
                    F.Seen(id: 1, pid: other, className: "Notepad", title: "", onTaskbar: true),
                    F.Seen(id: 2, pid: 2408, className: F.contentClass, title: "DesktopWindowXamlSource", onTaskbar: false)]
        #expect(F.owners(open) == [F.Owner(id: 0, pid: calc), F.Owner(id: 1, pid: other)],
                "the frame closes Calculator; a hidden window is no window to close")
        let minimized = [F.Seen(id: 0, pid: host, className: F.frameClass, title: "Calculator", onTaskbar: true),
                         F.Seen(id: 1, pid: calc, className: F.contentClass, title: "Calculator", onTaskbar: true)]
        #expect(F.owners(minimized) == [F.Owner(id: 0, pid: calc)],
                "the frame, not the loose content window, which WM_CLOSE did not close (15 s, measured)")
    }

    /// A frame whose app cannot be told stays Windows' own, and a content window no frame stands for keeps its place.
    @Test func aFrameWithoutOneKnownAppIsNotGuessed() {
        typealias F = WinAppFrames
        let host: UInt32 = 14708
        let twoTitled = [F.Seen(id: 0, pid: host, className: F.frameClass, title: "Photos", onTaskbar: true),
                         F.Seen(id: 1, pid: 7, className: F.contentClass, title: "Photos", onTaskbar: false),
                         F.Seen(id: 2, pid: 8, className: F.contentClass, title: "Photos", onTaskbar: false)]
        #expect(F.owners(twoTitled) == [F.Owner(id: 0, pid: host)])
        let untitled = [F.Seen(id: 0, pid: host, className: F.frameClass, title: "", onTaskbar: true),
                        F.Seen(id: 1, pid: 7, className: F.contentClass, title: "", onTaskbar: false)]
        #expect(F.owners(untitled) == [F.Owner(id: 0, pid: host)])
        let twoInside = [F.Seen(id: 0, pid: host, className: F.frameClass, title: "X", onTaskbar: true, contentPids: [7, 8])]
        #expect(F.owners(twoInside) == [F.Owner(id: 0, pid: host)])
        let alone = [F.Seen(id: 0, pid: 9, className: F.contentClass, title: "Immersive", onTaskbar: true)]
        #expect(F.owners(alone) == [F.Owner(id: 0, pid: 9)])
    }

    /// With its frame read as its window, a UWP app outside the Windows folder gets a Quit; the host stays Windows' own.
    @Test func aUWPAppGetsAQuitAndItsHostDoesNot() {
        let calc = WinProgram(name: "CalculatorApp.exe",
                              path: "C:\\Program Files\\WindowsApps\\Microsoft.WindowsCalculator_11.2607.0.0_x64__8wekyb3d8bbwe\\CalculatorApp.exe",
                              pids: [22948], bytes: 20_000_000, hasWindow: true, isForeground: false)
        let host = WinProgram(name: "ApplicationFrameHost.exe", path: "C:\\WINDOWS\\system32\\ApplicationFrameHost.exe",
                              pids: [14708], bytes: 25_000_000, hasWindow: false, isForeground: false)
        let rows: [WinFreeUp.Row] = WinFreeUp.rows([calc, host], windowsFolder: "C:\\WINDOWS", ownName: "Steinra.exe")
        #expect(rows.map(\.canQuit) == [true, false])
        #expect(rows[1].note == .partOfWindows)
    }
}
