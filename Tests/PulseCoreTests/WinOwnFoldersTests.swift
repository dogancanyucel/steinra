import Foundation
import Testing
@testable import PulseCore

/// T178 (the Mac's T137): which folders the owner may add to Clean up disk on Windows, and the guard each child passes
/// right before it goes. Windows compares paths without case.
@Suite struct WinOwnFoldersTests {
    let home = "C:\\Users\\me"
    var places: WinOwnFolders.Places {
        WinOwnFolders.Places(home: home, systemDrive: "C:", offered: [home + "\\AppData\\Local\\Temp", "D:\\Epic Games\\UE_5.8"])
    }

    func why(_ path: String, real: String? = nil, saved: [String] = [], project: Set<String> = []) -> OwnFolderRefusal? {
        WinOwnFolders.refusal(path, real: real ?? path, places: places, saved: saved, holdsProject: { project.contains($0) })
    }

    @Test func aFolderOfHisOwnMayBeAddedInTheHomeFolderOrOnAnotherDrive() {
        #expect(why(home + "\\Downloads") == nil)
        #expect(why(home + "\\Documents\\Old exports") == nil, "a folder inside Documents may go; Documents itself may not")
        #expect(why("D:\\Renders") == nil)
        #expect(why("d:\\renders\\Week 3") == nil)
    }

    @Test func eachRefusalSaysWhy() {
        #expect(why("Downloads") == .notAFolder)
        #expect(why("C:\\Users\\me\\a\\..\\b") == .notAFolder)
        #expect(why("C:\\Users\\me\\Downloads\\") == .notAFolder)
        for wide in ["C:\\", "D:\\", "D:", home, "C:\\Users", "c:\\users\\ME"] { #expect(why(wide) == .tooWide, "\(wide)") }
        for system in ["C:\\Windows", "C:\\Program Files\\Steam", "C:\\ProgramData\\x", "C:\\Users\\" + "Other\\Downloads", "C:\\Games",
                       "D:\\Program Files", "D:\\Windows.old\\x"] {
            #expect(why(system) == .systemPlace, "\(system)")
        }
        #expect(why(home + "\\AppData\\Roaming\\Code") == .library)
        #expect(why(home + "\\.ssh") == .privateSettings)
        #expect(why(home + "\\.aws\\cli") == .privateSettings)
        #expect(why("D:\\$Recycle.Bin") == .privateSettings)
        #expect(why(home + "\\Desktop\\Projects\\Steinra") == .project)
        #expect(why("D:\\Work\\app", project: ["D:\\Work\\app"]) == .project)
        for mine in ["Desktop", "Documents", "Pictures", "Music", "Videos", "Saved Games", "OneDrive", "OneDrive - Acme"] {
            #expect(why(home + "\\" + mine) == .personal, "\(mine)")
        }
        #expect(why(home + "\\AppData\\Local\\Temp\\x") == .library, "AppData before the sections' roots")
        #expect(why("D:\\Epic Games\\UE_5.8\\Engine") == .alreadyOffered, "inside an engine version another section offers")
        #expect(why("D:\\Epic Games") == .alreadyOffered, "holding one")
        #expect(why(home + "\\Downloads", saved: ["c:\\users\\me\\downloads"]) == .alreadyAdded)
    }

    /// A link or junction is judged where Windows reaches through it too: a harmless name pointing at Windows' folder.
    @Test func thePathWindowsReachesIsJudgedToo() {
        #expect(why("D:\\Link", real: "C:\\Windows") == .systemPlace)
        #expect(why("D:\\Link", real: home) == .tooWide)
        #expect(why("D:\\Link", real: "\\\\?\\Volume{x}\\a") == .notAFolder)
    }

    @Test func aChildGoesOnlyFromAListedFolderThatStillPasses() {
        let saved = ["C:\\Users\\me\\Downloads"]
        func ok(_ child: String, saved: [String] = saved, resolve: [String: String] = [:], project: Bool = false) -> Bool {
            WinOwnFolders.isRemovable(child, saved: saved, places: places, resolve: { resolve[$0] ?? $0 }, holdsProject: { _ in project })
        }
        #expect(ok(home + "\\Downloads\\setup.exe"))
        #expect(ok(home + "\\downloads\\old"), "the list's folder without case")
        #expect(!ok(home + "\\Downloads\\a\\b.zip"), "only the folder's own children are offered")
        #expect(!ok(home + "\\Documents\\x"), "not in the list")
        #expect(!ok(home + "\\Downloads\\x", saved: []), "taken off the list since the scan")
        #expect(!ok(home + "\\Downloads\\link", resolve: [home + "\\Downloads\\link": home + "\\Documents"]), "a junction leading out")
        #expect(!ok(home + "\\Downloads\\x", project: true), "a project appeared in it since")
        #expect(!ok(home + "\\Downloads\\..\\Documents"))
        #expect(!ok(home + "\\.ssh\\id", saved: [home + "\\.ssh"]), "a list edited by hand is judged again")
    }

    @Test func addingKeepsTheOrderAndSaysWhyNot() {
        let first = WinOwnFolders.adding(home + "\\Downloads", to: [], real: home + "\\Downloads", places: places, holdsProject: { _ in false })
        #expect(first == .success([home + "\\Downloads"]))
        let second = WinOwnFolders.adding("D:\\Renders", to: [home + "\\Downloads"], real: "D:\\Renders", places: places, holdsProject: { _ in false })
        #expect(second == .success([home + "\\Downloads", "D:\\Renders"]))
        let refused = WinOwnFolders.adding(home + "\\Documents", to: [], real: home + "\\Documents", places: places, holdsProject: { _ in false })
        #expect(refused == .failure(OwnFolders.RefusedFolder(path: home + "\\Documents", why: .personal)))
    }

    /// A scan never ticks one: Steinra cannot tell whether anything in a folder of his is still wanted.
    @Test func yourFoldersAreNeverTickedAndComeFirst() {
        #expect(!WinDiskCategory.ownFolders.tickedByDefault)
        #expect(!WinDiskRules.ticked(.ownFolders, use: DiskUse(.used(Date(timeIntervalSince1970: 0)), now: Date())))
        #expect(WinDiskCategory.allCases.first == .ownFolders)
        #expect(!WinDiskCategory.ownFolders.isRebuiltCache && !WinDiskCategory.ownFolders.permanent)
    }
}
