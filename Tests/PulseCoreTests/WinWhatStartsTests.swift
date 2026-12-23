import Foundation
import Testing
@testable import PulseCore

/// T223 (G2): which program a line starts, what else it names, and that nothing reads as gone or as nobody's while a part of it is not known.
@Suite struct WinWhatStartsTests {
    /// A made-up disk: its files, its folders, and the places that give no answer.
    struct Disk {
        var files: [String] = [], folders: [String] = [], unknown: [String] = []
        func holds(_ list: [String], _ path: String) -> Bool { list.contains { $0.lowercased() == path.lowercased() } }
        func look(_ path: String) -> Bool? {
            unknown.contains { path.lowercased().hasPrefix($0.lowercased()) } ? nil : holds(files, path) || holds(folders, path)
        }
        func starts(_ command: String) -> (program: String, found: Bool?)? {
            WinStartup.located(fromCommand: command, look: look, isFolder: { holds(folders, $0) }, search: { $0 == "cmd" ? #"C:\WINDOWS\system32\cmd.exe"# : nil })
        }
        func launches(_ command: String) -> WinLaunch? { WinUninstallRules.launch(command, isFile: { holds(files, $0) }) }
    }

    func same(_ a: (program: String, found: Bool?)?, _ program: String, _ found: Bool?) -> Bool { a?.program == program && a?.found == found }

    @Test func aProgramThatIsThereIsFoundHoweverItsLineIsWritten() {
        let disk = Disk(files: [#"C:\Program Files\Booking.com App\app.exe"#, #"C:\Tools\nircmd.exe"#, #"C:\Program Files\Foo\start.cmd"#, #"C:\Tools\ffmpeg.exe"#],
                        folders: [#"C:\Program Files\Foo"#, #"C:\Tools\ffmpeg"#, #"C:\My Stuff"#])
        #expect(same(disk.starts(#"C:\Program Files\Booking.com App\app.exe --min"#), #"C:\Program Files\Booking.com App\app.exe"#, true), "cut after .com")
        #expect(same(disk.starts(#"C:\Tools\nircmd exec hide app.exe"#), #"C:\Tools\nircmd.exe"#, true), "app.exe is an argument")
        #expect(same(disk.starts(#"C:\Program Files\Foo\start /S"#), #"C:\Program Files\Foo\start.cmd"#, true), "the text does not tell where it ends")
        #expect(same(disk.starts(#""C:\Tools\nircmd.exe exec""#), #"C:\Tools\nircmd.exe"#, true), "a whole line put in quotes")
        #expect(same(disk.starts(#"C:\Tools\ffmpeg -i x"#), #"C:\Tools\ffmpeg.exe"#, true), "a folder of the same name is passed over")
        #expect(same(disk.starts(#"C:\My Stuff"#), #"C:\My Stuff"#, true) && same(disk.starts(#"C:\My Stuff /n"#), #"C:\My Stuff"#, true), "a folder the line ends with opens")
        #expect(same(disk.starts(#"cmd /c C:\gone.cmd"#), #"C:\WINDOWS\system32\cmd.exe"#, true))
    }

    @Test func onlyWhatIsSurelyNowhereIsGone() {
        let disk = Disk(folders: [#"C:\Program Files\Foo"#], unknown: [#"E:\"#])
        #expect(same(disk.starts(#"C:\Program Files\Foo Bar\x.exe --min"#), #"C:\Program Files\Foo Bar\x.exe"#, false), "the folder on the way is another program's")
        #expect(same(disk.starts(#"C:\Program Files\Foo\start /S"#), #"C:\Program Files\Foo\start"#, false), "none of its readings is there")
        #expect(same(disk.starts(#"C:\Foo\app.exe "C:\x y" *"#), #"C:\Foo\app.exe"#, false), "what no path holds ends the readings, and is not unknown")
        #expect(same(disk.starts(#"E:\My Tools\x y.exe"#), #"E:\My Tools\x y.exe"#, nil), "a drive that is not there")
        #expect(disk.starts(#""C:\unclosed"#) == nil && disk.starts("  ") == nil)
    }

    @Test func theUninstallerIsStartedWhereItIsAndNeverAPlantedOne() {
        let disk = Disk(files: [#"C:\Program Files\Booking.com App\un.exe"#, #"C:\Foo\uninstall.exe"#, #"C:\Program Files\Foo\remove.exe"#, #"C:\Program.exe"#])
        #expect(disk.launches(#"C:\Program Files\Booking.com App\un.exe /S"#) == WinLaunch(file: #"C:\Program Files\Booking.com App\un.exe"#, arguments: "/S"))
        #expect(disk.launches(#""C:\Foo\uninstall" /S"#) == WinLaunch(file: #"C:\Foo\uninstall.exe"#, arguments: "/S"))
        #expect(disk.launches(#"C:\Program Files\Foo\remove /S"#) == WinLaunch(file: #"C:\Program Files\Foo\remove.exe"#, arguments: "/S"), "never C:\\Program.exe")
        #expect(Disk().launches(#"C:\Program Files\Foo\remove /S"#) == nil && Disk().launches(#"C:\Foo\un.exe /S"#)?.file == #"C:\Foo\un.exe"#, "none there: Windows says so")
        #expect(disk.launches("MsiExec.exe /I{AB}")?.arguments == "/X{AB}")
        func entry(_ command: String) -> WinInstalled { WinInstalled(source: .machine, key: "F", name: "Foo", uninstallCommand: command) }
        #expect(WinUninstallRules.canUninstall(entry(#"C:\Program Files\Foo\remove /S"#)) && !WinUninstallRules.canUninstall(entry(#""C:\unclosed"#)))
    }

    /// The uninstaller of an installed program read as gone: its keys were offered, its shortcuts ticked.
    @Test func anUninstallKeyGoesOnlyWithEveryReadingOfItsLine() {
        func why(_ command: String, _ there: [String]) -> Refusal? {
            WinUninstallRules.uninstallKeyRefusal(uninstallCommand: command, name: "Foo", exists: { there.contains($0) })
        }
        #expect(why(#"C:\Program Files\Booking.com App\un.exe /S"#, [#"C:\Program Files\Booking.com App\un.exe"#]) == .stillInstalled("Foo"))
        #expect(why(#""C:\Foo\uninstall" /S"#, [#"C:\Foo\uninstall.exe"#]) == .stillInstalled("Foo"), "written without its ending")
        #expect(why(#""C:\Foo\un.exe -remove""#, [#"C:\Foo\un.exe"#]) == .stillInstalled("Foo"))
        #expect(why(#""C:\Foo\uninstall" /S"#, []) == nil && why(#"C:\Program Files\Foo\remove /S"#, []) == nil)
    }

    @Test func anEntryThatCouldNotBeReadIsStillInstalled() {
        let foo = WinInstalled(source: .machine, key: "F", name: "Foo", uninstallCommand: #""C:\Foo\un.exe""#), bare = WinInstalled(source: .machine, key: "F", name: "F")
        func still(_ listed: [WinInstalled], whole: Bool) -> Bool { WinUninstallRules.isStillInstalled(foo, listed: listed, isWhole: whole, exists: { _ in false }) }
        #expect(!still([], whole: true) && still([], whole: false), "missing from a list that could not be read is not gone")
        #expect(still([bare], whole: false) && !still([foo], whole: false), "it is there by its key's name alone; one that was read is judged")
        #expect(!WinUninstallRules.isStillInstalled(WinInstalled(source: .portable, key: "P", name: "P"), listed: [], isWhole: false, exists: { _ in true }))
    }

    @Test func aLineNamesWhatItUses() {
        func named(_ text: String) -> [[String]] { WinStartup.paths(in: text) }
        #expect(named(#"powershell.exe -File C:\ProgramData\My Scripts\backup.ps1 -Quiet"#)
                == [[#"C:\ProgramData\My Scripts\backup.ps1 -Quiet"#, #"C:\ProgramData\My Scripts\backup.ps1"#, #"C:\ProgramData\My"#]])
        #expect(named(#""C:\Foo Bar\x.cmd" C:\A"#) == [[#"C:\Foo Bar\x.cmd"#], [#"C:\A"#]], "in quotes a space is part of the name")
        #expect(named("bash -lc '/c/A/run.sh' /mnt/d/B/x") .map(\.last) == [#"c:\A\run.sh"#, #"d:\B\x"#])
        #expect(named("http://example.com/a steam://run/1").isEmpty && named("file:///C:/A/b.html") == [[#"C:\A\b.html"#]])
        #expect(named(#"C:\A\bin\..\run.cmd C:\\B\\\.\c.cmd"#).map(\.last) == [#"C:\A\run.cmd"#, #"C:\B\c.cmd"#])
        #expect(named(#"C:\Foo, Inc\x.exe,0"#).first?.contains(#"C:\Foo, Inc\x.exe"#) == true)
        #expect(named("C:\\A\u{0}rubbish\\x C:\\").map(\.first) == [#"C:\A"#], "a zero ends a name; a drive alone names nothing")
        #expect(named(#"robocopy C:\A D:\B /MIR"#).allSatisfy { r in r.contains { $0 == #"C:\A"# || $0 == #"D:\B"# } })
        // A shortcut's strings begin at any byte.
        let units: [UInt8] = #"C:\ProgramData\K\run.cmd"#.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }, data: [UInt8] = [7] + units + [0, 0, 0]
        #expect(WinStartup.texts(in: data, ansi: { _ in nil }).flatMap(named).contains([#"C:\ProgramData\K\run.cmd"#]))
    }

    @Test func everyActionOfATaskIsRead() {
        let xml = #"""
        <Task><Settings><ExecutionTimeLimit>PT0S</ExecutionTimeLimit></Settings><Actions Context="Author"><ExecutionTimeLimit/>
        <Exec><Command>C:\gone\a.exe</Command></Exec>
        <Exec id="2"><Command>powershell.exe</Command><Arguments>-File &quot;C:\R&amp;D\b.ps1&quot;</Arguments><WorkingDirectory>C:\Work</WorkingDirectory></Exec>
        <ComHandler><ClassId>{AB}</ClassId><Data>x</Data></ComHandler></Actions></Task>
        """#
        #expect(WinStartup.taskActions(xml: xml) == [.runs(program: #"C:\gone\a.exe"#, arguments: "", folder: ""),
                                                      .runs(program: "powershell.exe", arguments: #"-File "C:\R&D\b.ps1""#, folder: #"C:\Work"#), .calls(classID: "{AB}", data: "x")])
        #expect(WinStartup.taskActions(xml: "<Task/>").isEmpty)
        #expect(WinStartup.taskActions(xml: "<Actions><ExecutionTimeLimit>PT1H</ExecutionTimeLimit></Actions>").isEmpty, "a tag that only begins as Exec does")
    }

    @Test func anEntrysFoldersAreTheOnesItsWordsName() {
        func folders(_ command: String? = nil, folder: String? = nil, icon: String? = nil) -> [String] {
            WinUninstallRules.ownFolders(WinInstalled(source: .machine, key: "F", name: "Foo", installLocation: folder, uninstallCommand: command, displayIcon: icon))
        }
        #expect(folders(#"C:\Program Files\Booking.com App\un.exe /S"#) == [#"C:\Program Files\Booking.com App"#], "never C:\\Program Files")
        #expect(folders(#"cmd /c C:\ProgramData\Foo\un.cmd /S"#) == [#"C:\ProgramData\Foo"#])
        #expect(folders("MsiExec.exe /X{AB}", icon: #"C:\Program Files\OBS\obs64.exe,0"#) == [#"C:\Program Files\OBS"#])
        #expect(folders(#""C:\ProgramData\Package Cache\{AB}\setup.exe" /uninstall"#).isEmpty && folders(folder: #"C:\Program Files\"#).isEmpty)
        for root in [#"C:\ProgramData"#, #"C:\Program Files (x86)\Common Files"#, #"C:\Users\me"#, #"C:\Users\me\AppData\Local\Programs"#, #"C:\Users\me\Downloads"#] {
            #expect(WinGoneRules.isInstallRoot(root), "\(root)")
        }
        for own in [#"C:\Foo"#, #"C:\ProgramData\Foo"#, #"C:\Users\me\anaconda3"#, #"C:\Users\me\AppData\Local\Discord"#, #"C:\ProgramData\Foo\Local"#] {
            #expect(!WinGoneRules.isInstallRoot(own), "\(own)")
        }
        // What lies in another program's named folder is not offered with this one's.
        let one = WinInstalled(source: .machine, key: "A", name: "A"), other = WinInstalled(source: .machine, key: "B", name: "B", uninstallCommand: #""C:\Program Files\A\B\un.exe""#)
        #expect(WinUninstallRules.otherFolders(one, all: [one, other]) == [#"C:\Program Files\A\B"#])
        #expect(WinUninstallRules.ownFolders(other, long: { $0.replacingOccurrences(of: #"\A\"#, with: #"\Long A\"#) }) == [#"C:\Program Files\Long A\B"#])
    }

    /// Three refusals of the elevated copy came back as "Steinra", the row's whole reason; and a tick of his own is told to it.
    @Test func theCopysAnswersAndHisOwnTicksArriveWhole() {
        let sent: [(id: String, why: Refusal?)] = [("a", .outputUnread(tool: "Task Scheduler")), ("b", .diskFull), ("c", .readOnly), ("d", .processesUnread)]
        let back = WinGoneRules.decode(WinGoneRules.encode(sent))
        for (id, why) in sent { #expect(back[id] == .some(why), "\(id)") }
        let mine = WinGonePiece(kind: .folder, path: #"C:\ProgramData\X"#, byHand: true)
        #expect(WinGonePiece.parse(mine.requestLine) == mine && mine.id == WinGonePiece(kind: .folder, path: mine.path).id)
        let found = WinFoundPiece(piece: WinPiece(kind: .installFolder, path: mine.path, match: .exact), bytes: 1, holdsPrograms: false, needsAdmin: true, elevated: true)
        var used = found; used.startedBy = "Backup"
        #expect(found.tickedByDefault && !used.tickedByDefault, "something that starts by itself uses it")
        #expect(WinUninstallRules.gonePiece(found)?.byHand == false && WinUninstallRules.gonePiece(used)?.byHand == true)
    }

    @Test func aFileWhoseOwnerIsNotKnownIsCheckedFirst() {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        var file = WinLargeFile(path: #"C:\Program Files\Foo\a.bin"#, bytes: 9_000_000_000, touched: now.addingTimeInterval(-900 * 86_400))
        #expect(WinLargeFiles.section(file, depth: .deep, now: now) == .unused)
        file.ownerUnread = true
        #expect(WinLargeFiles.section(file, depth: .deep, now: now) == .check)
        // By the text's cut `C:\Program Files` was one program's folder, and every file in it that program's.
        let places = WinPlaces(home: #"C:\Users\me"#, roaming: #"C:\Users\me\AppData\Roaming"#, local: #"C:\Users\me\AppData\Local"#, programData: #"C:\ProgramData"#,
                               programFiles: #"C:\Program Files"#, programFilesX86: #"C:\Program Files (x86)"#, windows: #"C:\WINDOWS"#, startMenus: [], ownFolder: #"C:\S"#)
        let booking = WinInstalled(source: .machine, key: "B", name: "Booking", uninstallCommand: #"C:\Program Files\Booking.com App\un.exe /S"#)
        #expect(WinLargeFiles.owner(file.path, owners: WinGoneRules.owners([booking], packages: []), places: places) == nil)
    }
}
