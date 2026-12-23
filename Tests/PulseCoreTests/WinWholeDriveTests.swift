import Foundation
import Testing
@testable import PulseCore

/// T181: which entry of the system drive counts as which row, how rows fold and what no folder shows. Pure: no disk.
@Suite struct WinWholeDriveTests {
    let drive = "C:", profile = "C:\\Users\\me"

    func row(_ path: String, folder: Bool = true, parent: WinDriveRow = .otherRoot) -> WinDriveRow {
        WinDriveRules.row(of: path, isFolder: folder, parent: parent, drive: drive, profile: profile)
    }

    @Test func theRootsEntriesAreTheirRowsWhateverTheirCase() {
        #expect(row("C:\\Windows") == .windows)
        #expect(row("C:\\PROGRAM FILES") == .programFiles)
        #expect(row("C:\\Program Files (x86)") == .programFilesX86)
        #expect(row("C:\\ProgramData") == .programData)
        #expect(row("C:\\$Recycle.Bin") == .system(.recycleBin))
        #expect(row("C:\\pagefile.sys", folder: false) == .system(.pagefile))
        #expect(row("C:\\hiberfil.sys", folder: false) == .system(.hiberfil))
        #expect(row("C:\\swapfile.sys", folder: false) == .system(.swapfile))
        #expect(row("C:\\DumpStack.log.tmp", folder: false) == .system(.otherFiles))
        #expect(row("C:\\Projects") == .root("Projects"))
    }

    @Test func theUserFolderSplitsByEntryAndAppDataByItsThreeFolders() {
        #expect(row("C:\\Users\\me\\Desktop") == .home("Desktop"))
        #expect(row("C:\\Users\\me\\NTUSER.DAT", folder: false) == .otherHome)
        #expect(row("C:\\Users\\me\\AppData") == .otherAppData)
        #expect(row("C:\\Users\\me\\AppData\\Local") == .otherAppData)
        #expect(row("C:\\Users\\me\\appdata\\local\\Steam") == .appData("local\\Steam"))
        #expect(row("C:\\Users\\me\\AppData\\Roaming\\Code") == .appData("Roaming\\Code"))
        #expect(row("C:\\Users\\me\\AppData\\Local\\IconCache.db", folder: false) == .otherAppData)
        // Deeper entries keep their folder's row: the walk asks only decision folders' entries.
        #expect(row("C:\\Users\\me\\Desktop\\a\\b", parent: .home("Desktop")) == .home("Desktop"))
    }

    @Test func otherAccountsAreOneRow() {
        #expect(row("C:\\Users\\Public") == .otherAccounts)
        #expect(row("C:\\Users\\" + "desktop.ini", folder: false) == .otherAccounts)
        #expect(row(profile + "ant") == .otherAccounts, "a name that starts as the owner's is another account")
    }

    @Test func decisionFoldersAreTheRootUsersTheUserFolderAndAppData() {
        let d = WinDriveRules.decisionFolders(drive: drive, profile: profile)
        #expect(d == ["c:\\", "c:\\users", "c:\\users\\me", "c:\\users\\me\\appdata", "c:\\users\\me\\appdata\\local",
                      "c:\\users\\me\\appdata\\roaming", "c:\\users\\me\\appdata\\locallow"])
    }

    @Test func sectionsFoldSmallRowsAndTheRestIsWhatNoFolderShows() {
        let gb: UInt64 = 1_000_000_000
        let m = WinDriveMeasure(bytes: [
            .windows: 36 * gb, .programFiles: 52 * gb, .programData: 15 * gb,
            .home("Desktop"): 12 * gb, .home("Documents"): gb / 4, .otherHome: gb / 4,
            .appData("Local\\Steam"): 3 * gb, .appData("Local\\Tiny"): gb / 2,
            .root("Projects"): 3 * gb, .system(.pagefile): 13 * gb, .system(.recycleBin): gb,
        ], partly: [.programData])
        let s = WinDriveRules.sections(capacity: 511 * gb, free: 361 * gb, measure: m, drive: drive, profile: profile)
        #expect(s.map(\.group) == [.windows, .programs, .home, .appData, .rootFolders, .systemFiles], "no other accounts measured")
        let programs = s.first { $0.group == .programs }!
        #expect(programs.lines.map(\.row) == [.programFiles, .programData], "a folder the drive lacks is no row")
        #expect(programs.lines.last!.partly)
        let home = s.first { $0.group == .home }!
        #expect(home.lines.map(\.row) == [.home("Desktop"), .otherHome])
        #expect(home.lines.last!.bytes == gb / 2, "the small entry joins the files lying in the folder")
        let system = s.first { $0.group == .systemFiles }!
        // 150 GB used, 136 GB measured: 14 GB shown in no folder, the largest system row.
        #expect(system.lines.first == WinDriveLine(row: .system(.unattributed), bytes: 14 * gb, partly: false, path: nil))
        #expect(!system.lines.contains { $0.row == .system(.hiberfil) }, "no hibernation file, no row")
        let total = s.reduce(UInt64(0)) { $0 + $1.bytes }
        #expect(total + 361 * gb == 511 * gb, "rows and free space make the drive")
    }
}
