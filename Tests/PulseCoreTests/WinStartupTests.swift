import Foundation
import Testing
@testable import PulseCore

/// Open at login on Windows (T51): the on/off switch read as Settings writes it, the program a command starts, the
/// names the rows show, only the user's own entries switchable, and a shortcut's target read from its own bytes.
@Suite struct WinStartupTests {
    func item(_ name: String, _ state: WinStartupState, source: WinStartupSource = .userRun, program: String? = nil) -> WinStartupItem {
        WinStartupItem(source: source, key: name, name: name, command: program ?? "", program: program, state: state, fileFound: true)
    }

    func running(_ path: String) -> WinProgram {
        WinProgram(name: String(path.split(separator: "\\").last ?? ""), path: path, pids: [7], bytes: 1, hasWindow: true, isForeground: false)
    }

    @Test func approvedBytesAreReadAsSettingsWritesThem() {
        // The laptop's values, 2026-11-27: 03 for the seven entries the owner turned off, 07 for SecurityHealth.
        #expect(WinStartup.state(approved: [3, 0, 0, 0, 0x57, 0xEF, 0xE0, 0x91, 0x7C, 0x30, 0xDD, 0x01]) == .off)
        #expect(WinStartup.state(approved: [7, 0, 0, 0]) == .off)
        #expect(WinStartup.state(approved: [2, 0, 0, 0]) == .on)
        #expect(WinStartup.state(approved: [6, 0, 0, 0]) == .on)
        // Nobody switched it: it starts.
        #expect(WinStartup.state(approved: nil) == .on)
        #expect(WinStartup.state(approved: []) == .on)
    }

    @Test func storeTaskStatesFollowWindowsEnum() {
        #expect(WinStartup.storeState(2) == .on)
        #expect(WinStartup.storeState(4) == .on)
        #expect(WinStartup.storeState(0) == .off)
        #expect(WinStartup.storeState(1) == .off)
        #expect(WinStartup.storeState(3) == .off)
        #expect(WinStartup.storeState(9) == nil)
    }

    @Test func offBytesAreThreeThenTheFileTimeLittleEndian() {
        let bytes = WinStartup.offBytes(fileTime: 0x01DD_307C_91E0_EF57)
        #expect(bytes == [3, 0, 0, 0, 0x57, 0xEF, 0xE0, 0x91, 0x7C, 0x30, 0xDD, 0x01])
        #expect(WinStartup.state(approved: bytes) == .off)
    }

    @Test func onlyTheUsersOwnSourcesAreSwitchable() {
        let switchable = WinStartupSource.allCases.filter(\.canSwitch)
        #expect(switchable == [.userRun, .userFolder, .steinraTask])
        #expect(WinStartupSource.storeApp.approvedKey == nil)
        #expect(WinStartupSource.steinraTask.approvedKey == nil)
        #expect(WinStartupSource.machineRun32.approvedKey == "Run32")
    }

    @Test func theProgramIsSplitFromTheCommand() {
        #expect(WinStartup.program(fromCommand: "\"C:\\Program Files (x86)\\Steam\\steam.exe\" -silent") == "C:\\Program Files (x86)\\Steam\\steam.exe")
        // Docker's value, unquoted with a space in the name.
        #expect(WinStartup.program(fromCommand: "C:\\Users\\me\\AppData\\Local\\Programs\\DockerDesktop\\Docker Desktop.exe")
                == "C:\\Users\\me\\AppData\\Local\\Programs\\DockerDesktop\\Docker Desktop.exe")
        #expect(WinStartup.program(fromCommand: "C:\\WINDOWS\\system32\\SecurityHealthSystray.exe") == "C:\\WINDOWS\\system32\\SecurityHealthSystray.exe")
        #expect(WinStartup.program(fromCommand: "C:\\Windows\\system32\\rundll32.exe C:\\Windows\\System32\\LogiLDA.dll,LogiFetch")
                == "C:\\Windows\\system32\\rundll32.exe")
        // ".exe" inside a folder name is not the end of the program.
        #expect(WinStartup.program(fromCommand: "C:\\a.exe.d\\run.exe /x") == "C:\\a.exe.d\\run.exe")
        #expect(WinStartup.program(fromCommand: "tool --flag") == "tool")
        // T223: cut at the space, the live entry of an installed program read as one of a `C:\Program` that is gone, offered for removal and ticked.
        #expect(WinStartup.program(fromCommand: #"C:\Program Files\Foo\start.cmd /S"#) == #"C:\Program Files\Foo\start.cmd"#)
        #expect(WinStartup.program(fromCommand: #"C:\Program Files\Foo\start /S"#) == nil, "not to be told, never C:\\Program")
        #expect(WinStartup.program(fromCommand: "   ") == nil)
        #expect(WinStartup.program(fromCommand: "\"C:\\unclosed") == nil)
    }

    /// Only a whole path whose file is surely not there reads as gone; a bare name is the file Windows' search finds, or unknown.
    @Test func aProgramIsLocatedAsWindowsStartsIt() {
        let system = #"C:\WINDOWS\System32\ctfmon.exe"#
        let search: (String) -> String? = { $0 == "ctfmon.exe" ? system : nil }
        let none: (String) -> Bool? = { _ in false }
        #expect(WinStartup.located("ctfmon.exe", look: none, search: search) == (system, true))
        #expect(WinStartup.located("nowhere.exe", look: none, search: search) == ("nowhere.exe", nil))
        #expect(WinStartup.located(#"C:\gone\app.exe"#, look: none, search: search) == (#"C:\gone\app.exe"#, false))
        #expect(WinStartup.located(#"C:\here\app.exe"#, look: { _ in true }, search: search) == (#"C:\here\app.exe"#, true))
        // T223: an unplugged drive, a share that does not answer, a folder Steinra may not read: unknown, never gone.
        #expect(WinStartup.located(#"\\server\share\app.exe"#, look: { _ in nil }, search: search) == (#"\\server\share\app.exe"#, nil))
        // A variable Windows may expand: unknown, whatever a check of the unexpanded text says.
        #expect(WinStartup.located(#"%ProgramFiles%\app.exe"#, look: none, search: search) == (#"%ProgramFiles%\app.exe"#, nil))
        // T223: written without its ending, Windows starts the file that has one; gone only when none of them is there.
        #expect(WinStartup.located(#"C:\Foo\app"#, look: { $0 == #"C:\Foo\app.exe"# }, search: search) == (#"C:\Foo\app.exe"#, true))
        #expect(WinStartup.located(#"C:\Foo\app"#, look: none, search: search) == (#"C:\Foo\app"#, false))
        #expect(WinStartup.located(#"C:\Foo\run.vbs"#, look: { $0.hasSuffix(".vbs") }, search: search) == (#"C:\Foo\run.vbs"#, true))
    }

    @Test func rowNamesPreferTheValueNameOverAnID() {
        #expect(WinStartup.displayName(valueName: "Discord", description: "Update", program: "C:\\x\\Update.exe") == "Discord")
        #expect(WinStartup.displayName(valueName: "Docker Desktop", description: nil, program: nil) == "Docker Desktop")
        #expect(WinStartup.displayName(valueName: "com.todesktop.240506tnendbebc", description: "Diversion Desktop",
                                       program: "C:\\x\\Diversion Desktop.exe") == "Diversion Desktop")
        #expect(WinStartup.displayName(valueName: "com.todesktop.240506tnendbebc", description: " ",
                                       program: "C:\\x\\Diversion Desktop.exe") == "Diversion Desktop")
        #expect(WinStartup.displayName(valueName: "com.x.y", description: nil, program: nil) == "com.x.y")
        #expect(WinStartup.shortcutName("Send to OneNote.lnk") == "Send to OneNote")
        #expect(WinStartup.shortcutName("notes.txt") == "notes.txt")
    }

    @Test func storeNamesResolveThroughTheFullResourceForm() {
        let full = "Microsoft.WindowsTerminal_1.25.3131.0_x64__8wekyb3d8bbwe"
        #expect(WinStartup.resourceSource(fullName: full, displayName: "ms-resource:AppStoreName")
                == "@{" + full + "?ms-resource://Microsoft.WindowsTerminal/Resources/AppStoreName}")
        #expect(WinStartup.resourceSource(fullName: full, displayName: "ms-resource:Strings/Name")
                == "@{" + full + "?ms-resource://Microsoft.WindowsTerminal/Strings/Name}")
        #expect(WinStartup.resourceSource(fullName: full, displayName: "ms-resource://Other/Resources/N")
                == "@{" + full + "?ms-resource://Other/Resources/N}")
        #expect(WinStartup.resourceSource(fullName: full, displayName: "Windows Terminal") == nil)
        #expect(WinStartup.storeName(family: "Microsoft.WindowsTerminal_8wekyb3d8bbwe") == "WindowsTerminal")
        #expect(WinStartup.storeName(family: "Claude_pzs8sxrjxfjjc") == "Claude")
        #expect(WinStartup.isFullName(full, of: "Microsoft.WindowsTerminal_8wekyb3d8bbwe"))
        #expect(!WinStartup.isFullName(full, of: "Microsoft.WindowsTerminal_otherpublisher"))
        #expect(!WinStartup.isFullName("Microsoft.WindowsTerminalPreview_1.0.0.0_x64__8wekyb3d8bbwe", of: "Microsoft.WindowsTerminal_8wekyb3d8bbwe"))
    }

    /// The tiles and Health's row count only a whole read: a place that failed may hold more entries.
    @Test func countsAreUnknownWhileAPlaceIsUnread() {
        let items = [item("a", .on), item("b", .on), item("c", .off)]
        #expect(WinStartup.counts(items, unreadPlaces: 0).map { [$0.on, $0.off] } == [2, 1])
        #expect(WinStartup.counts([], unreadPlaces: 0).map { [$0.on, $0.off] } == [0, 0])
        // T215: one whose file is gone starts nothing; one whose file could not be looked at still may.
        func gone(_ state: WinStartupState, _ found: Bool?) -> WinStartupItem { WinStartupItem(source: .userRun, key: "G", name: "G", command: "C:\\g.exe", program: "C:\\g.exe", state: state, fileFound: found) }
        #expect(WinStartup.counts([gone(.on, false), gone(.on, nil), gone(.on, true)], unreadPlaces: 0).map { [$0.on, $0.off] } == [2, 0])
        #expect(WinStartup.counts(items, unreadPlaces: 1) == nil)
    }

    @Test func rowsListWhatStartsFirstThenByName() {
        let rows = WinStartup.sorted([item("steam", .off), item("Zoom", .on), item("Discord", .off), item("alpha", .on)])
        #expect(rows.map(\.name) == ["alpha", "Zoom", "Discord", "steam"])
    }

    func open(_ item: WinStartupItem, _ programs: [WinProgram]) -> WinProgram? {
        WinStartup.running(item, among: programs, windowsFolder: "C:\\WINDOWS")
    }

    @Test func quitNowFindsTheRunningProgramByItsFile() {
        let steam = item("Steam", .on, program: "C:\\Program Files (x86)\\Steam\\steam.exe")
        let programs = [running("C:\\PROGRAM FILES (X86)\\STEAM\\STEAM.EXE"), running("C:\\other\\steam.exe")]
        #expect(open(steam, programs)?.path == "C:\\PROGRAM FILES (X86)\\STEAM\\STEAM.EXE")
        #expect(open(steam, [running("C:\\other\\steam.exe")]) == nil)
        #expect(open(item("x", .on), programs) == nil)
        // A Store app: any program inside its package folder, never one in a folder that only starts like it.
        let teams = item("Teams", .on, source: .storeApp, program: "C:\\Program Files\\WindowsApps\\MSTeams_1")
        #expect(open(teams, [running("C:\\Program Files\\WindowsApps\\MSTeams_1\\ms-teams.exe")]) != nil)
        #expect(open(teams, [running("C:\\Program Files\\WindowsApps\\MSTeams_12\\ms-teams.exe")]) == nil)
    }

    @Test func aSharedWindowsProgramIsNeverThisEntrysRunningCopy() {
        // TempCleaner.lnk starts powershell.exe: an open PowerShell is someone else's.
        let powershell = "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
        let cleaner = item("TempCleaner", .on, source: .userFolder, program: powershell)
        #expect(open(cleaner, [running(powershell)]) == nil)
        let logi = item("Logi", .on, source: .machineRun, program: "C:\\windows\\system32\\rundll32.exe")
        #expect(open(logi, [running("C:\\Windows\\System32\\rundll32.exe")]) == nil)
    }

    // MARK: - Shortcut files

    func u32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }

    /// A shortcut as [MS-SHLLINK] lays it out: the 0x4C header, an optional ID list, then the LinkInfo with the local
    /// base path (ANSI, or UTF-16 when `wide`).
    func shortcut(base: String, suffix: String = "", idList: Int? = 20, wide: Bool = false, localPath: Bool = true) -> [UInt8] {
        var header = [UInt8](repeating: 0, count: 0x4C)
        header[0] = 0x4C
        let flags = (idList == nil ? 0 : 1) | 2
        header.replaceSubrange(0x14..<0x18, with: u32(flags))
        var out = header
        if let idList { out += [UInt8(idList), 0] + [UInt8](repeating: 0xAA, count: idList) }
        let headerSize = wide ? 0x24 : 0x1C
        let narrowBase: [UInt8] = Array(base.utf8) + [0], narrowSuffix: [UInt8] = Array(suffix.utf8) + [0]
        func utf16le(_ s: String) -> [UInt8] { s.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } + [0, 0] }
        let wideBase = utf16le(base), wideSuffix = utf16le(suffix)
        let baseAt = headerSize, suffixAt = baseAt + narrowBase.count
        let wideBaseAt = suffixAt + narrowSuffix.count, wideSuffixAt = wideBaseAt + wideBase.count
        var info = u32(0) + u32(headerSize) + u32(localPath ? 1 : 2) + u32(0) + u32(baseAt) + u32(0) + u32(suffixAt)
        if wide { info += u32(wideBaseAt) + u32(wideSuffixAt) }
        info += narrowBase + narrowSuffix
        if wide { info += wideBase + wideSuffix }
        info.replaceSubrange(0..<4, with: u32(info.count))
        return out + info
    }

    let startup = "C:\\Users\\me\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs\\Startup"

    func target(_ data: [UInt8]) -> String? { WinStartup.shortcutTarget(data, folder: startup) }

    /// T223: a shortcut keeps its path in the PC's own code page when that holds it: as UTF-8 "Café" was a broken path, and its program "gone".
    @Test func aPathInThePCsCodePageIsReadOrUnknown() throws {
        var data = shortcut(base: "D:\\Cafx\\app.exe")
        data[try #require(data.firstIndex(of: UInt8(ascii: "x")))] = 0xE9
        #expect(target(data) == nil, "unknown without the page, never a broken path")
        let page: ([UInt8]) -> String? = { String(bytes: $0, encoding: .isoLatin1) }
        #expect(WinStartup.shortcutTarget(data, folder: startup, ansi: page) == "D:\\Caf\u{E9}\\app.exe")
        #expect(target(shortcut(base: "C:\\a.exe")) == "C:\\a.exe")
    }

    /// A shortcut with no LinkInfo, as WScript writes one (the laptop's TempCleaner.lnk, flags 0xAD): the ID list,
    /// then the name and the relative path as counted UTF-16 strings.
    func relativeShortcut(_ relative: String, name: String? = "Cleans Temp") -> [UInt8] {
        var header = [UInt8](repeating: 0, count: 0x4C)
        header[0] = 0x4C
        header.replaceSubrange(0x14..<0x18, with: u32(0x1 | 0x8 | 0x80 | (name == nil ? 0 : 0x4)))
        func counted(_ s: String) -> [UInt8] {
            let units = Array(s.utf16)
            return [UInt8(units.count & 0xFF), UInt8(units.count >> 8)] + units.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        }
        return header + [4, 0, 1, 2, 3, 4] + (name.map(counted) ?? []) + counted(relative)
    }

    @Test func aShortcutsTargetIsReadFromItsLinkInfo() {
        let onenote = "C:\\Program Files\\Microsoft Office\\root\\Office16\\ONENOTEM.EXE"
        #expect(target(shortcut(base: onenote)) == onenote)
        #expect(target(shortcut(base: onenote, idList: nil)) == onenote)
        #expect(target(shortcut(base: "C:\\Tools\\", suffix: "run.exe")) == "C:\\Tools\\run.exe")
        // The UTF-16 copy wins, so a folder with letters outside the code page reads right.
        #expect(target(shortcut(base: "C:\\Kullanıcılar\\Dosyalar\\çalış.exe", wide: true)) == "C:\\Kullanıcılar\\Dosyalar\\çalış.exe")
    }

    @Test func aShortcutWithoutLinkInfoIsReadFromItsRelativePath() {
        let powershell = "..\\..\\..\\..\\..\\..\\..\\..\\..\\WINDOWS\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
        #expect(target(relativeShortcut(powershell)) == "C:\\WINDOWS\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        #expect(target(relativeShortcut(powershell, name: nil)) == "C:\\WINDOWS\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        #expect(target(relativeShortcut(".\\tool.exe")) == startup + "\\tool.exe")
        // More ".." than folders stops at the drive, as Windows folds it.
        #expect(WinStartup.resolve("..\\..\\..\\x.exe", from: "C:\\a") == "C:\\x.exe")
        #expect(WinStartup.resolve("D:\\x.exe", from: "C:\\a") == "D:\\x.exe")
        // Cut short inside the strings: refused.
        let whole = relativeShortcut(powershell)
        #expect(target(Array(whole.dropLast(3))) == nil)
    }

    /// A Startup folder's .exe is its own program; only a shortcut is opened to read its target.
    @Test func aStartupFolderFileStartsItsTargetOrItself() {
        let exe = startup + "\\tool.exe"
        var opened = 0
        let target: () -> String? = { opened += 1; return "C:\\x\\app.exe" }
        #expect(WinStartup.folderProgram(fileName: "App.LNK", path: startup + "\\App.LNK", target: target) == "C:\\x\\app.exe")
        #expect(WinStartup.folderProgram(fileName: "tool.exe", path: exe, target: target) == exe)
        #expect(WinStartup.folderProgram(fileName: "clean.bat", path: startup + "\\clean.bat", target: target) == nil)
        #expect(opened == 1)
    }

    @Test func aShortcutWithoutALocalFileOrNotAShortcutGivesNothing() {
        #expect(target(shortcut(base: "x", localPath: false)) == nil)
        #expect(target(shortcut(base: "")) == nil)
        #expect(target([]) == nil)
        #expect(target(Array("not a shortcut at all, just text".utf8)) == nil)
        // Cut short inside the LinkInfo: refused, never read past the end.
        let whole = shortcut(base: "C:\\a.exe")
        #expect(target(Array(whole.prefix(0x4C + 22 + 10))) == nil)
    }


    // MARK: - Steinra's own sign-in task (T98)

    /// schtasks' XML as Windows wrote it for Steinra's task on 2026-12-04, cut to the parts read: Windows adds the
    /// Settings line `<Enabled>false</Enabled>` only when the task is off, and the trigger carries its own Enabled,
    /// which never counts.
    func taskXML(off: Bool, triggerOff: Bool = false) -> String {
        let settingsLine = off ? "    <Enabled>false</Enabled>\n" : ""
        return #"""
        <?xml version="1.0" encoding="UTF-16"?>
        <Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
          <Triggers>
            <LogonTrigger>
              <Enabled>\#(triggerOff ? "false" : "true")</Enabled>
              <UserId>DOGANCNYUCEL\black</UserId>
            </LogonTrigger>
          </Triggers>
          <Settings>
            <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
        \#(settingsLine)    <Priority>4</Priority>
          </Settings>
          <Actions Context="Author">
            <Exec>
              <Command>C:\Users\me\AppData\Local\Programs\Steinra\Steinra.exe</Command>
              <Arguments>--background</Arguments>
              <WorkingDirectory>C:\Users\me\AppData\Local\Programs\Steinra</WorkingDirectory>
            </Exec>
          </Actions>
        </Task>
        """#
    }

    let exe = #"C:\Users\me\AppData\Local\Programs\Steinra\Steinra.exe"#

    @Test func aTaskIsOffOnlyWhenItsSettingsSayEnabledFalse() {
        #expect(WinStartup.taskState(xml: taskXML(off: false)) == .on)
        #expect(WinStartup.taskState(xml: taskXML(off: true)) == .off)
        // A trigger switched off is not the task switched off.
        #expect(WinStartup.taskState(xml: taskXML(off: false, triggerOff: true)) == .on)
    }

    /// What schtasks prints for a task it cannot find, or nothing at all, is unknown, never "on".
    @Test func textThatIsNotATaskReadsUnknown() {
        #expect(WinStartup.taskState(xml: "ERROR: The system cannot find the file specified.") == nil)
        #expect(WinStartup.taskState(xml: "") == nil)
        #expect(WinStartup.taskState(xml: "<Task><Actions/></Task>") == nil)
    }

    @Test func theTasksProgramAndCommandAreRead() throws {
        let read = try #require(WinStartup.taskCommand(xml: taskXML(off: false)))
        #expect(read.program == exe)
        #expect(read.command == "\"" + exe + "\" --background")
        // XML's entities are undone: a folder named "R&D" reads as it is.
        let amp = try #require(WinStartup.taskCommand(xml: #"<Task><Command>C:\R&amp;D\a.exe</Command></Task>"#))
        #expect(amp.command == #""C:\R&D\a.exe""#)
        #expect(WinStartup.taskCommand(xml: "<Task><Actions/></Task>") == nil)
    }

    /// Quit now on Steinra's own row would quit the window it is pressed in.
    @Test func steinrasOwnRowNeverOffersQuitNow() {
        let own = item("Steinra", .on, source: .steinraTask, program: exe)
        #expect(WinStartup.running(own, among: [running(exe)], windowsFolder: #"C:\WINDOWS"#) == nil)
        #expect(WinStartup.running(item("Steinra", .on, program: exe), among: [running(exe)], windowsFolder: #"C:\WINDOWS"#) != nil)
    }

    /// startup-task.ps1 - run by install.ps1 and by the Setup (T84) - registers the task under the name and argument
    /// Steinra reads (WinToastTests ties its ids alike).
    @Test func theInstallerRegistersTheTaskSteinraReads() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("scripts/windows/startup-task.ps1"), encoding: .utf8)
        let install = try String(contentsOf: root.appendingPathComponent("scripts/windows/install.ps1"), encoding: .utf8)
        #expect(install.contains("startup-task.ps1"))
        #expect(script.contains("$taskName = '\(WinStartup.steinraTaskName)'"))
        #expect(script.contains("$taskArgument = '\(WinStartup.steinraTaskArgument)'"))
        // The Run value is only ever removed now: a second starter would race the task.
        #expect(!script.contains("Set-ItemProperty $runKey"))
    }

    /// The one-run task that opens Steinra outside an agent's job: the user's own, interactive, normal priority, no
    /// trigger, and a path or argument with XML's own characters stays one value.
    @Test func theOutsideJobTaskRunsTheProgramOnceAsTheUserAtNormalPriority() {
        let xml = WinOutsideJob.taskXML(program: #"C:\Users\x&y\Steinra.exe"#, arguments: "--background <x>", user: #"PC\me"#)
        #expect(xml.contains(#"<Command>C:\Users\x&amp;y\Steinra.exe</Command>"#))
        #expect(xml.contains("<Arguments>--background &lt;x&gt;</Arguments>"))
        #expect(xml.contains(#"<UserId>PC\me</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel>"#))
        #expect(xml.contains("<Priority>4</Priority>") && xml.contains("<ExecutionTimeLimit>PT0S</ExecutionTimeLimit>"))
        #expect(!xml.contains("<Triggers>"), "only the start that made it runs it")
        #expect(WinOutsideJob.taskName(pid: 42) == "Steinra open 42")
    }

    /// schtasks /Create /XML reads only UTF-16 with its mark (2026-12-05): T96's saved copy of a task and the one-run
    /// task's file are written so, whatever header the text came with.
    @Test func aTaskFileIsUTF16WithItsMarkAndSaysSo() {
        let bytes = WinTaskFile.bytes(#"<?xml version="1.0" encoding="UTF-8"?><Task>é</Task>"#)
        #expect(bytes.prefix(2) == [0xFF, 0xFE])
        let text = String(decoding: stride(from: 2, to: bytes.count, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 },
                          as: UTF16.self)
        #expect(text == #"<?xml version="1.0" encoding="UTF-16"?><Task>é</Task>"#)
        #expect(WinTaskFile.bytes("<a/>").count == 2 + 8)
    }
}
