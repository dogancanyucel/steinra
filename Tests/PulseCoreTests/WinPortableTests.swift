import Foundation
import Testing
@testable import PulseCore

/// Portable programs in Uninstall apps (T85): which folders may be a never-installed program's, the folder a started
/// program belongs to, what an installed program owns, and the name and entry the list shows.
@Suite struct WinPortableTests {
    let places = WinPlaces(home: "C:\\Users\\me", roaming: "C:\\Users\\me\\AppData\\Roaming",
                           local: "C:\\Users\\me\\AppData\\Local", programData: "C:\\ProgramData",
                           programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                           windows: "C:\\WINDOWS",
                           startMenus: ["C:\\Users\\me\\AppData\\Roaming\\Microsoft\\Windows\\Start Menu\\Programs",
                                        "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs"],
                           ownFolder: "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra")
    var bases: [String] {
        WinPortableRules.bases(home: "C:\\Users\\me", known: ["C:\\Users\\me\\Downloads", "C:\\Users\\me\\Desktop",
                                                              "C:\\Users\\me\\Documents", "C:\\Users\\me"], drives: ["C:\\", "D:\\"])
    }

    @Test func basesAreTheHomeItsThreeFoldersAndEachDriveOnce() {
        #expect(bases == ["C:\\Users\\me", "C:\\Users\\me\\Downloads", "C:\\Users\\me\\Desktop", "C:\\Users\\me\\Documents", "C:\\", "D:\\"])
    }

    /// Laptop 2026-12-05: G-Helper's folder in the home folder, a tool in Downloads and Python at the drive's root had a
    /// program at their top; the profile's own folders, dot folders and the drive's own never count.
    @Test func onlyAFolderOfItsOwnMayBeAProgramsFolder() {
        func may(_ folder: String, _ base: String) -> Bool {
            WinPortableRules.mayBeProgramFolder(folder, below: base, bases: bases, places: places)
        }
        #expect(may("C:\\Users\\me\\GHelper", "C:\\Users\\me"))
        #expect(may("C:\\Users\\me\\Downloads\\RTL9210B_fw_1.34.39", "C:\\Users\\me\\Downloads"))
        #expect(may("C:\\Python315", "C:\\"))
        #expect(may("D:\\Tools", "D:\\"))
        #expect(!may("C:\\Users\\me\\Downloads", "C:\\Users\\me"), "a base of its own")
        #expect(!may("C:\\Users\\me\\AppData", "C:\\Users\\me"))
        #expect(!may("C:\\Users\\me\\.diversion", "C:\\Users\\me"))
        #expect(!may("C:\\Users\\me\\OneDrive", "C:\\Users\\me"))
        #expect(!may("C:\\WINDOWS", "C:\\"))
        #expect(!may("C:\\Program Files", "C:\\"))
        #expect(!may("D:\\SteamLibrary", "D:\\"), "it holds every game")
        #expect(!may("C:\\$Recycle.Bin", "C:\\"))
        #expect(!may("C:\\Users\\me\\GHelper\\bin", "C:\\Users\\me"), "only right below a base")
        // Documents moved to another drive is a base of its own there, never a program's folder below that drive.
        let moved = WinPortableRules.bases(home: "C:\\Users\\me", known: ["D:\\Docs"], drives: ["C:\\", "D:\\"])
        #expect(!WinPortableRules.mayBeProgramFolder("D:\\Docs", below: "D:\\", bases: moved, places: places))
        // T223: Pictures moved to another drive, and a company's OneDrive, each with one .exe at its top.
        var his = places
        his.personal = ["D:\\Photos", "D:\\Mine\\Videos"]
        for (folder, base) in [("D:\\Photos", "D:\\"), ("D:\\Mine", "D:\\"), ("C:\\Users\\me\\OneDrive - Firma", "C:\\Users\\me"), ("D:\\OneDrive", "D:\\")] {
            #expect(!WinPortableRules.mayBeProgramFolder(folder, below: base, bases: bases, places: his), "\(folder)")
        }
        #expect(WinPortableRules.mayBeProgramFolder("D:\\Tools", below: "D:\\", bases: bases, places: his))
    }

    /// A started program belongs to the top folder below the deepest base or program place holding it.
    @Test func aStartedProgramBelongsToTheTopFolderHoldingIt() {
        func folder(_ program: String) -> String? { WinPortableRules.programFolder(of: program, bases: bases, places: places) }
        #expect(folder("C:\\Users\\me\\GHelper\\GHelper.exe") == "C:\\Users\\me\\GHelper")
        #expect(folder("C:\\Users\\me\\Downloads\\Tool\\bin\\tool.exe") == "C:\\Users\\me\\Downloads\\Tool")
        #expect(folder("C:\\Users\\me\\AppData\\Local\\Discord\\Update.exe") == "C:\\Users\\me\\AppData\\Local\\Discord")
        #expect(folder("C:\\Users\\me\\AppData\\Local\\Programs\\HyperFrames\\hf.exe") == "C:\\Users\\me\\AppData\\Local\\Programs\\HyperFrames")
        #expect(folder("C:\\Tools\\x\\x.exe") == "C:\\Tools")
        #expect(folder("C:\\Users\\me\\Downloads\\setup.exe") == nil, "right inside a base: an installer, not a program's folder")
        #expect(folder("C:\\WINDOWS\\System32\\svchost.exe") == nil)
        #expect(folder("C:\\Users\\me\\AppData\\Local\\Programs\\Steinra\\Steinra.exe") == nil)
        #expect(folder("C:\\Users\\me\\AppData\\Local\\Microsoft\\Teams\\t.exe") == nil, "Windows' own top folder")
        #expect(folder("C:\\Users\\me\\.diversion\\bin\\dv.exe") == nil)
    }

    /// A folder an installed program lives in, holds, sits in or goes by its name is that program's; a shared word is not.
    @Test func whatAnInstalledProgramOwnsIsNeverPortable() {
        let python = WinInstalled(source: .machine, key: "py", name: "Python 3.15.2", installLocation: "C:\\Python315")
        let tools = WinInstalled(source: .user, key: "t", name: "Some Tool", installLocation: "C:\\Tools\\SomeTool")
        let code = WinInstalled(source: .user, key: "c", name: "Microsoft Visual Studio Code")
        let owners = WinGoneRules.owners([python, tools, code], packages: [])
        #expect(WinPortableRules.isOwned("C:\\Python315", owners: owners))
        #expect(WinPortableRules.isOwned("C:\\Tools", owners: owners), "it holds an installed program")
        #expect(WinPortableRules.isOwned("C:\\Users\\me\\Some Tool", owners: owners), "it goes by an installed program's name")
        #expect(!WinPortableRules.isOwned("C:\\Users\\me\\GHelper", owners: owners))
        #expect(!WinPortableRules.isOwned("C:\\Users\\me\\Code", owners: owners), "a word of a name is not ownership")
    }

    @Test func theNameComesFromTheProgramItselfElseTheFolder() {
        let top = ["C:\\Users\\me\\GHelper\\updater.exe", "C:\\Users\\me\\GHelper\\GHelper.exe"]
        #expect(WinPortableRules.mainProgram(folder: "C:\\Users\\me\\GHelper", programs: top, started: []) == top[1])
        #expect(WinPortableRules.mainProgram(folder: "C:\\x\\Tool", programs: ["C:\\x\\Tool\\b.exe", "C:\\x\\Tool\\a.exe"],
                                             started: ["C:\\x\\Tool\\b.exe"]) == "C:\\x\\Tool\\b.exe")
        #expect(WinPortableRules.mainProgram(folder: "C:\\x\\Tool", programs: ["C:\\x\\Tool\\b.exe", "C:\\x\\Tool\\a.exe"], started: [])
                == "C:\\x\\Tool\\a.exe")
        #expect(WinPortableRules.mainProgram(folder: "C:\\x\\Tool", programs: [], started: ["C:\\x\\Tool\\bin\\t.exe"]) == "C:\\x\\Tool\\bin\\t.exe")
        #expect(WinPortableRules.mainProgram(folder: "C:\\x\\Tool", programs: [], started: []) == nil)
        #expect(WinPortableRules.displayName(description: "G-Helper", product: "GHelper", folder: "C:\\Users\\me\\GHelper") == "G-Helper")
        #expect(WinPortableRules.displayName(description: "  ", product: "Tool Pro", folder: "C:\\x\\Tool") == "Tool Pro")
        #expect(WinPortableRules.displayName(description: nil, product: nil, folder: "C:\\x\\Tool") == "Tool")
    }

    /// The entry is the folder's: Uninstall… needs no uninstaller, and T51's pieces start from the folder.
    @Test func aPortableEntryUninstallsWithoutAnUninstaller() {
        let e = WinPortableRules.entry(folder: "C:\\Users\\me\\GHelper", name: "G-Helper", publisher: nil, version: "0.230", bytes: 6_000_000)
        #expect(e.isPortable && e.id == "portable:C:\\Users\\me\\GHelper")
        #expect(WinUninstallRules.canUninstall(e))
        #expect(WinUninstallRules.installFolder(e) == "C:\\Users\\me\\GHelper")
        #expect(WinUninstallRules.machineUninstallKey(e) == nil)
        let pieces = WinUninstallRules.candidates(e, places: places)
        #expect(pieces.contains(WinPiece(kind: .installFolder, path: "C:\\Users\\me\\GHelper", match: .exact)))
        #expect(pieces.contains(WinPiece(kind: .roaming, path: "C:\\Users\\me\\AppData\\Roaming\\GHelper", match: .name)))
        #expect(pieces.contains(WinPiece(kind: .programData, path: "C:\\ProgramData\\GHelper", match: .name)))
        var broken = e; broken.installLocation = nil
        #expect(!WinUninstallRules.canUninstall(broken))
    }
}
