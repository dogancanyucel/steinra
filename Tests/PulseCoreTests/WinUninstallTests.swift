import Foundation
import Testing
@testable import PulseCore

/// Uninstall apps on Windows (T51): Settings' list, the program's own uninstaller started as Settings starts it, and
/// leftovers offered only where nothing else lives — never a shared or protected folder, never one holding another
/// program's install folder, a folder found by name or still holding programs never ticked for the owner.
@Suite struct WinUninstallTests {
    let places = WinPlaces(home: "C:\\Users\\me", roaming: "C:\\Users\\me\\AppData\\Roaming",
                           local: "C:\\Users\\me\\AppData\\Local", programData: "C:\\ProgramData",
                           programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                           windows: "C:\\WINDOWS",
                           startMenus: ["C:\\Users\\me\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs",
                                        "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs"],
                           ownFolder: "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra")

    func offered(_ path: String, resolved: String? = nil, others: [String] = []) -> Bool {
        WinUninstallRules.isOffered(path, resolved: resolved ?? path, places: places, others: others)
    }

    /// The search keeps a program when every typed word is in its name or publisher, whatever the case or accents.
    @Test func searchKeepsProgramsHoldingEveryWord() {
        let reader = WinInstalled(source: .machine, key: "r", name: "Adobe Acrobat Reader", publisher: "Adobe Inc.")
        let cafe = WinInstalled(source: .user, key: "c", name: "Café Studio", publisher: nil)
        #expect(WinUninstallRules.matches(reader, search: ""))
        #expect(WinUninstallRules.matches(reader, search: "  "))
        #expect(WinUninstallRules.matches(reader, search: "reader adobe"))
        #expect(WinUninstallRules.matches(reader, search: "ADOBE INC"))
        #expect(!WinUninstallRules.matches(reader, search: "adobe photoshop"))
        #expect(WinUninstallRules.matches(cafe, search: "cafe"))
        #expect(!WinUninstallRules.matches(cafe, search: "adobe"))
        // Turkish: dotted İ, dotless ı and plain I all meet, whatever the app's language.
        let ilac = WinInstalled(source: .user, key: "i", name: "İlaç Takip", publisher: nil)
        let intel = WinInstalled(source: .machine, key: "n", name: "Intel Graphics", publisher: nil)
        #expect(WinUninstallRules.matches(ilac, search: "ilac"))
        #expect(WinUninstallRules.matches(ilac, search: "ILAÇ"))
        #expect(WinUninstallRules.matches(intel, search: "ıntel"))
        #expect(WinUninstallRules.matches(intel, search: "intel"))
    }

    @Test func settingsListsOnlyNamedProgramsThatAreNotUpdatesOrComponents() {
        #expect(WinUninstallRules.isListed(name: "Audacity 3.7.6", systemComponent: false, parentKeyName: nil, releaseType: nil))
        #expect(!WinUninstallRules.isListed(name: nil, systemComponent: false, parentKeyName: nil, releaseType: nil))
        #expect(!WinUninstallRules.isListed(name: "  ", systemComponent: false, parentKeyName: nil, releaseType: nil))
        #expect(!WinUninstallRules.isListed(name: "VC runtime", systemComponent: true, parentKeyName: nil, releaseType: nil))
        #expect(!WinUninstallRules.isListed(name: "Update for Office", systemComponent: false, parentKeyName: "Office", releaseType: nil))
        #expect(!WinUninstallRules.isListed(name: "Hotfix", systemComponent: false, parentKeyName: nil, releaseType: "Hotfix"))
    }

    @Test func quotedUninstallersKeepTheirArguments() {
        let l = WinUninstallRules.launch(#""D:\SteamLibrary\uninstall.exe" -enableFullMode -uninstall=launcher"#)
        #expect(l == WinLaunch(file: #"D:\SteamLibrary\uninstall.exe"#, arguments: "-enableFullMode -uninstall=launcher"))
        #expect(WinUninstallRules.launch(#""C:\Program Files\Git\unins000.exe""#)
                == WinLaunch(file: #"C:\Program Files\Git\unins000.exe"#, arguments: ""))
        #expect(WinUninstallRules.launch(#""C:\a b\x.exe"#) == nil, "an unclosed quote is not guessed at")
    }

    @Test func anUnquotedPathWithSpacesEndsAtItsExe() {
        #expect(WinUninstallRules.launch(#"C:\Program Files\WinRAR\uninstall.exe"#)
                == WinLaunch(file: #"C:\Program Files\WinRAR\uninstall.exe"#, arguments: ""))
        #expect(WinUninstallRules.launch(#"C:\Program Files (x86)\Steam\Uninstall.EXE /S"#)
                == WinLaunch(file: #"C:\Program Files (x86)\Steam\Uninstall.EXE"#, arguments: "/S"))
        #expect(WinUninstallRules.launch("C:\\Users\\me\\AppData\\Local\\Discord\\Update.exe --uninstall")
                == WinLaunch(file: "C:\\Users\\me\\AppData\\Local\\Discord\\Update.exe", arguments: "--uninstall"))
        #expect(WinUninstallRules.launch("winget uninstall --product-code Gyan.FFmpeg")
                == WinLaunch(file: "winget", arguments: "uninstall --product-code Gyan.FFmpeg"))
        #expect(WinUninstallRules.launch("   ") == nil)
    }

    @Test func windowsInstallerRemovesInsteadOfOpeningRepair() {
        #expect(WinUninstallRules.launch("MsiExec.exe /I{00E7FE65-1A2B}")
                == WinLaunch(file: "MsiExec.exe", arguments: "/X{00E7FE65-1A2B}"))
        #expect(WinUninstallRules.launch("MsiExec.exe /X{1D8E6291-B0D5}")
                == WinLaunch(file: "MsiExec.exe", arguments: "/X{1D8E6291-B0D5}"))
        #expect(WinUninstallRules.launch(#""C:\WINDOWS\system32\msiexec.exe" /i {AB}"#)
                == WinLaunch(file: #"C:\WINDOWS\system32\msiexec.exe"#, arguments: "/X {AB}"))
        // Only Windows Installer's switch: another uninstaller's /I is its own.
        #expect(WinUninstallRules.launch(#""C:\x\setup.exe" /I{AB}"#)?.arguments == "/I{AB}")
    }

    /// T223: the reason was the first line PowerShell printed: "#< CLIXML".
    @Test func aStoreAppsRefusalIsWindowsNumber() {
        #expect(WinUninstallRules.storeRefusal("-2147009295\r\n", code: 1) == .gone)
        #expect(WinUninstallRules.storeRefusal("a warning\r\n-2147024891\r\n", code: 1) == .notPermitted)
        #expect(WinUninstallRules.storeRefusal("-2147009286", code: 1) == .systemCode(0x8007_3CFA))
        for odd in ["", "#< CLIXML\r\n<Objs Version=\"1.1.0.1\">", "0"] {
            #expect(WinUninstallRules.storeRefusal(odd, code: 1) == .exitedSilently(tool: "PowerShell", code: 1), "\(odd)")
        }
    }

    @Test func onlyPlainPackageNamesReachPowerShell() {
        #expect(WinUninstallRules.isSafePackageName("Microsoft.WindowsCalculator_11.2607.0.0_x64__8wekyb3d8bbwe"))
        #expect(WinUninstallRules.isSafePackageName("7EE7776C.LinkedInforWindows_3.0.43.0_x64__w1wdnht996qgy"))
        for bad in ["", "a'b", "a;Remove-Item C:\\", "a b", "a$(x)", "a`b", "a\"b", "pak\u{2019}age", String(repeating: "a", count: 256)] {
            #expect(!WinUninstallRules.isSafePackageName(bad), "\(bad)")
        }
    }

    @Test func steinraAndNotRemovableEntriesCannotBeUninstalled() {
        let ok = WinInstalled(source: .machine, key: "Git_is1", name: "Git", uninstallCommand: #""C:\Program Files\Git\unins000.exe""#)
        #expect(WinUninstallRules.canUninstall(ok))
        var own = ok; own.name = ThisApp.name
        #expect(!WinUninstallRules.canUninstall(own))
        var fixed = ok; fixed.noRemove = true
        #expect(!WinUninstallRules.canUninstall(fixed))
        var none = ok; none.uninstallCommand = nil
        #expect(!WinUninstallRules.canUninstall(none))
        let store = WinInstalled(source: .store, key: "Clipchamp.Clipchamp_4.7.10220.0_x64__yxz26nhyzhsrt", name: "Clipchamp")
        #expect(WinUninstallRules.canUninstall(store))
        var unsafe = store; unsafe.key = "x'; rm"
        #expect(!WinUninstallRules.canUninstall(unsafe))
    }

    @Test func aFolderInsideAProgramPlaceIsOffered() {
        #expect(offered("C:\\Program Files\\Audacity"))
        #expect(offered("C:\\Users\\me\\AppData\\Roaming\\audacity"))
        #expect(offered("C:\\ProgramData\\Vendor\\Thing"))
        #expect(offered("D:\\Games\\Breathedge"))
    }

    @Test func protectedFoldersAndEverythingAboveThemAreNeverOffered() {
        for folder in WinUninstallRules.protectedFolders(places) {
            #expect(!offered(folder), "\(folder)")
        }
        #expect(!offered("C:\\Users"), "above the user's folder")
        #expect(!offered("C:\\Users\\me\\AppData"), "above Roaming and Local")
        #expect(!offered("C:\\"), "a drive root")
        #expect(!offered("C:\\PROGRAM FILES"), "case does not matter")
        #expect(!offered("C:\\WINDOWS\\System32\\DriverStore\\x"), "inside Windows")
        #expect(!offered("C:\\Users\\me\\AppData\\Local\\Programs\\Steinra\\sub"), "inside Steinra")
    }

    @Test func aFolderHoldingAnotherProgramsInstallFolderIsNeverOffered() {
        // The Rockstar launcher's InstallLocation on the laptop is the whole Steam library.
        let games = ["D:\\SteamLibrary\\steamapps\\common\\Red Dead Redemption 2"]
        #expect(!offered("D:\\SteamLibrary", others: games))
        #expect(!offered("D:\\SteamLibrary\\steamapps\\common\\Red Dead Redemption 2", others: games), "the other's own folder")
        #expect(offered("D:\\SteamLibrary\\steamapps\\common\\Breathedge", others: games), "a sibling is fine")
    }

    @Test func aJunctionReachingOutsideIsJudgedWhereItLeads() {
        #expect(!offered("C:\\Program Files\\Vendor\\link", resolved: "C:\\Users\\me"))
        #expect(!offered("C:\\Program Files\\Vendor\\link", resolved: "C:\\WINDOWS\\System32"))
        #expect(!offered("C:\\Program Files\\Vendor\\link", resolved: "\\\\server\\share\\x"))
    }

    @Test func namesDropVersionsBitMarksAndTheVendorsWord() {
        #expect(WinUninstallRules.bareName("Audacity 3.7.6") == "Audacity")
        #expect(WinUninstallRules.bareName("Notepad++ (64-bit x64)") == "Notepad++")
        #expect(WinUninstallRules.bareName("Wireshark 4.6.10 x64") == "Wireshark")
        #expect(WinUninstallRules.bareName("NVIDIA App 11.0.9.565") == "NVIDIA App")
        #expect(WinUninstallRules.bareName("Visual Paradigm 18.1") == "Visual Paradigm")
        #expect(WinUninstallRules.bareName("Diversion Desktop v0.9.0") == "Diversion Desktop")
        #expect(WinUninstallRules.bareName("7-Zip") == "7-Zip", "a name that is only a number keeps it")
        #expect(WinUninstallRules.vendorName("Discord Inc.") == "Discord")
        #expect(WinUninstallRules.vendorName("Valve Corporation") == "Valve")
        #expect(WinUninstallRules.vendorName("The Wireshark developer community, https://www.wireshark.org") == "The Wireshark developer community")
        #expect(WinUninstallRules.vendorName("  ") == nil)
        let code = WinInstalled(source: .user, key: "{771FD6B0}_is1", name: "Microsoft Visual Studio Code (User)",
                                publisher: "Microsoft Corporation",
                                installLocation: "C:\\Users\\me\\AppData\\Local\\Programs\\Microsoft VS Code\\")
        #expect(WinUninstallRules.names(code) == ["Microsoft Visual Studio Code", "Visual Studio Code", "Microsoft VS Code"])
    }

    @Test func genericNamesFindNothing() {
        let e = WinInstalled(source: .machine, key: "x", name: "Intel", publisher: "Intel Corporation",
                             installLocation: "C:\\Program Files\\NVIDIA Corporation\\")
        #expect(WinUninstallRules.names(e).isEmpty)
    }

    @Test func candidatesTickOnlyTheEntrysOwnPieces() {
        let e = WinInstalled(source: .user, key: "Discord", name: "Discord", publisher: "Discord Inc.",
                             installLocation: "C:\\Users\\me\\AppData\\Local\\Discord",
                             uninstallCommand: "C:\\Users\\me\\AppData\\Local\\Discord\\Update.exe --uninstall")
        let pieces = WinUninstallRules.candidates(e, places: places)
        let own = pieces.filter { $0.match == .exact }.map(\.path)
        #expect(own == ["C:\\Users\\me\\AppData\\Local\\Discord", WinUninstallRules.uninstallKey + "\\Discord"])
        #expect(pieces.contains(WinPiece(kind: .roaming, path: "C:\\Users\\me\\AppData\\Roaming\\Discord", match: .name)))
        #expect(pieces.contains(WinPiece(kind: .registry, path: "Software\\Discord", match: .name)))
        // The install folder found again by name stays the exact piece, listed once.
        #expect(pieces.filter { $0.path.lowercased() == "c:\\users\\me\\appdata\\local\\discord" }.count == 1)
        let machine = WinInstalled(source: .machine, key: "Discord", name: "Discord")
        #expect(!WinUninstallRules.candidates(machine, places: places).contains { $0.path.hasPrefix(WinUninstallRules.uninstallKey) },
                "an HKLM entry's key is not the user's to remove")
    }

    @Test func aStoreAppLeavesOnlyItsPackageData() {
        let s = WinInstalled(source: .store, key: "Clipchamp.Clipchamp_4.7.10220.0_x64__yxz26nhyzhsrt", name: "Clipchamp",
                             packageFamily: "Clipchamp.Clipchamp_yxz26nhyzhsrt")
        #expect(WinUninstallRules.candidates(s, places: places)
                == [WinPiece(kind: .packageData, path: "C:\\Users\\me\\AppData\\Local\\Packages\\Clipchamp.Clipchamp_yxz26nhyzhsrt", match: .exact)])
        var bad = s; bad.packageFamily = "..\\..\\x"
        #expect(WinUninstallRules.candidates(bad, places: places).isEmpty)
    }

    @Test func aFolderStillHoldingProgramsIsNeverTickedForTheOwner() {
        let folder = WinPiece(kind: .installFolder, path: "C:\\Program Files\\Epic Games", match: .exact)
        #expect(WinUninstallRules.ticked(folder, holdsPrograms: false))
        #expect(!WinUninstallRules.ticked(folder, holdsPrograms: true))
        let named = WinPiece(kind: .roaming, path: "C:\\Users\\me\\AppData\\Roaming\\Epic", match: .name)
        #expect(!WinUninstallRules.ticked(named, holdsPrograms: false))
    }

    /// Ticks come only from looks after the uninstaller: the install folder that held its program before the uninstall
    /// and is left without one after starts ticked, as the entry's own piece; a piece the owner unticked stays so.
    @Test func ticksComeOnlyFromLooksAfterTheUninstaller() {
        let folder = WinPiece(kind: .installFolder, path: "C:\\Program Files\\Audacity", match: .exact)
        let shortcut = WinPiece(kind: .startMenu, path: "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs\\Audacity.lnk", match: .exact)
        let before = [WinFoundPiece(piece: folder, bytes: 9, holdsPrograms: true, needsAdmin: true),
                      WinFoundPiece(piece: shortcut, bytes: 1, holdsPrograms: false, needsAdmin: true)]
        let early = WinUninstallRules.ticks(found: before, uninstalled: false, ticked: [], seen: [])
        #expect(early.ticked.isEmpty && early.seen.isEmpty, "a look before the uninstaller ticks nothing and sees nothing")
        let after = [WinFoundPiece(piece: folder, bytes: 2, holdsPrograms: false, needsAdmin: true), before[1]]
        let first = WinUninstallRules.ticks(found: after, uninstalled: true, ticked: early.ticked, seen: early.seen)
        #expect(first.ticked == [folder.id, shortcut.id])
        // The owner unticks the shortcut; the next look keeps that, and a piece no longer found loses its tick.
        let again = WinUninstallRules.ticks(found: [after[1]], uninstalled: true, ticked: [folder.id], seen: first.seen)
        #expect(again.ticked.isEmpty)
        // T214: a program was put into the folder since: its tick was the look's, not his. His own on such a piece stays.
        let holds = [WinFoundPiece(piece: folder, bytes: 9, holdsPrograms: true, needsAdmin: true), after[1]]
        #expect(WinUninstallRules.ticks(found: holds, uninstalled: true, ticked: first.ticked, seen: first.seen, before: after).ticked == [shortcut.id])
        #expect(WinUninstallRules.ticks(found: holds, uninstalled: true, ticked: first.ticked, seen: first.seen, before: holds).ticked == first.ticked)
    }

    /// T251 (the Mac's T242): his tick on a folder found by its name, set while nobody was known to use it. Refused at the first press, for a task runs in it by now, it
    /// went at the second: the row named the task then, and the tick was older than that.
    @Test func aTickIsNoAnswerToAUserNamedAfterIt() {
        let folder = WinPiece(kind: .roaming, path: "C:\\Users\\me\\AppData\\Roaming\\Epic", match: .name)
        func row(_ who: String?) -> [WinFoundPiece] { [WinFoundPiece(piece: folder, bytes: 2, holdsPrograms: false, needsAdmin: false, startedBy: who)] }
        func after(_ before: String?, _ now: String?) -> Bool { !WinUninstallRules.ticks(found: row(now), uninstalled: true, ticked: [folder.id], seen: [folder.id], before: row(before)).ticked.isEmpty }
        #expect(!after(nil, "Backup task") && !after("Old task", "Backup task"), "named since his tick")
        #expect(after("Backup task", "Backup task") && after(nil, nil) && after("Backup task", nil), "he ticked it with the name on its row, or nobody is named")
    }

    /// A program Windows still lists with its uninstaller there was not removed: nothing of it starts ticked. One whose
    /// uninstaller is gone is a leftover entry, and a Store or portable program never counts.
    @Test func aProgramStillInstalledAfterItsUninstallerHasNothingTicked() {
        let vlc = WinInstalled(source: .machine, key: "VLC", name: "VLC media player",
                               uninstallCommand: "\"C:\\Program Files\\VideoLAN\\VLC\\uninstall.exe\"")
        let there: (String) -> Bool = { _ in true }, gone: (String) -> Bool = { _ in false }
        #expect(WinUninstallRules.isStillInstalled(vlc, listed: [vlc], exists: there))
        #expect(!WinUninstallRules.isStillInstalled(vlc, listed: [vlc], exists: gone), "its uninstaller is gone: a leftover entry")
        #expect(!WinUninstallRules.isStillInstalled(vlc, listed: [], exists: there), "no longer listed")
        var msi = vlc; msi.uninstallCommand = "MsiExec.exe /X{AB}"
        #expect(WinUninstallRules.isStillInstalled(vlc, listed: [msi], exists: gone), "judged by the entry as it reads now")
        var portable = vlc; portable.source = .portable
        #expect(!WinUninstallRules.isStillInstalled(portable, listed: [portable], exists: there))
        let shortcut = WinPiece(kind: .startMenu, path: "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs\\VLC.lnk", match: .exact)
        var found = WinFoundPiece(piece: shortcut, bytes: 1, holdsPrograms: false, needsAdmin: true)
        #expect(found.tickedByDefault)
        found.stillInstalled = vlc.name
        #expect(!found.tickedByDefault)
    }

    @Test func onlyAVendorsOwnUserKeysMayGo() {
        #expect(WinUninstallRules.isOfferedKey("Software\\Audacity"))
        #expect(WinUninstallRules.isOfferedKey("Software\\Valve\\Steam"))
        #expect(WinUninstallRules.isOfferedKey(WinUninstallRules.uninstallKey + "\\Discord"))
        for bad in ["Software", "Software\\Microsoft", "Software\\Microsoft\\Office", "Software\\Classes\\x",
                    "Software\\Policies\\x", WinUninstallRules.uninstallKey, WinUninstallRules.uninstallKey + "\\a\\b",
                    "Software\\..\\x", "Software\\\\x", "System\\x", "Software\\a/b"] {
            #expect(!WinUninstallRules.isOfferedKey(bad), "\(bad)")
        }
    }

    @Test func onlyTheUsersOwnFoldersMoveWithoutAnAdministrator() {
        #expect(!WinUninstallRules.needsAdmin(WinPiece(kind: .roaming, path: "C:\\Users\\me\\AppData\\Roaming\\x", match: .name), places: places))
        #expect(WinUninstallRules.needsAdmin(WinPiece(kind: .installFolder, path: "C:\\Program Files\\x", match: .exact), places: places))
        #expect(!WinUninstallRules.needsAdmin(WinPiece(kind: .registry, path: "Software\\x", match: .name), places: places))
    }

    @Test func aShortcutIsTheEntrysWhenItStartsSomethingInsideItsFolder() {
        #expect(WinUninstallRules.isOwnShortcut(target: "C:\\Program Files\\Audacity\\Audacity.exe", installFolder: "C:\\Program Files\\Audacity"))
        #expect(!WinUninstallRules.isOwnShortcut(target: "C:\\Program Files\\AudacityTools\\x.exe", installFolder: "C:\\Program Files\\Audacity"))
        #expect(!WinUninstallRules.isOwnShortcut(target: "C:\\x.exe", installFolder: nil))
    }
}

/// T202 (G1-8): an unquoted uninstall command ends where its program does, whatever its kind; one Steinra cannot read
/// starts nothing and says nothing about the program being gone.
@Suite struct UnquotedUninstallerTests {
    @Test func aScriptInAFolderWithSpacesIsTakenWhole() {
        #expect(WinUninstallRules.launch(#"C:\Program Files\Foo\uninstall.cmd /S"#)
                == WinLaunch(file: #"C:\Program Files\Foo\uninstall.cmd"#, arguments: "/S"))
        #expect(WinUninstallRules.launch(#"D:\My Tools\remove.BAT"#)?.file == #"D:\My Tools\remove.BAT"#)
        #expect(WinUninstallRules.launch(#"C:\x.exeold\My App\un.exe -q"#)?.file == #"C:\x.exeold\My App\un.exe"#)
        #expect(WinUninstallRules.launch(#"C:\Program Files\Foo\remove /S"#) == nil, "C:\\Program is never started")
        #expect(WinUninstallRules.launch("winget uninstall x")?.file == "winget")
        // T223: a bare command's argument is not its program: the uninstaller of an installed program read as gone.
        #expect(WinUninstallRules.launch(#"cmd /c C:\ProgramData\Foo\un.cmd /S"#) == WinLaunch(file: "cmd", arguments: #"/c C:\ProgramData\Foo\un.cmd /S"#))
        #expect(WinUninstallRules.launch("winget uninstall --id Zoom.Com")?.file == "winget" && WinUninstallRules.launch(#"cmd /c C:\Foo\un.exe"#)?.file == "cmd")
        #expect(WinUninstallRules.launch("Docker Desktop.exe /x")?.file == "Docker Desktop.exe")
        #expect(WinUninstallRules.launch(#"C:\Foo\tool --name x.exe"#) == nil, "x.exe is an argument")
        #expect(WinUninstallRules.launch(#"C:/Program Files/Foo/un.exe /S"#)?.file == "C:/Program Files/Foo/un.exe")
        #expect(WinUninstallRules.launch(#"\\server\my tools\un.exe /S"#)?.file == #"\\server\my tools\un.exe"#)
    }

    /// T223: a folder that could not be read whole may hold a program: his choice, never a tick of its own.
    @Test func aFolderNotReadWholeStartsUnticked() {
        let piece = WinPiece(kind: .installFolder, path: "C:\\ProgramData\\Vendor", match: .exact)
        #expect(WinFoundPiece(piece: piece, bytes: 1, holdsPrograms: false, needsAdmin: true).tickedByDefault)
        #expect(!WinFoundPiece(piece: piece, bytes: nil, holdsPrograms: false, needsAdmin: true, unread: true).tickedByDefault)
    }

    @Test func aCommandThatCannotBeReadIsNotGone() {
        func why(_ command: String?) -> Refusal? {
            WinUninstallRules.uninstallKeyRefusal(uninstallCommand: command, name: "Foo", exists: { _ in false })
        }
        #expect(why(#""C:\Program Files\Foo\un.exe"#) == .stillInstalled("Foo"), "an unclosed quote")
        #expect(why(#"%Tools%\Foo\un.exe"#) == .stillInstalled("Foo"), "a variable Windows may fill in")
        #expect(why(#"C:\Program Files\Foo\un.cmd"#) == nil && why(nil) == nil && why(" ") == nil)
    }
}
