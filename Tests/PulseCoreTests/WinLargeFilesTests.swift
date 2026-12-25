import Foundation
import Testing
@testable import PulseCore

/// Clean up disk's large files on Windows (T97, DECISIONS "T97"): where the walk goes, whose a file is, which section it
/// lands in (owner 2026-12-05: nothing locked by rule; a program's file is Check first; only an open file is In use),
/// and the guard right before a move.
@Suite struct WinLargeFilesTests {
    let places = WinPlaces(home: "C:\\Users\\me", roaming: "C:\\Users\\me\\AppData\\Roaming",
                           local: "C:\\Users\\me\\AppData\\Local", programData: "C:\\ProgramData",
                           programFiles: "C:\\Program Files", programFilesX86: "C:\\Program Files (x86)",
                           windows: "C:\\WINDOWS", startMenus: [],
                           ownFolder: "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra")
    let drives = ["C:\\", "D:\\"]
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }
    func file(_ path: String, days: Double? = 400, owner: WinLargeFile.Owner? = nil, open: [String] = [],
              unread: Bool = false) -> WinLargeFile {
        WinLargeFile(path: path, bytes: 600_000_000, touched: days.map(daysAgo), owner: owner, openIn: open, openUnread: unread)
    }

    /// Windows' own folders, a drive's system folders, Clean up disk's cache roots, the projects folder and Steinra's
    /// own are never walked; AppData, ProgramData's program folders and a second drive's games are.
    @Test func theWalkLeavesOutWindowsOwnFoldersOnly() {
        for skipped in ["C:\\WINDOWS", "C:\\Windows\\System32", "C:\\$Recycle.Bin", "C:\\System Volume Information",
                        "D:\\$RECYCLE.BIN", "C:\\Recovery", "C:\\Windows.old", "C:\\Program Files\\Windows Defender",
                        "C:\\Program Files\\WindowsApps", "C:\\Program Files (x86)\\Windows NT", "C:\\ProgramData\\Microsoft\\Windows",
                        "C:\\ProgramData\\Microsoft\\Windows Defender", "C:\\Users\\me\\AppData\\Local\\Temp",
                        "C:\\Users\\me\\AppData\\Local\\pip\\Cache", "C:\\Users\\me\\.gradle\\.tmp", "C:\\Users\\me\\Desktop\\Projects\\Sinew",
                        "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra"] {
            #expect(WinLargeFiles.isSkipped(skipped, places: places), "\(skipped)")
        }
        for walked in ["C:\\Users\\me\\AppData", "C:\\Users\\me\\AppData\\Local\\Docker", "C:\\ProgramData\\Microsoft",
                       "C:\\ProgramData\\Microsoft\\VisualStudio", "C:\\Program Files\\Epic Games", "D:\\SteamLibrary",
                       "C:\\Projects", "C:\\Users\\me\\Downloads", "C:\\Users\\me\\AppData\\Local\\Microsoft\\WindowsApps"] {
            #expect(!WinLargeFiles.isSkipped(walked, places: places), "\(walked)")
        }
        #expect(WinLargeFiles.roots(.quick, places: places, drives: drives)
                == ["C:\\Users\\me\\Downloads", "C:\\Users\\me\\Desktop", "C:\\Users\\me\\Documents", "C:\\Users\\me\\Videos"])
        #expect(WinLargeFiles.roots(.deep, places: places, drives: drives) == drives)
    }

    /// The quick scan lists only files not opened for 3 months; the deep scan lists every one (owner: all, each with
    /// what uses it). A file whose dates cannot be read is not old.
    @Test func theQuickScanListsOldFilesTheDeepScanAll() {
        #expect(WinLargeFiles.listed(file("C:\\Users\\me\\Downloads\\a.iso", days: 100), depth: .quick, now: now))
        #expect(!WinLargeFiles.listed(file("C:\\Users\\me\\Downloads\\a.iso", days: 20), depth: .quick, now: now))
        #expect(!WinLargeFiles.listed(file("C:\\Users\\me\\Downloads\\a.iso", days: nil), depth: .quick, now: now))
        #expect(WinLargeFiles.listed(file("C:\\Users\\me\\Downloads\\a.iso", days: 0), depth: .deep, now: now))
        #expect(WinLargeFiles.listed(file("C:\\Users\\me\\Downloads\\a.iso", days: nil), depth: .deep, now: now))
    }

    /// Open in a running program -> In use; a program's file, old or not -> Check first; an old file nobody owns -> Not
    /// used; a recent or undated file nobody owns -> Check first.
    @Test func eachFileLandsInItsSection() {
        let docker = WinLargeFile.Owner(app: "Docker Desktop", sure: false)
        #expect(WinLargeFiles.section(file("C:\\a", days: 900, owner: docker, open: ["vmmem"]), depth: .deep, now: now) == .inUse)
        #expect(WinLargeFiles.section(file("C:\\a", days: 900, open: ["Claude"]), depth: .deep, now: now) == .inUse)
        #expect(WinLargeFiles.section(file("C:\\a", days: 900, owner: docker), depth: .deep, now: now) == .check)
        #expect(WinLargeFiles.section(file("C:\\a", days: 900), depth: .deep, now: now) == .unused)
        #expect(WinLargeFiles.section(file("C:\\a", days: 200), depth: .deep, now: now) == .check)   // under 12 months
        #expect(WinLargeFiles.section(file("C:\\a", days: 200), depth: .quick, now: now) == .unused) // over 3 months
        #expect(WinLargeFiles.section(file("C:\\a", days: nil), depth: .deep, now: now) == .check)
        // T108: Windows would not say who has it open - Check first, not Not used.
        #expect(WinLargeFiles.section(file("C:\\a", days: 900, unread: true), depth: .deep, now: now) == .check)
    }

    /// A file belongs to the program living in a folder above it, else to the one owning its top-level program folder;
    /// a shared folder (Microsoft, NVIDIA Corporation, Packages) hands the question to the folder below it.
    @Test func aFileIsOwnedByItsProgram() {
        let entries = [
            WinInstalled(source: .machine, key: "Delphi", name: "Delphi 2021.10b", publisher: "Delphi",
                         installLocation: "C:\\Program Files (x86)\\Delphi 2021.10b Software\\"),
            WinInstalled(source: .user, key: "Docker Desktop", name: "Docker Desktop", publisher: "Docker Inc."),
            WinInstalled(source: .machine, key: "NVIDIA App", name: "NVIDIA App", publisher: "NVIDIA Corporation"),
            WinInstalled(source: .machine, key: "VS", name: "Visual Studio Community 2022", publisher: "Microsoft Corporation"),
        ]
        let owners = WinGoneRules.owners(entries, packages: ["Claude_pzs8sxrjxfjjc"])
        func owner(_ p: String) -> WinLargeFile.Owner? { WinLargeFiles.owner(p, owners: owners, places: places) }
        #expect(owner("C:\\Program Files (x86)\\Delphi 2021.10b Software\\Data\\TecDocLinks.sdf") == .init(app: "Delphi 2021.10b", sure: true))
        #expect(owner("C:\\Users\\me\\AppData\\Local\\Docker\\wsl\\disk\\docker_data.vhdx") == .init(app: "Docker Desktop", sure: false))
        #expect(owner("C:\\ProgramData\\NVIDIA Corporation\\NVIDIA App\\UpdateFramework\\x.exe") == .init(app: "NVIDIA App", sure: true))
        #expect(owner("C:\\ProgramData\\Microsoft\\VisualStudio\\Packages\\ndk.zip") == .init(app: "Visual Studio Community 2022", sure: false))
        #expect(owner("C:\\Users\\me\\AppData\\Local\\Packages\\Claude_pzs8sxrjxfjjc\\LocalCache\\x.vhdx")?.app == "Claude")
        // The owner's own files, and a top-level folder nothing owns.
        #expect(owner("C:\\Users\\me\\Downloads\\Visual_Paradigm.exe") == nil)
        #expect(owner("C:\\Users\\me\\AppData\\Local\\SomethingElse\\x.bin") == nil)
        #expect(owner("D:\\Movies\\film.mkv") == nil)
    }

    /// The last word before a move: a plain path to a file inside the scan's roots, reached as written, in no skipped
    /// folder.
    @Test func theGuardRefusesWhatTheScanCouldNotHaveOffered() {
        func ok(_ p: String, _ d: OldFiles.Depth, resolved: String? = nil) -> Bool {
            WinLargeFiles.isRemovable(p, resolved: resolved ?? p, depth: d, places: places, drives: drives)
        }
        #expect(ok("C:\\Users\\me\\Downloads\\a.iso", .quick))
        #expect(ok("C:\\Users\\me\\AppData\\Local\\Docker\\wsl\\disk\\docker_data.vhdx", .deep))
        #expect(ok("D:\\Movies\\film.mkv", .deep))
        #expect(!ok("C:\\Users\\me\\AppData\\Local\\Docker\\x.vhdx", .quick))    // the quick scan never walks AppData
        #expect(!ok("C:\\Users\\me\\Downloads\\a.iso", .quick, resolved: "C:\\Users\\me\\AppData\\a.iso"))  // through a link
        #expect(!ok("C:\\WINDOWS\\System32\\big.dll", .deep))
        #expect(!ok("C:\\pagefile.sys", .deep))                                  // a drive root's own file
        #expect(!ok("C:\\Users\\me\\AppData\\Local\\Temp\\x.bin", .deep))         // Clean up disk's own root
        #expect(!ok("C:\\Users\\me\\Downloads\\..\\AppData\\a.iso", .quick))
        #expect(!ok("E:\\Movies\\film.mkv", .deep))                               // a drive the scan did not walk
        #expect(!ok("\\\\server\\share\\a.iso", .deep))
    }

    /// Right before a move the file must still be large and untouched since the scan, and for the quick scan old.
    @Test func aFileTouchedSinceTheScanStays() {
        let scanned = file("C:\\Users\\me\\Downloads\\a.iso", days: 100)
        let when = scanned.touched!
        func same(_ t: Date?, _ bytes: UInt64 = 600_000_000, _ d: OldFiles.Depth = .quick) -> Bool {
            WinLargeFiles.unchanged(scanned: scanned, nowTouched: t, nowBytes: bytes, depth: d, now: now)
        }
        #expect(same(when))
        #expect(same(when.addingTimeInterval(1)))                 // the clock's step
        #expect(!same(when.addingTimeInterval(60)))               // opened since
        #expect(!same(nil))                                       // dates no longer readable
        #expect(!same(when, 1_000))                               // no longer a large file
        let recent = file("C:\\a", days: 10)
        #expect(!WinLargeFiles.unchanged(scanned: recent, nowTouched: recent.touched, nowBytes: recent.bytes, depth: .quick, now: now))
        #expect(WinLargeFiles.unchanged(scanned: recent, nowTouched: recent.touched, nowBytes: recent.bytes, depth: .deep, now: now))
    }

    /// The section's rows: Not used, Check first, In use, largest first in each, none ticked, the scan named.
    @Test func theGroupOrdersRowsBySectionAndTicksNone() {
        let big = WinLargeFile(path: "C:\\b", bytes: 9_000_000_000, touched: daysAgo(900), openIn: ["vmmem"])
        let owned = WinLargeFile(path: "C:\\o", bytes: 2_000_000_000, touched: daysAgo(900), owner: .init(app: "X", sure: true))
        let old1 = WinLargeFile(path: "C:\\u1", bytes: 700_000_000, touched: daysAgo(900))
        let old2 = WinLargeFile(path: "C:\\u2", bytes: 800_000_000, touched: daysAgo(900))
        let g = WinLargeFiles.group([big, old1, owned, old2], depth: .deep, unread: false, now: now)
        #expect(g.items.map(\.paths) == [["C:\\u2"], ["C:\\u1"], ["C:\\o"], ["C:\\b"]])
        #expect(g.items.allSatisfy { !$0.ticked && $0.category == .largeFiles && $0.large != nil })
        #expect(g.note == .largeFiles(.deep))
        #expect(g.bytes == 12_500_000_000)
        #expect(WinLargeFiles.group([], depth: .quick, unread: true, now: now).note == .folderUnread)
        #expect(!WinDiskCategory.largeFiles.tickedByDefault)
    }

    /// The leftovers' owner rule names the program too (T97 reads it); the T96 answer is unchanged.
    @Test func theOwnerRuleNamesTheProgram() {
        let entries = [WinInstalled(source: .machine, key: "{GUID}", name: "Epic Games Launcher", publisher: "Epic Games, Inc.",
                                    installLocation: "C:\\Program Files (x86)\\Epic Games\\")]
        let owners = WinGoneRules.owners(entries, packages: [])
        #expect(WinGoneRules.owner("C:\\Program Files (x86)\\Epic Games", owners: owners)! == ("Epic Games Launcher", true))
        #expect(WinGoneRules.owner("C:\\Users\\me\\AppData\\Local\\Epic", owners: owners)! == ("Epic Games Launcher", false))
        #expect(WinGoneRules.ownership("C:\\Program Files (x86)\\Epic Games", owners: owners) == .owned)
        #expect(WinGoneRules.owner("C:\\Users\\me\\AppData\\Local\\Nothing", owners: owners) == nil)
    }
}
