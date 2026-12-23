import Foundation
import Testing
@testable import PulseCore

/// Clean up disk on Windows (T51): only the known cache roots' children, never Temp's live entries or the Claude
/// scratchpads, never through a junction, and a total that is unknown when a folder could not be read.
@Suite struct WinDiskTests {
    let local = "C:\\Users\\me\\AppData\\Local"
    let home = "C:\\Users\\me"
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func removable(_ path: String, resolved: String? = nil) -> Bool {
        WinDiskRules.isRemovable(path, resolved: resolved ?? path, local: local, home: home)
    }

    @Test func aChildOfEachRootIsRemovable() {
        for root in WinDiskRules.roots(local: local, home: home) {
            #expect(removable(root.path + "\\entry"), "\(root.category)")
            #expect(removable(root.path + "\\a\\b.bin"), "\(root.category)")
        }
    }

    @Test func aRootItselfIsNeverRemovable() {
        for root in WinDiskRules.roots(local: local, home: home) {
            #expect(!removable(root.path), "\(root.category)")
        }
    }

    @Test func pathsThatWindowsWouldTurnIntoTheRootAreRefused() {
        let temp = local + "\\Temp"
        for path in [temp + "\\", temp + "\\\\", temp + "\\.", temp + "\\..\\Documents", temp + "\\x\\..\\..\\Desktop",
                     temp + ".", temp + " ", temp + "\\x.", temp + "\\x ", temp + "/x", "\\\\?\\" + temp + "\\x",
                     temp + "\\x:stream", temp + "\\*", "Temp\\x", ""] {
            #expect(!removable(path), "\(path)")
        }
    }

    @Test func aFolderThatOnlyStartsLikeARootIsOutside() {
        #expect(!removable(local + "\\Temp2\\x"))
        #expect(!removable(local + "\\pip\\Cache-old\\x"))
        #expect(!removable(home + "\\Documents\\x"))
    }

    @Test func windowsComparesPathsWithoutCase() {
        #expect(removable("c:\\users\\ME\\appdata\\local\\TEMP\\x"))
    }

    @Test func aJunctionLeadingOutOfTheCacheIsRefused() {
        #expect(!removable(local + "\\npm-cache\\_cacache\\link", resolved: home + "\\Documents"))
        #expect(!removable(local + "\\npm-cache\\_cacache\\link", resolved: local + "\\npm-cache\\_cacache"))
        // Into another cache root is still outside this one.
        #expect(!removable(local + "\\npm-cache\\_cacache\\link", resolved: local + "\\pip\\Cache\\x"))
        #expect(removable(local + "\\npm-cache\\_cacache\\a", resolved: local + "\\npm-cache\\_cacache\\b"))
    }

    @Test func theClaudeScratchpadsInTempAreNeverRemovable() {
        #expect(!removable(local + "\\Temp\\claude"))
        #expect(!removable(local + "\\Temp\\Claude\\session\\scratchpad\\x.txt"))
        #expect(!removable(local + "\\Temp\\elsewhere", resolved: local + "\\Temp\\claude\\x"))
        #expect(removable(local + "\\Temp\\claude-old"))
    }

    @Test func aTempEntryIsOfferedOnlyAfterAWeekUntouched() {
        let day: TimeInterval = 86_400
        #expect(WinDiskRules.tempOffered(name: "ak0hvjay", newestChange: now.addingTimeInterval(-8 * day), now: now))
        #expect(WinDiskRules.tempOffered(name: "x", newestChange: now.addingTimeInterval(-7 * day), now: now))
        #expect(!WinDiskRules.tempOffered(name: "x", newestChange: now.addingTimeInterval(-6.9 * day), now: now))
        #expect(!WinDiskRules.tempOffered(name: "x", newestChange: nil, now: now), "an unreadable age is not old")
        #expect(!WinDiskRules.tempOffered(name: "CLAUDE", newestChange: now.addingTimeInterval(-90 * day), now: now))
    }

    /// T103 (the Mac's T73): ticks follow "not in use" - a cache whose program runs, or written within 14 days, is not
    /// ticked; shaders and the Recycle Bin never are, whatever their use.
    @Test func aCacheInUseIsNotTickedByDefault() {
        let now = Date(timeIntervalSince1970: 2_000_000_000), day = 86_400.0
        func use(_ c: WinDiskCategory, daysAgo: Double?, running: Set<String> = []) -> DiskUse {
            DiskUse(WinDiskRules.useFact(c, newest: daysAgo.map { now.addingTimeInterval(-$0 * day) }, running: running), now: now)
        }
        #expect(WinDiskRules.ticked(.steamWebCache, use: use(.steamWebCache, daysAgo: 40)))
        #expect(!WinDiskRules.ticked(.steamWebCache, use: use(.steamWebCache, daysAgo: 40, running: ["steam"])))
        #expect(WinDiskRules.ticked(.npm, use: use(.npm, daysAgo: 14, running: ["steam"])))
        #expect(!WinDiskRules.ticked(.npm, use: use(.npm, daysAgo: 13)), "written 13 days ago: in use")
        #expect(!WinDiskRules.ticked(.npm, use: use(.npm, daysAgo: nil)), "an unread age is unknown, never not used")
        #expect(!WinDiskRules.ticked(.nvidiaShaders, use: use(.nvidiaShaders, daysAgo: 200)), "a shader rebuild makes games stutter")
        #expect(!WinDiskRules.ticked(.recycleBin, use: use(.recycleBin, daysAgo: nil)))
    }

    /// Each row's fact: the running program, the newest change, the Recycle Bin's rows already deleted; a large file
    /// open in a program is in use, else its last open dates it.
    @Test func eachRowCarriesOneFactAndItsState() {
        let now = Date(timeIntervalSince1970: 2_000_000_000), old = now.addingTimeInterval(-95 * 86_400)
        #expect(WinDiskRules.useFact(.unrealDDC, newest: old, running: ["unrealeditor"]) == .running("unrealeditor"))
        #expect(DiskUse(WinDiskRules.useFact(.pip, newest: old, running: []), now: now).state == .notUsed(days: 95))
        #expect(DiskUse(WinDiskRules.useFact(.recycleBin, newest: nil, running: []), now: now).state == .leftover)
        var file = WinLargeFile(path: #"C:\Users\x\Videos\a.mkv"#, bytes: 1, touched: old)
        #expect(WinLargeFiles.useFact(file) == .opened(old))
        file.openIn = ["VLC media player"]
        #expect(WinLargeFiles.useFact(file) == .running("VLC media player"))
    }

    /// Rows sort longest unused first, unknown before in use, and the split adds each side's sizes.
    @Test func rowsSortLongestUnusedFirstAndTheSplitAddsEachSide() {
        let now = Date(timeIntervalSince1970: 2_000_000_000), day = 86_400.0
        func row(_ path: String, _ fact: DiskUseFact?, _ bytes: UInt64?) -> WinDiskItem {
            WinDiskItem(category: .nvidiaShaders, label: .plain(path), paths: [path], bytes: bytes, ticked: false, use: DiskUse(fact, now: now))
        }
        let inUse = row("a", .used(now.addingTimeInterval(-2 * day)), 10), unknown = row("b", nil, nil)
        let old = row("c", .used(now.addingTimeInterval(-40 * day)), 5), older = row("d", .used(now.addingTimeInterval(-130 * day)), 1)
        #expect(WinDiskRules.ordered([inUse, unknown, old, older]).map(\.paths) == [["d"], ["c"], ["b"], ["a"]])
        let split = WinDiskRules.split([inUse, unknown, old, older])
        #expect(split[.notInUse] == [5, 1] || split[.notInUse] == [1, 5])
        #expect(split[.inUse] == [10])
        #expect(split[.unknown] == [nil])
    }

    /// T177 (the Mac's T136): a ticked row whose program runs or that was used days ago is asked about a second time;
    /// one unused for weeks, one of unknown use and the Recycle Bin (already deleted) are not.
    @Test func rowsInUseAreTheOnesAskedAboutAgain() {
        let day = 86_400.0
        func row(_ name: String, _ c: WinDiskCategory, _ fact: DiskUseFact?) -> WinDiskItem {
            WinDiskItem(category: c, label: .plain(name), paths: [name], bytes: 1, ticked: true, use: DiskUse(fact, now: now))
        }
        let steam = row("steam", .steamWebCache, .running("steam")), recent = row("pip", .pip, .used(now.addingTimeInterval(-2 * day)))
        let old = row("npm", .npm, .used(now.addingTimeInterval(-40 * day))), unknown = row("temp", .temp, nil)
        let bin = row("bin", .recycleBin, WinDiskRules.useFact(.recycleBin, newest: nil, running: []))
        #expect(WinDiskRules.inUse([old, steam, unknown, recent, bin]).map(\.paths) == [["steam"], ["pip"]])
        #expect(WinDiskRules.inUse([old, unknown, bin]).isEmpty, "nothing in use: one question, as before")
    }

    @Test func onlyWhatToKnowBeforeTickingIsAWarning() {
        #expect(WinDiskNote.programOpen("steam").isWarning)
        #expect(WinDiskNote.folderUnread.isWarning && WinDiskNote.recycleBinUnread.isWarning)
        #expect(!WinDiskNote.nothingCached.isWarning && !WinDiskNote.nothingOldEnough.isWarning && !WinDiskNote.recycleBinEmpty.isWarning)
    }

    /// T113: a large file the owner ticked, found open in a running program by the next scan, keeps its tick key (the
    /// page remembers ticks by row) but is no longer selected: its row shows a lock, so the Selected tile and the
    /// confirmation must not count it. Before, the tick stayed in the selection, unseen.
    @Test func aTickedFileFoundOpenLaterIsNotSelected() {
        let video = WinLargeFile(path: "C:\\Users\\me\\Videos\\a.mkv", bytes: 900_000_000, touched: now)
        let quiet = WinLargeFiles.group([video], depth: .deep, unread: false, now: now).items[0]
        var open = video
        open.openIn = ["vlc.exe"]
        let held = WinLargeFiles.group([open], depth: .deep, unread: false, now: now).items[0]
        let cache = WinDiskItem(category: .pip, label: "%LOCALAPPDATA%\\pip\\Cache", paths: [local + "\\pip\\Cache\\x"],
                                bytes: 1, ticked: true)
        let bin = WinDiskItem(category: .recycleBin, label: .trashEntries(3), paths: [], bytes: 5, ticked: false)
        #expect(quiet.tickKey == held.tickKey, "the same file is the same row before and after")
        let ticks: Set<String> = [quiet.tickKey, cache.tickKey, bin.tickKey]
        #expect(WinDiskRules.selected([quiet, cache, bin], ticked: ticks).map(\.tickKey) == [quiet.tickKey, cache.tickKey, bin.tickKey])
        #expect(WinDiskRules.selected([held, cache, bin], ticked: ticks).map(\.tickKey) == [cache.tickKey, bin.tickKey])
        #expect(!held.canTick && quiet.canTick && cache.canTick)
        #expect(bin.tickKey == "recycleBin:bin" && cache.tickKey == "pip:%LOCALAPPDATA%\\pip\\Cache")
    }

    /// The Recycle Bin and, since T179, Android emulators are deleted for good; neither is a cache root, so neither
    /// can reach the mover's path guard.
    @Test func onlyTheRecycleBinAndEmulatorsArePermanentAndNeitherIsACacheRoot() {
        #expect(WinDiskCategory.allCases.filter(\.permanent) == [.androidEmulators, .recycleBin])
        #expect(WinDiskRules.roots(local: local, home: home).allSatisfy { !$0.category.permanent })
    }

    @Test func anUnreadFolderHasNoTotal() {
        let item = WinDiskItem(category: .npm, label: "x", paths: ["p"], bytes: 5, ticked: true)
        #expect(WinDiskGroup(category: .npm, items: [item, item]).bytes == 10)
        #expect(WinDiskGroup(category: .npm, items: [item], note: .folderUnread).bytes == nil)
        #expect(WinDiskGroup(category: .recycleBin, items: [], note: .recycleBinUnread).bytes == nil)
        #expect(WinDiskGroup(category: .npm, items: [], note: .nothingCached).bytes == 0)
        let unknown = WinDiskItem(category: .npm, label: "y", paths: ["q"], bytes: nil, ticked: false)
        #expect(WinDiskGroup(category: .npm, items: [item, unknown]).bytes == nil)
    }

    /// The weekly report's record of a Windows scan: sizes per category it could read, and only what is ticked among
    /// the rows ticked by default - a ticked Recycle Bin or a ticked model cache is no cache the idea can promise.
    @Test func aScanIsRecordedForTheWeeklyReport() {
        let npm = WinDiskItem(category: .npm, label: "npm", paths: ["a"], bytes: 3_000, ticked: true)
        let temp = WinDiskItem(category: .temp, label: "t", paths: ["b"], bytes: 500, ticked: true)
        let model = WinDiskItem(category: .huggingFace, label: "m", paths: ["c"], bytes: 9_000, ticked: false)
        let bin = WinDiskItem(category: .recycleBin, label: .trashEntries(4), paths: [], bytes: 7_000, ticked: false)
        let groups = [WinDiskGroup(category: .npm, items: [npm]), WinDiskGroup(category: .temp, items: [temp]),
                      WinDiskGroup(category: .huggingFace, items: [model]), WinDiskGroup(category: .recycleBin, items: [bin]),
                      WinDiskGroup(category: .pip, items: [], note: .folderUnread)]
        // The owner unticked Temp and ticked the model and the bin.
        let ticked: Set<String> = ["a", "c", ""]
        let r = DiskScanRecord(windows: groups, isTicked: { ticked.contains($0.paths.first ?? "") }, at: 42)
        #expect(r.t == 42)
        #expect(r.bytes == ["npm": 3_000, "temp": 500, "huggingFace": 9_000, "recycleBin": 7_000])
        #expect(r.bytes["pip"] == nil)   // unread is absent, never 0
        #expect(r.tickedBytes == 3_000)
    }
}

/// T202 (G2-4): an emptied Your folders row kept its tick across scans, so a later clean-up of another row took the
/// folder's new contents too. A clean-up uses up the ticks of the rows that went; a row that failed keeps its tick.
@Suite struct TicksAfterCleanUpTests {
    @Test func aRowThatWentIsNoLongerTicked() {
        let downloads = WinDiskItem(category: .ownFolders, label: .plain("Downloads"), paths: ["C:/x/a"], bytes: 10, ticked: false)
        let pip = WinDiskItem(category: .temp, label: .plain("pip"), paths: ["C:/x/p"], bytes: 10, ticked: true)
        let ticked: Set<String> = [downloads.tickKey, pip.tickKey, "other:kept"]
        #expect(WinDiskRules.ticksAfterCleanUp(ticked, cleaned: [downloads, pip], failed: []) == ["other:kept"])
        #expect(WinDiskRules.ticksAfterCleanUp(ticked, cleaned: [downloads, pip], failed: [pip.tickKey]) == [pip.tickKey, "other:kept"],
                "a row that failed stays ticked, to be tried again")
    }

    /// Two emulators may carry one name: ticking one ticked, and deleted, both; one that failed held the other's tick
    /// and its bytes out of the result (T202, G2-11).
    @Test func twoRowsOfOneNameAreTwoRows() {
        for category in [WinDiskCategory.androidEmulators, .androidImages, .unrealEngines, .aiModels] {
            let one = WinDiskItem(category: category, label: .plain("Pixel 9"), paths: ["C:/avd/a"], bytes: 10, ticked: false)
            let other = WinDiskItem(category: category, label: .plain("Pixel 9"), paths: ["C:/avd/b"], bytes: 20, ticked: false)
            #expect(one.tickKey != other.tickKey, "\(category)")
            #expect(WinDiskRules.ticksAfterCleanUp([one.tickKey, other.tickKey], cleaned: [one, other], failed: [one.tickKey]) == [one.tickKey])
        }
        // A cache's row keeps its name while its entries come and go.
        let before = WinDiskItem(category: .pip, label: .plain("pip"), paths: ["C:/c/a"], bytes: 1, ticked: true)
        let after = WinDiskItem(category: .pip, label: .plain("pip"), paths: ["C:/c/b"], bytes: 1, ticked: true)
        #expect(before.tickKey == after.tickKey)
    }

    @Test func onlyCachesLinkedIntoProjectsCountTheirLinks() {
        #expect(WinDiskRules.hardLinks(.uv, root: "C:\\L\\uv\\cache"))
        #expect(WinDiskRules.hardLinks(.devCaches, root: "C:\\L\\pnpm\\store"))
        #expect(!WinDiskRules.hardLinks(.devCaches, root: "C:\\H\\.gradle\\caches") && !WinDiskRules.hardLinks(.pip, root: "C:\\L\\pip\\Cache"))
    }
}
