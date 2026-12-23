import Foundation
import Testing
@testable import PulseCore

/// T223, group B: what a fresh reader found in Clean up disk on Windows, the rules that need no disk.
@Suite struct WinDiskReaderTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let home = "C:\\Users\\me"
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    /// B10: a walk that could not list everything knew only that what it saw was old, and a cache read in part was ticked as unused.
    @Test func whatWasReadInPartIsNotOld() {
        #expect(WinDiskRules.lastChange(ago(60), unread: false, now: now) == ago(60))
        #expect(WinDiskRules.lastChange(ago(60), unread: true, now: now) == nil, "the part not read may be from today")
        #expect(WinDiskRules.lastChange(ago(2), unread: true, now: now) == ago(2), "used two days ago at the latest: that much is known")
        #expect(WinDiskRules.lastChange(nil, unread: true, now: now) == nil && WinDiskRules.lastChange(nil, unread: false, now: now) == nil)
    }

    /// B4: the move asks what the scan asked, and goes only on what the row said.
    @Test func aRowGoesOnlyOnWhatItSaid() {
        let old = DiskUseFact.used(ago(60))
        #expect(!WinDiskRules.isUsedSince(old, now: old) && !WinDiskRules.isUsedSince(.noEmulatorUsesIt, now: .noEmulatorUsesIt))
        #expect(WinDiskRules.isUsedSince(old, now: .projectsUseIt(["Sinew"])) && WinDiskRules.isUsedSince(nil, now: .emulatorsUseIt(["Pixel"])))
        #expect(WinDiskRules.isUsedSince(old, now: nil) && WinDiskRules.isUsedSince(.noEmulatorUsesIt, now: nil), "nobody can say any more")
        #expect(!WinDiskRules.isUsedSince(nil, now: nil), "it said that it is not known")
        #expect(!WinDiskRules.isUsedSince(.projectsUseIt(["Sinew"]), now: .projectsUseIt(["Sinew", "New"])) && !WinDiskRules.isUsedSince(.emulatorsUseIt(["P"]), now: nil), "he answered for that")
    }

    /// B11: a cache cleaned once was "seen before" for as long as Steinra ran, and its missing tick was taken for his own untick.
    @Test func aCacheThatCameBackIsANewRow() {
        func npm(_ ticked: Bool) -> WinDiskItem { WinDiskItem(category: .npm, label: "npm", paths: ["C:\\n\\a"], bytes: 1, ticked: ticked) }
        func group(_ items: [WinDiskItem], note: WinDiskNote? = nil) -> WinDiskGroup { WinDiskGroup(category: .npm, items: items, note: note) }
        let temp = WinDiskItem(category: .temp, label: "Temp", paths: ["C:\\t"], bytes: 1, ticked: false)
        var seen = WinDiskRules.seen([temp.tickKey: temp], rescanned: group([npm(true)]))
        #expect(Set(seen.keys) == [temp.tickKey, npm(true).tickKey])
        #expect(WinDiskRules.ticks([], rescanned: group([npm(true)]), seen: seen).isEmpty, "his own untick stands")
        seen = WinDiskRules.seen(seen, rescanned: group([], note: .nothingCached))
        #expect(Set(seen.keys) == [temp.tickKey], "gone from its own section alone")
        #expect(WinDiskRules.ticks([], rescanned: group([npm(true)]), seen: seen) == [npm(true).tickKey], "back a month later, unused: ticked by the scan as ever")
        let unread = WinDiskRules.seen([npm(true).tickKey: npm(true)], rescanned: group([], note: .folderUnread))
        #expect(unread.count == 1, "a section that could not be read says nothing of what is gone")
    }

    /// B11, after a clean-up: what went is a new row when it is back. A bin Windows did not empty is not among them: it holds what was just moved there, and
    /// taken for a new row it kept its tick, so the next press would have taken that for good.
    @Test func aBinThatWasNotEmptiedLosesItsTick() {
        func npm() -> WinDiskItem { WinDiskItem(category: .npm, label: "npm", paths: ["C:\\n\\a"], bytes: 1, ticked: true) }
        func bin(_ entries: Int) -> WinDiskItem { WinDiskItem(category: .recycleBin, label: .trashEntries(entries), paths: [], bytes: UInt64(entries), ticked: false) }
        let temp = WinDiskItem(category: .temp, label: "Temp", paths: ["C:\\t"], bytes: 1, ticked: false)
        let known = [npm().tickKey: npm(), temp.tickKey: temp, bin(3).tickKey: bin(3)]
        let after = WinDiskRules.seenAfterCleanUp(known, cleaned: [npm(), temp], failed: [temp.tickKey])
        #expect(Set(after.keys) == [temp.tickKey, bin(3).tickKey])
        #expect(WinDiskRules.ticks([bin(3).tickKey], rescanned: WinDiskGroup(category: .recycleBin, items: [bin(9)]), seen: after).isEmpty)
    }

    /// B8: OneDrive's backup or the Location tab keeps them elsewhere; the scan of `home\\Documents` found nothing and did not say so.
    @Test func hisFoldersAreWhereWindowsKeepsThem() {
        let moved = WinUserFolders(home: home, desktop: "D:\\Desk\\", documents: "D:\\Documents", downloads: nil, videos: "")
        #expect(moved == WinUserFolders(home: home, desktop: "D:\\Desk", documents: "D:\\Documents") && moved.downloads == home + "\\Downloads" && moved.videos == home + "\\Videos")
        let places = WinPlaces(home: home, roaming: home + "\\AppData\\Roaming", local: home + "\\AppData\\Local", programData: "C:\\ProgramData", programFiles: "C:\\Program Files",
                               programFilesX86: "C:\\Program Files (x86)", windows: "C:\\Windows", startMenus: [], ownFolder: home + "\\AppData\\Local\\Programs\\Steinra", folders: moved)
        #expect(WinLargeFiles.roots(.quick, places: places, drives: []) == [home + "\\Downloads", "D:\\Desk", "D:\\Documents", home + "\\Videos"])
        #expect(WinLargeFiles.outermost(["D:\\A", "D:\\B\\In", "D:\\b", "d:\\a", "D:\\Bc"]) == ["D:\\A", "D:\\b", "D:\\Bc"], "one he keeps in another is walked once")
        #expect(WinLargeFiles.isSkipped("D:\\Desk\\Projects", places: places) && WinLargeFiles.isSkipped("D:\\Desk\\projects\\a", places: places) && !WinLargeFiles.isSkipped(home + "\\Desktop\\Projects", places: places))
        #expect(WinDiskRules.projectFolders(moved).map(\.path) == ["D:\\Documents\\Unreal Projects", "D:\\Desk"])
        let own = WinOwnFolders.Places(home: home, systemDrive: "C:", offered: [], personal: ["D:\\Desk"], desktop: "D:\\Desk")
        func why(_ path: String) -> OwnFolderRefusal? { WinOwnFolders.refusal(path, real: path, places: own, saved: [], holdsProject: { _ in false }) }
        #expect(why("D:\\Desk\\Projects") == .project && why("D:\\Desk\\Projects\\a") == .project && why("D:\\Desk\\Old") == nil)
    }

    /// B3: a tick on a file of another section's moved a model's weights or an emulator's disk alone.
    @Test func aFileAnotherSectionOffersIsNoLargeFile() {
        let places = WinPlaces(home: home, roaming: home + "\\AppData\\Roaming", local: home + "\\AppData\\Local", programData: "C:\\ProgramData", programFiles: "C:\\Program Files",
                               programFilesX86: "C:\\Program Files (x86)", windows: "C:\\Windows", startMenus: [], ownFolder: home + "\\AppData\\Local\\Programs\\Steinra")
        let disk = home + "\\.android\\avd\\P.avd\\userdata-qemu.img", film = home + "\\Films\\a.mkv"
        func goes(_ path: String, _ offered: [String]) -> Bool { WinLargeFiles.isRemovable(path, resolved: path, depth: .deep, places: places, drives: ["C:\\"], offered: offered) }
        #expect(goes(disk, []) && !goes(disk, [home + "\\.ANDROID\\avd"]) && goes(film, [home + "\\.android\\avd"]))
    }

    /// K3: every way to read a path without quotes gave the entry a folder, the one above its own too, and another game's leftover "belonged" to this one.
    @Test func aFileBelongsToTheProgramItsPathMeans() {
        let places = WinPlaces(home: home, roaming: home + "\\AppData\\Roaming", local: home + "\\AppData\\Local", programData: "C:\\ProgramData", programFiles: "C:\\Program Files",
                               programFilesX86: "C:\\Program Files (x86)", windows: "C:\\Windows", startMenus: [], ownFolder: home + "\\AppData\\Local\\Programs\\Steinra")
        func owner(_ path: String, icon: String? = nil, uninstall: String? = nil) -> String? {
            let entry = WinInstalled(source: .machine, key: "C", name: "Cyberpunk 2077", uninstallCommand: uninstall, displayIcon: icon)
            return WinLargeFiles.owner(path, owners: WinGoneRules.owners([entry], packages: []), places: places)?.app
        }
        let icon = #"D:\GOG Games\Cyberpunk 2077\goggame.ico"#, steam = #"D:\SteamLibrary\steamapps\common\Some Game\x.exe,0"#
        #expect(owner(#"D:\GOG Games\OldGame\data.pak"#, icon: icon) == nil && owner(#"D:\GOG Games\Cyberpunk 2077\a\data.pak"#, icon: icon) == "Cyberpunk 2077")
        #expect(owner(#"D:\SteamLibrary\steamapps\common\Old\data.pak"#, icon: steam) == nil && owner(#"D:\SteamLibrary\steamapps\common\Some Game\data.pak"#, icon: steam) != nil)
        // What follows the uninstaller is no folder of its.
        let line = #"D:\My Tools\Foo Bar\un.exe -log sub\a.txt"#
        #expect(WinUninstallRules.homes(WinInstalled(source: .machine, key: "F", name: "Foo", uninstallCommand: line)) == [#"D:\My Tools\Foo Bar"#])
        // Where a folder may only be kept, every reading counts still.
        #expect(WinUninstallRules.ownFolders(WinInstalled(source: .machine, key: "C", name: "C", displayIcon: icon)).contains(#"D:\GOG Games"#))
    }

    /// B15: "one inside another" by where Windows reaches: a junction beside its own target had the same files in two rows.
    @Test func aJunctionToAListedFolderIsThatFolder() {
        let places = WinOwnFolders.Places(home: home, systemDrive: "C:", offered: [])
        func why(_ path: String, real: String, saved: [String], reach: [String: String] = [:]) -> OwnFolderRefusal? {
            WinOwnFolders.refusal(path, real: real, places: places, saved: saved, reach: { reach[$0] }, holdsProject: { _ in false })
        }
        #expect(why("D:\\Link", real: "D:\\Junk\\Old", saved: ["D:\\Junk"]) == .alreadyOffered && why("D:\\Link", real: "D:\\Junk", saved: ["D:\\Junk"]) == .alreadyOffered)
        #expect(why("D:\\Junk", real: "D:\\Junk", saved: ["D:\\Link"], reach: ["D:\\Link": "D:\\Junk"]) == .alreadyOffered, "the other way round")
        #expect(why("D:\\Other", real: "D:\\Other", saved: ["D:\\Link"], reach: ["D:\\Link": "D:\\Junk"]) == nil && why("D:\\Junk", real: "D:\\Junk", saved: ["d:\\junk"]) == .alreadyAdded)
    }
}
