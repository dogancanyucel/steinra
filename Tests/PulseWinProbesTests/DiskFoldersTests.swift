import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Clean up disk on Windows (T51), on a made-up home in a throwaway folder: the walk's sizes and ages, Temp's week,
/// the kept Claude folder, a junction never followed, and a path out of the caches refused before anything moves.
/// Nothing here reaches the Recycle Bin.
@Suite struct DiskFoldersTests {
    let base: String
    let places: DiskFolders.Places
    let fm = FileManager.default
    let now = Date()

    init() throws {
        base = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-disk-" + UUID().uuidString
        let b = base.hasSuffix("\\") ? String(base.dropLast()) : base
        places = DiskFolders.Places(local: b + "\\Local", home: b + "\\Home")
    }

    func file(_ path: String, bytes: Int, daysOld: Double? = nil) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // Written in place, not through `createFile`: Windows' Foundation writes that one to a `.dat.nosync` file and
        // renames it, and under the full suite's parallel load the rename failed without an error (2026-11-22).
        try Data(count: bytes).write(to: URL(fileURLWithPath: path))
        if let daysOld { try age(path, daysOld) }
    }

    func age(_ path: String, _ days: Double) throws {
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: path)
    }

    func clean() { try? fm.removeItem(atPath: (places.local as NSString).deletingLastPathComponent) }

    func group(_ c: WinDiskCategory, _ groups: [WinDiskGroup]) -> WinDiskGroup? { groups.first { $0.category == c } }

    @Test func tempOffersOnlyEntriesUntouchedForAWeekAndNeverClaude() throws {
        defer { clean() }
        let temp = places.local + "\\Temp"
        try file(temp + "\\installer\\big.msi", bytes: 3000, daysOld: 10)
        try age(temp + "\\installer", 10)
        try file(temp + "\\fresh\\log.txt", bytes: 500, daysOld: 0)
        try file(temp + "\\claude\\scratch.txt", bytes: 700, daysOld: 30)
        try age(temp + "\\claude", 30)
        try file(temp + "\\old.tmp", bytes: 40, daysOld: 9)
        // A young file inside an old folder keeps the whole folder.
        try file(temp + "\\mixed\\old.bin", bytes: 10, daysOld: 20)
        try file(temp + "\\mixed\\new.bin", bytes: 10, daysOld: 1)
        try age(temp + "\\mixed", 20)

        let t = try #require(group(.temp, DiskFolders.scan(places, running: [], now: now)))
        #expect(t.items.count == 1)
        let row = try #require(t.items.first)
        #expect(row.paths == [temp + "\\installer", temp + "\\old.tmp"])
        #expect(row.bytes == 3040)
        // T103 (the Mac's T73): ticks follow "not in use"; the newest offered entry changed 9 days ago, under the owner's
        // 14-day band, so the row is offered but in use and unticked.
        #expect(row.use.state == .inUse)
        #expect(!row.ticked)
        #expect(row.label == .plain("%LOCALAPPDATA%\\Temp"))
    }

    @Test func aTempWithOnlyYoungEntriesSaysSoAndAMissingCacheSaysNothingCached() throws {
        defer { clean() }
        try file(places.local + "\\Temp\\now.txt", bytes: 5, daysOld: 0)
        let groups = DiskFolders.scan(places, running: [], now: now)
        #expect(group(.temp, groups)?.note == .nothingOldEnough)
        #expect(group(.pip, groups)?.note == .nothingCached)
        #expect(group(.pip, groups)?.bytes == 0)
    }

    @Test func aCacheIsOneRowOfItsChildrenUntickedWhileItsProgramRuns() throws {
        defer { clean() }
        try file(places.local + "\\Steam\\htmlcache\\Cache\\a", bytes: 100)
        try file(places.local + "\\Steam\\htmlcache\\b", bytes: 20)
        let groups = DiskFolders.scan(places, running: ["steam"], now: now)
        let steam = try #require(group(.steamWebCache, groups))
        #expect(steam.items.count == 1)
        #expect(steam.items[0].paths == [places.local + "\\Steam\\htmlcache\\b", places.local + "\\Steam\\htmlcache\\Cache"])
        #expect(steam.bytes == 120)
        #expect(!steam.items[0].ticked)
        #expect(steam.note == .programOpen("steam"))
    }

    @Test func aJunctionIsNeverFollowedAndItsTargetIsRefusedBeforeAnythingMoves() throws {
        defer { clean() }
        let outside = places.home + "\\Documents"
        try file(outside + "\\precious.docx", bytes: 9000)
        let cache = places.local + "\\npm-cache\\_cacache"
        try fm.createDirectory(atPath: cache, withIntermediateDirectories: true)
        let link = cache + "\\link"
        let mklink = Process()
        mklink.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        mklink.arguments = ["/c", "mklink", "/J", link, outside]
        mklink.standardOutput = FileHandle.nullDevice
        try mklink.run(); mklink.waitUntilExit()
        try #require(mklink.terminationStatus == 0, "mklink /J made no junction")

        let npm = try #require(group(.npm, DiskFolders.scan(places, running: [], now: now)))
        #expect(npm.bytes == 0, "the walk counted the junction's target")
        #expect(DiskFolders.finalPath(link)?.lowercased() == DiskFolders.finalPath(outside)?.lowercased())

        let failures = DiskFolders.moveToRecycleBin(npm.items, places, now: now)
        #expect(failures.count == 1)
        #expect(failures.first?.problems == [.outsideTheSafeFolders(link)])
        #expect(fm.fileExists(atPath: outside + "\\precious.docx"))
        #expect(fm.fileExists(atPath: link))
    }

    func junction(_ link: String, to target: String) throws {
        let mklink = Process()
        mklink.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        mklink.arguments = ["/c", "mklink", "/J", link, target]
        mklink.standardOutput = FileHandle.nullDevice
        try mklink.run(); mklink.waitUntilExit()
        try #require(mklink.terminationStatus == 0, "mklink /J made no junction")
    }

    /// uv hard-links its cache into each project's environment: the row said 189 MB where removing it frees 59 MB
    /// (laptop, 2026-12-22; T202, G2-6). A file with a name outside the cache frees nothing; one named twice inside, once.
    @Test func aCacheLinkedIntoProjectsCountsOnlyWhatItFrees() throws {
        defer { clean() }
        let cache = places.local + "\\uv\\cache", project = places.home + "\\project"
        try file(cache + "\\archive\\own.bin", bytes: 1000)
        try file(cache + "\\archive\\used.bin", bytes: 4000)
        try file(cache + "\\archive\\twice.bin", bytes: 500)
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: cache + "\\wheels", withIntermediateDirectories: true)
        func link(_ new: String, _ old: String) -> Bool { withWide(new) { n in withWide(old) { CreateHardLinkW(n, $0, nil) } } }
        #expect(link(project + "\\used.bin", cache + "\\archive\\used.bin"))
        #expect(link(cache + "\\wheels\\twice.bin", cache + "\\archive\\twice.bin"))
        #expect(try #require(group(.uv, DiskFolders.scan(places, running: [], now: now))).bytes == 1500)
    }

    /// A cache moved to another drive through a junction: the guard moves nothing out of it, so a scan never ticks it
    /// (T202, G2-10). The same cache in its own place is ticked.
    @Test func aCacheMovedThroughAJunctionIsNotTicked() throws {
        defer { clean() }
        try file(places.local + "\\pip\\Cache\\http\\a.bin", bytes: 1000, daysOld: 90)
        for p in ["\\http", ""] { try age(places.local + "\\pip\\Cache" + p, 90) }
        let own = try #require(group(.pip, DiskFolders.scan(places, running: [], now: now))?.items.first)
        #expect(own.ticked, "the setup: this cache is ticked where it lies")
        let moved = places.home + "\\Moved"
        try fm.createDirectory(atPath: places.home, withIntermediateDirectories: true)
        try fm.moveItem(atPath: places.local + "\\pip\\Cache", toPath: moved)
        try junction(places.local + "\\pip\\Cache", to: moved)
        let row = try #require(group(.pip, DiskFolders.scan(places, running: [], now: now))?.items.first)
        #expect(row.bytes == 1000 && !row.ticked)
        #expect(DiskFolders.moveToRecycleBin([row], places, now: now).first?.key == row.tickKey)
        #expect(fm.fileExists(atPath: moved + "\\http\\a.bin"))
    }

    /// A junction back to its own folder made the walk go round for as long as Windows let it (T202, G2-5).
    @Test func aModelFoldersFilesAreListedOnceAroundAJunction() throws {
        defer { clean() }
        let models = places.home + "\\models"
        try file(models + "\\sub\\w.gguf", bytes: 10)
        try junction(models + "\\sub\\back", to: models)
        #expect(DiskFolders.children(of: models + "\\sub")?.map(\.isLink) == [true, false])
        #expect(AIModelFolders.below(models).files == [models + "\\sub\\w.gguf"])
    }

    /// Windows not saying who has a large file open is no "nobody" (T202, G2-12).
    @Test func anUnknownHolderKeepsALargeFile() {
        #expect(LargeFiles.hold(open: nil)?.openUnread == true)
        #expect(LargeFiles.hold(open: ["Blender"])?.openIn == ["Blender"])
        #expect(LargeFiles.hold(open: []) == nil)
    }

    @Test func aTempEntryChangedSinceTheScanIsRefused() throws {
        defer { clean() }
        let path = places.local + "\\Temp\\setup.log"
        try file(path, bytes: 10, daysOld: 0)
        let item = WinDiskItem(category: .temp, label: "Temp", paths: [path], bytes: 10, ticked: true)
        let failures = DiskFolders.moveToRecycleBin([item], places, now: now)
        #expect(failures.first?.problems == [.touchedSinceTheScan(path)])
        #expect(fm.fileExists(atPath: path))
    }

    /// T113: an entry that went between the scan and the click (an installer cleaned its own Temp folder, a video was
    /// deleted) is no failure: what the owner wanted gone is gone. Before, Windows could not open it to read its final
    /// path, and the result line said it was "outside the folders Steinra may clean".
    @Test func anEntryGoneSinceTheScanIsNoFailure() throws {
        defer { clean() }
        let temp = places.local + "\\Temp"
        try file(temp + "\\kept.tmp", bytes: 10, daysOld: 0)
        let item = WinDiskItem(category: .temp, label: "Temp", paths: [temp + "\\gone-installer"], bytes: 10, ticked: true)
        #expect(DiskFolders.moveToRecycleBin([item], places, now: now) == [DiskFailure(label: "Temp", problems: [], key: item.tickKey, freed: 0)], "none of its size either (T223)")
        let p = WinPlaces(home: places.home, roaming: places.home + "\\AppData\\Roaming", local: places.local,
                          programData: places.home + "\\ProgramData", programFiles: places.home + "\\PF",
                          programFilesX86: places.home + "\\PF86", windows: places.home + "\\Windows", startMenus: [],
                          ownFolder: places.local + "\\Programs\\Steinra")
        let video = WinLargeFile(path: places.home + "\\Videos\\gone.mkv", bytes: 900_000_000, touched: now)
        let gone = LargeFiles.moveToRecycleBin([video], depth: .deep, places: p, now: now)
        #expect(gone.map(\.problems) == [[]] && gone.first?.freed == 0)
    }

    @Test func aFileTimeReadsAsItsDate() {
        // 2026-01-01 00:00:00 UTC = 134,116,992,000,000,000 ticks of 100 ns since 1601.
        let ticks: UInt64 = 134_116_992_000_000_000
        let t = FILETIME(dwLowDateTime: DWORD(ticks & 0xFFFF_FFFF), dwHighDateTime: DWORD(ticks >> 32))
        #expect(DiskFolders.date(t) == Date(timeIntervalSince1970: 1_767_225_600))
        #expect(DiskFolders.date(FILETIME()) == nil)
    }

    @Test func aRootUnderAPlaceIsShownByItsVariable() {
        let p = DiskFolders.Places(local: "C:\\Users\\me\\AppData\\Local", home: "C:\\Users\\me")
        #expect(DiskFolders.shown("c:\\users\\me\\appdata\\local\\pip\\Cache", p) == "%LOCALAPPDATA%\\pip\\Cache")
        #expect(DiskFolders.shown("C:\\Users\\me\\.cache\\huggingface\\hub", p) == "%USERPROFILE%\\.cache\\huggingface\\hub")
        #expect(DiskFolders.shown("D:\\x", p) == "D:\\x")
    }
}
