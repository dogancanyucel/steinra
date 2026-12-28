import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T251, what the Mac found in its own Clean up disk after T223 and T242, looked for here: a place known by one of its names only, an emulator read otherwise than the
/// emulator reads it, an old Ollama store, and what was asked before a long walk and used after it. On a made-up home in a throwaway folder.
@Suite struct CleanUpPlacesTests {
    let base: String, id: String
    let places: DiskFolders.Places
    let fm = FileManager.default, now = Date()

    init() {
        id = "steinra-places-" + UUID().uuidString
        base = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + id
        places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home", programData: base + "\\ProgramData")
    }

    var avds: String { places.home + "\\.android\\avd" }
    var winPlaces: WinPlaces {
        WinPlaces(home: places.home, roaming: places.home + "\\AppData\\Roaming", local: places.local, programData: base + "\\ProgramData", programFiles: base + "\\PF",
                  programFilesX86: base + "\\PF86", windows: base + "\\Windows", startMenus: [], ownFolder: places.local + "\\Programs\\Steinra")
    }

    func clean() { try? fm.removeItem(atPath: base); TestRecycleBin.purge(containing: id) }
    func file(_ path: String, bytes: Int = 10, text: String? = nil) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (text.map { Data($0.utf8) } ?? Data(count: bytes)).write(to: URL(fileURLWithPath: path))
    }
    /// A file of the size the large files start at.
    func big(_ path: String) throws {
        try file(path, bytes: 0)
        let handle = try #require(FileHandle(forWritingAtPath: path))
        try handle.truncate(atOffset: OldFiles.minimumBytes)
        try handle.close()
    }
    func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: RunningPrograms.windowsFolder() + "\\System32\\" + tool)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        return p.terminationStatus
    }
    func junction(_ link: String, to target: String) throws {
        try fm.createDirectory(atPath: (link as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try #require(try run("cmd.exe", ["/c", "mklink", "/J", link, target]) == 0, "mklink /J made no junction")
    }
    func rows(_ c: WinDiskCategory) throws -> [WinDiskItem] {
        try #require(DiskFolders.scan(places, running: [], programPaths: [], now: now, categories: [c], emulators: { [] }).first).items
    }
    func program(_ name: String) -> WinProgram { WinProgram(name: name, path: "C:\\x\\" + name, pids: [1], bytes: 0, hasWindow: false, isForeground: false) }

    // MARK: Gradle's temporary folder

    /// T308 (the Mac's T300): 5,625 files in 13 days here, half a million in four months on the Mac, on no row of the page.
    @Test func whatGradleLeavesIsOneRowAndGoesAsOneFolder() throws {
        defer { clean() }
        let root = places.home + "\\.gradle\\.tmp", later = now.addingTimeInterval(40 * 86_400)
        func row(_ runs: Bool?, at: Date? = nil) -> WinDiskItem? { DiskFolders.gradleTemp(places, now: at ?? now) { runs } }
        for n in 0..<3 { try file(root + "\\gradle-worker-classpath\(n)txt", bytes: 2_000_000) }
        #expect(row(false) == nil, "6 MB are no row")
        for n in 3..<6 { try file(root + "\\gradle-worker-classpath\(n)txt", bytes: 2_000_000) }
        let fresh = try #require(row(false))
        #expect(fresh.paths == [root] && fresh.bytes == 12_000_000 && !fresh.ticked && fresh.label == .plain("Gradle · %USERPROFILE%\\.gradle\\.tmp"))
        #expect(DiskFolders.scan(places, running: [], programPaths: [], now: now, categories: [.devCaches], gradleRuns: { false }).first?.items.map(\.paths) == [[root]])
        let old = try #require(row(false, at: later)), works = try #require(row(true, at: later))
        #expect(old.ticked && row(nil, at: later)?.ticked == false, "nobody can say whether it works")
        #expect(!works.ticked && works.use.fact == .running("Gradle"))
        func move(_ item: WinDiskItem, _ runs: Bool?) -> [DiskFailure] { DiskFolders.moveToRecycleBin([item], places, now: later, gradleRuns: { runs }) }
        #expect(move(old, true).first?.problems == [.refused(.appRunning("Gradle"))] && move(old, nil).first?.problems == [.refused(.processesUnread)])
        #expect(move(works, true).first?.problems == [.refused(.appRunning("Gradle"))], "his yes to a row in use does not take it from a build that works")
        try #require(fm.fileExists(atPath: root))
        #expect(move(old, false).isEmpty && !fm.fileExists(atPath: root))
        #expect(TestRecycleBin.items().map(\.original).filter { $0.lowercased().contains(id.lowercased()) } == [root], "one entry of the Recycle Bin, not six")
        // A junction in its place leads to something of his.
        try file(places.home + "\\Mine\\big.bin", bytes: 12_000_000)
        try junction(root, to: places.home + "\\Mine")
        #expect(row(false) == nil && move(old, false).first?.problems == [.outsideTheSafeFolders(root)] && fm.fileExists(atPath: places.home + "\\Mine\\big.bin"))
        #expect(DiskFolders.offeredElsewhere(places).contains(root), "no folder of his, and no large file, lies in it")
        // Gradle's whole folder kept elsewhere through a junction: told with its size as every cache is, never ticked, and nothing is moved out of there.
        var moved = places
        moved.home = base + "\\Moved"
        try file(base + "\\Elsewhere\\.tmp\\a.bin", bytes: 12_000_000)
        try junction(moved.home + "\\.gradle", to: base + "\\Elsewhere")
        let there = try #require(DiskFolders.gradleTemp(moved, now: later) { false })
        #expect(there.bytes == 12_000_000 && there.use.state == old.use.state && !there.ticked)
        #expect(DiskFolders.moveToRecycleBin([there], moved, now: later, gradleRuns: { false }).first?.problems == [.outsideTheSafeFolders(there.paths[0])])
    }

    /// A `java` that Windows does not let be looked into (one run as administrator) may be Gradle's daemon: taken for none, its folder went from under a build.
    @Test func aJavaNobodyCanLookIntoMayBeGradles() {
        let daemon = ["java", "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "9.4.1"], other = ["java", "-jar", "minecraft.jar"]
        #expect(DiskFolders.gradleRuns(javas: []) == false && DiskFolders.gradleRuns(javas: [other]) == false)
        #expect(DiskFolders.gradleRuns(javas: [other, nil]) == nil && DiskFolders.gradleRuns(javas: [nil, daemon]) == true)
        #expect(DiskFolders.gradleRuns(javas: [["java", "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"]]) == false)
    }

    // MARK: what killed emulators leave

    /// T359 (the Mac's T339): 66 files, 22 GB in two days on the Mac. One that a running emulator holds is its disk.
    @Test func whatAKilledEmulatorLeavesIsOneRowWithoutTheFilesOfARunningOne() throws {
        defer { clean() }
        let root = places.local + "\\Temp\\AndroidEmulator", left = root + "\\TMP1.tmp", mine = root + "\\TMP2.tmp", later = now.addingTimeInterval(40 * 86_400)
        #expect(DiskFolders.emulatorTemp(places, now: now) == nil, "no such folder")
        try file(left, bytes: 9_000_000)
        #expect(DiskFolders.emulatorTemp(places, now: now) == nil, "too little for a row")
        for f in [left, mine, root + "\\emu-crash.db\\a"] { try file(f, bytes: 11_000_000) }
        // As an emulator holds its disk: others may read it.
        let handle = mine.withCString(encodedAs: UTF16.self) { CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
        try #require(handle != INVALID_HANDLE_VALUE)
        #expect(DiskFolders.isOpen(mine) && !DiskFolders.isOpen(left) && DiskFolders.isOpen(root + "\\none"), "of one that is not there nobody says it is free")
        let row = try #require(DiskFolders.emulatorTemp(places, now: now))
        #expect(row.paths == [left] && row.bytes == 11_000_000 && !row.ticked && row.label == .plain("Android Emulator · %LOCALAPPDATA%\\Temp\\AndroidEmulator"))
        #expect(try rows(.devCaches).map(\.paths) == [[left]] && rows(.temp).allSatisfy { !$0.paths.contains(root) })
        let old = try #require(DiskFolders.emulatorTemp(places, now: later))
        #expect(old.ticked)
        // One that is opened after the scan stops itself alone.
        let both = WinDiskItem(category: .devCaches, label: old.label, paths: [left, mine], bytes: 22_000_000, ticked: true, use: old.use)
        #expect(DiskFolders.moveToRecycleBin([both], places, now: later).first?.partly == true && !fm.fileExists(atPath: left) && fm.fileExists(atPath: mine))
        CloseHandle(handle)
        #expect(DiskFolders.emulatorTemp(places, now: later)?.paths == [mine])
        #expect(TestRecycleBin.items().map(\.original).filter { $0.lowercased().contains(id.lowercased()) } == [left])
        // The place itself a junction: it leads to something of his.
        try fm.removeItem(atPath: root)
        try file(places.home + "\\Mine\\TMP3.tmp", bytes: 12_000_000)
        try junction(root, to: places.home + "\\Mine")
        #expect(DiskFolders.emulatorTemp(places, now: later) == nil)
        let through = WinDiskItem(category: .devCaches, label: old.label, paths: [root + "\\TMP3.tmp"], bytes: 12_000_000, ticked: true, use: old.use)
        #expect(DiskFolders.moveToRecycleBin([through], places, now: later).first?.problems == [.outsideTheSafeFolders(root + "\\TMP3.tmp")] && fm.fileExists(atPath: places.home + "\\Mine\\TMP3.tmp"))
    }

    // MARK: an emulator's folder

    /// His user folder was renamed: `path=` leads nowhere, and the emulator starts from `path.rel=`. Read by the whole path alone it went for good without its `.ini`,
    /// and what image it runs was not known.
    @Test func anEmulatorIsFoundBesideAndroidWhenItsWholePathIsDead() throws {
        defer { clean() }
        let folder = avds + "\\Pixel_9.avd", ini = avds + "\\Pixel_9.ini", image = places.local + "\\Android\\Sdk\\system-images\\android-34\\google_apis\\x86_64"
        try file(image + "\\system.img", bytes: 900)
        try file(folder + "\\config.ini", text: "image.sysdir.1=system-images\\android-34\\google_apis\\x86_64\\\n")
        try file(ini, text: "path=" + base + "\\OldHome\\.android\\avd\\Pixel_9.avd\npath.rel=avd/Pixel_9.avd\n")
        #expect(try rows(.androidEmulators).first?.paths == [folder, ini])
        #expect(try rows(.androidImages).first?.use.fact == .emulatorsUseIt(["Pixel 9"]))
        // Neither is there: what it runs nobody can say.
        try fm.removeItem(atPath: folder)
        #expect(try rows(.androidImages).first?.use.fact == nil)
    }

    /// On a drive that is out, or behind a link whose place is, the emulator may well stand: its old folder does not take the `.ini` along, for good.
    @Test func theIniOfAnEmulatorOutOfReachStays() throws {
        defer { clean() }
        let folder = avds + "\\Pixel_9.avd", ini = avds + "\\Pixel_9.ini", far = base + "\\Far"
        try file(folder + "\\config.ini", bytes: 30)
        try fm.createDirectory(atPath: far, withIntermediateDirectories: true)
        try junction(base + "\\Link", to: far)
        try fm.removeItem(atPath: far)
        let unused = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        for away in [unused + "\\avd", base + "\\Link", base + "\\Link\\deeper"] {
            try file(ini, text: "path=" + away + "\\Pixel_9.avd\npath.rel=avd\\Pixel_9.avd\n")
            #expect(try rows(.androidEmulators).first?.paths == [folder], "\(away)")
        }
    }

    /// The `.ini` names the same folder through a link: left behind, it made every image "not known" from then on.
    @Test func theIniThatNamesTheFolderThroughALinkGoesWithIt() throws {
        defer { clean() }
        let folder = avds + "\\Pixel_9.avd", ini = avds + "\\Pixel_9.ini"
        try file(folder + "\\config.ini", bytes: 30)
        try junction(base + "\\Me", to: places.home)
        try file(ini, text: "path=" + base + "\\Me\\.android\\avd\\Pixel_9.avd\n")
        let row = try #require(try rows(.androidEmulators).first)
        #expect(row.paths == [folder, ini])
        #expect(DiskFolders.removeEmulator(row, places, processes: { [] }).went == 2 && !fm.fileExists(atPath: ini))
    }

    /// It is deleted for good: a program with a file of it open, whatever Windows said of what runs, left it torn, the rest of it gone. And an emulator whose command
    /// line Windows does not give may be this one.
    @Test func anEmulatorThatMayRunStaysWhole() throws {
        defer { clean() }
        let folder = avds + "\\Pixel_9.avd", ini = avds + "\\Pixel_9.ini", disk = folder + "\\userdata-qemu.img", files = [folder + "\\config.ini", folder + "\\sdcard.img", disk, ini]
        for path in files { try file(path, bytes: 30) }
        try file(ini, text: "path=" + folder + "\n")
        let row = try #require(try rows(.androidEmulators).first)
        try #require(row.paths == [folder, ini])
        let silent = AIModels.RunningCommand(path: "C:\\Sdk\\emulator\\qemu\\qemu-system-x86_64.exe", args: [])
        #expect(DiskFolders.androidEmulators(places, processes: [silent], now: now).items.first?.use.fact == nil, "nobody can say")
        #expect(DiskFolders.removeEmulator(row, places, processes: { [silent] }, delete: { _ in nil }).problem == .refused(.appRunning("Android Emulator")))
        let handle = withWide(disk) { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
        try #require(handle != nil && handle != INVALID_HANDLE_VALUE)
        let done = DiskFolders.removeEmulator(row, places, processes: { [] })
        CloseHandle(handle)
        if case .refused(.held)? = done.problem {} else { Issue.record("held: \(done)") }
        #expect(done.went == 0 && files.allSatisfy { fm.fileExists(atPath: $0) }, "\(files.filter { !fm.fileExists(atPath: $0) }) went")
    }

    // MARK: what another section offers

    /// Two stores and the emulators reached through links: by the link's name alone the folders they lie in could be added, and their files stood among the large ones.
    @Test func aPlaceCountsByWhereItsLinksLeadToo() throws {
        defer { clean() }
        let home = places.home, ollama = home + "\\Models\\ollama", weights = home + "\\Weights", emulators = home + "\\Phones"
        try big(ollama + "\\blobs\\sha256-" + String(repeating: "a", count: 64))
        try fm.createDirectory(atPath: ollama + "\\manifests", withIntermediateDirectories: true)
        try big(weights + "\\maker\\model\\w.gguf")
        try big(emulators + "\\P.avd\\userdata-qemu.img")
        try junction(home + "\\Links\\ollama", to: ollama)
        try junction(home + "\\Links\\lm", to: weights)
        try junction(avds, to: emulators)
        try file(home + "\\.lmstudio\\settings.json", text: #"{"downloadsFolder": "\#((home + "\\Links\\lm").replacingOccurrences(of: "\\", with: "\\\\"))"}"#)
        var p = places
        p.ollamaModels = [home + "\\Links\\ollama"]
        for folder in [ollama, home + "\\Models", weights, weights + "\\maker", emulators] { #expect(DiskFolders.ownFolderRefusal(folder, saved: [], p) == .alreadyOffered, "\(folder)") }
        let left = LargeFiles.walk(home, hidden: true, places: winPlaces, own: DiskFolders.offeredElsewhere(p)).files.map(\.0)
        #expect(left.isEmpty, "\(left)")
    }

    /// His user folder is itself reached through a link (C:\Users kept on D:): a walk writes what it finds under the link's name.
    @Test func aPlaceCountsUnderAUserFolderThatIsALink() throws {
        defer { clean() }
        let real = base + "\\Real"
        try big(real + "\\Models\\ollama\\blobs\\sha256-" + String(repeating: "a", count: 64))
        try junction(places.home, to: real)
        try junction(real + "\\Links\\ollama", to: real + "\\Models\\ollama")
        var p = places
        p.ollamaModels = [places.home + "\\Links\\ollama"]
        let offered = DiskFolders.offeredElsewhere(p)
        for store in [places.home + "\\Links\\ollama", real + "\\Models\\ollama", places.home + "\\Models\\ollama"] { #expect(offered.contains(store + "\\blobs"), "\(store)") }
    }

    /// An emulator he moved has no row of its own (Android Studio's place holds its `.ini` alone). Its disk image is no large file, and it goes with a folder of his unless
    /// it runs, or nobody can say whether it does. Named by its `.ini` through a link it is the same one.
    @Test func anEmulatorHeMovedStaysWhileItRuns() throws {
        defer { clean() }
        let mine = places.home + "\\Phones", folder = mine + "\\Pixel_9.avd", disk = folder + "\\userdata-qemu.img", note = mine + "\\note.txt"
        try big(disk)
        try file(note)
        try junction(places.home + "\\Links\\phones", to: mine)
        for named in [folder, places.home + "\\Links\\phones\\Pixel_9.avd"] {
            try file(avds + "\\Pixel_9.ini", text: "path=" + named + "\n")
            let kept = DiskFolders.keptOffLargeFiles(places)
            #expect(LargeFiles.walk(places.home, hidden: true, places: winPlaces, own: kept).files.isEmpty, "\(named)")
            let listed = WinLargeFile(path: disk, bytes: OldFiles.minimumBytes, touched: now)
            #expect(LargeFiles.moveToRecycleBin([listed], depth: .deep, places: winPlaces, offered: kept, now: now).first?.problems == [.outsideTheSafeFolders(disk)], "\(named)")
            #expect(DiskFolders.ownFolderRefusal(mine, saved: [], places) == nil, "a folder of his all the same")
        }
        func row(_ paths: [String]) -> WinDiskItem { WinDiskItem(category: .ownFolders, label: "Phones", paths: paths, bytes: 20, ticked: true, folder: mine) }
        let qemu = AIModels.RunningCommand(path: "x", args: ["-avd", "pixel_9"]), other = AIModels.RunningCommand(path: "x", args: ["-avd", "Fold"])
        try #require(fm.fileExists(atPath: disk), "it went as a large file")
        for (unknown, why) in [(nil, .processesUnread), ([AIModels.RunningCommand(path: "x", args: [])], .appRunning("Android Emulator"))] as [([AIModels.RunningCommand]?, Refusal)] {
            #expect(DiskFolders.moveToRecycleBin([row([folder])], places, ownFolders: { [mine] }, emulators: { unknown }).first?.problems == [.refused(why)])
        }
        try #require(fm.fileExists(atPath: disk))
        let failure = DiskFolders.moveToRecycleBin([row([folder, note])], places, ownFolders: { [mine] }, emulators: { [qemu] }).first
        #expect(failure?.problems == [.refused(.appRunning("Android Emulator"))] && failure?.partly == true && fm.fileExists(atPath: disk) && !fm.fileExists(atPath: note), "the rest goes")
        let handle = withWide(disk) { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
        try #require(handle != nil && handle != INVALID_HANDLE_VALUE)
        let open = DiskFolders.moveToRecycleBin([row([folder])], places, ownFolders: { [mine] }, emulators: { [] }).first
        CloseHandle(handle)
        if case .refused(.held)? = open?.problems.first {} else { Issue.record("a program has its disk open: \(String(describing: open))") }
        #expect(DiskFolders.moveToRecycleBin([row([folder])], places, ownFolders: { [mine] }, emulators: { [other] }).isEmpty && !fm.fileExists(atPath: folder))
    }

    /// A model store made in a folder of his since: that child stays, the rest of the folder may go. The whole folder stayed, each child "outside".
    @Test func ofAFolderOfHisTheChildThatHoldsAStoreStays() throws {
        defer { clean() }
        let junk = places.home + "\\Junk", store = junk + "\\AI\\ollama"
        try file(junk + "\\a.bin")
        try file(store + "\\blobs\\sha256-x")
        var p = places
        p.ollamaModels = [store]
        let row = try #require(DiskFolders.scan(p, running: [], categories: [.ownFolders], ownFolders: [junk]).first?.items.first)
        try #require(Set(row.paths) == [junk + "\\a.bin", junk + "\\AI"])
        #expect(DiskFolders.moveToRecycleBin([row], p, ownFolders: { [junk] }).first?.problems == [.outsideTheSafeFolders(junk + "\\AI")])
        #expect(!fm.fileExists(atPath: junk + "\\a.bin") && fm.fileExists(atPath: store + "\\blobs\\sha256-x"))
        // The folder itself lies in a store: nothing of it goes.
        let inside = WinDiskItem(category: .ownFolders, label: "x", paths: [store + "\\blobs\\sha256-x"], bytes: 10, ticked: true, folder: store + "\\blobs")
        #expect(DiskFolders.moveToRecycleBin([inside], p, ownFolders: { [store + "\\blobs"] }).first?.problems == [.outsideTheSafeFolders(store + "\\blobs\\sha256-x")])
        #expect(fm.fileExists(atPath: store + "\\blobs\\sha256-x"))
    }

    /// Ollama's kept logs name every folder it ever used: one it holds nothing in any more is his Downloads again.
    @Test func anOllamaStoreThatHoldsNothingIsAFolderOfHis() throws {
        defer { clean() }
        let downloads = places.home + "\\Downloads", blobs = downloads + "\\blobs"
        try file(downloads + "\\setup.exe")
        try file(WinAIModels.ollamaLogs(local: places.local) + "\\server-3.log",
                 text: "time=2026-10-01T10:00:00.000Z msg=\"server config\" env=\"map[OLLAMA_HOST:x OLLAMA_MODELS:" + downloads.replacingOccurrences(of: "\\", with: "\\\\") + " OLLAMA_NOHISTORY:false]\"\n")
        try #require(AIModelFolders.stores(places, ollamaLog: AIModelFolders.ollamaLogs(local: places.local)).ollama.contains(downloads), "the setup")
        #expect(DiskFolders.ownFolderRefusal(downloads, saved: [], places) == nil, "named in an old log")
        for folder in [blobs, downloads + "\\manifests"] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        #expect(DiskFolders.ownFolderRefusal(downloads, saved: [], places) == nil, "emptied")
        // What cannot be listed may hold every model he has.
        let user = environmentValue("USERNAME") ?? ""
        try #require(try run("icacls.exe", [blobs, "/deny", user + ":(RD)"]) == 0)
        #expect(DiskFolders.ownFolderRefusal(downloads, saved: [], places) == .alreadyOffered, "not known is not empty")
        try #require(try run("icacls.exe", [blobs, "/remove:d", user]) == 0)
        try file(blobs + "\\sha256-x")
        #expect(DiskFolders.ownFolderRefusal(downloads, saved: [], places) == .alreadyOffered)
    }

    // MARK: measured and asked in the order that holds

    /// The page keeps a list for days: a cache its own tool had emptied meanwhile was "5 GB moved to the Recycle Bin".
    @Test func aListReadLongAgoIsMeasuredAgain() throws {
        defer { clean() }
        let entry = places.local + "\\npm-cache\\_cacache\\content"
        for (minutes, freed) in [(1, nil), (60, 1000)] as [(Double, UInt64?)] {
            try file(entry, bytes: 1000)
            let row = WinDiskItem(category: .npm, label: "npm", paths: [entry], bytes: 5000, ticked: true)
            let done = DiskFolders.moveToRecycleBin([row], places, readAt: [.npm: now.addingTimeInterval(-minutes * 60)], now: now)
            #expect(done == (freed.map { [DiskFailure(label: "npm", problems: [], key: row.tickKey, freed: $0)] } ?? []), "\(minutes) min")
            #expect(!fm.fileExists(atPath: entry))
        }
        let page = try MeasuringCopyTests.source("DiskPage.swift")
        #expect(page.contains("DiskFolders.moveToRecycleBin(caches, places, readAt: readAt, ownFolders: ownFolders)") && page.contains("diskReadAt[g.category] = Date()"))
    }

    /// What must be measured is walked before the first question, for a walk takes seconds: a program opened during it was moved from under. And each row asks anew.
    @Test func programsAreAskedForAfterEveryWalkAndForEachRow() throws {
        defer { clean() }
        let steam = places.local + "\\Steam\\htmlcache", npm = places.local + "\\npm-cache\\_cacache"
        for path in [steam + "\\a", steam + "\\b", npm + "\\kept"] { try file(path, bytes: 1000) }
        func row(_ category: WinDiskCategory, _ paths: [String]) -> WinDiskItem { WinDiskItem(category: category, label: .plain(paths[0]), paths: paths, bytes: 9000, ticked: true) }
        let mixed = row(.npm, [npm + "\\gone", npm + "\\kept"]), first = row(.steamWebCache, [steam + "\\a"]), second = row(.steamWebCache, [steam + "\\b"])
        var asked = 0
        let done = DiskFolders.moveToRecycleBin([first, second, mixed], places, now: now, programs: {
            asked += 1
            try? file(npm + "\\kept", bytes: 1500)
            return asked == 1 ? [] : [program("Steam.exe")]
        })
        #expect(done.first { $0.key == second.tickKey }?.problems == [.refused(.appRunning("Steam"))] && fm.fileExists(atPath: steam + "\\b"), "opened while the first row went: \(done)")
        #expect(!fm.fileExists(atPath: steam + "\\a"))
        #expect(done.first { $0.key == mixed.tickKey }?.freed == 1000, "measured before the first question: \(done)")
    }

    /// The projects are looked for in his Documents, which takes seconds: the editor opened meanwhile was asked for before.
    @Test func anEngineAsksWhoRunsLast() throws {
        defer { clean() }
        let engine = base + "\\PF\\Epic Games\\UE_5.8", list = WinDiskRules.launcherInstalled(programData: places.programData!)
        try file(engine + "\\" + WinDiskRules.engineMarker, bytes: 0)
        try file(list, text: "{\"InstallationList\": [{\"InstallLocation\": \"\(engine.replacingOccurrences(of: "\\", with: "\\\\"))\", \"AppName\": \"UE_5.8\"}]}")
        let row = WinDiskItem(category: .unrealEngines, label: "Unreal Engine 5.8", paths: [engine], bytes: 1, ticked: true, use: DiskUse(.used(now.addingTimeInterval(-60 * 86_400)), now: now))
        // A project that is there only once the programs have been read tells which came first.
        let project = places.home + "\\Documents\\Unreal Projects\\Sinew\\Sinew.uproject"
        let done = DiskFolders.removeEngine(row, places, programs: { try? file(project, text: #"{"EngineAssociation": "5.8"}"#); return [] }, recycle: { _ in nil }, write: { _, _ in })
        #expect(done.problem == nil && done.went == 1, "\(done)")
        #expect(DiskFolders.removeEngine(row, places, programs: { [] }, recycle: { _ in nil }, write: { _, _ in }).problem == .touchedSinceTheScan(engine), "the setup: the project does need it")
    }

    /// A model's app is asked for after every manifest has been read, not before.
    @Test func aModelAsksWhoHoldsItLast() throws {
        defer { clean() }
        let store = WinAIModels.ollama(home: places.home), library = store + "\\manifests\\registry.ollama.ai\\library", digest = String(repeating: "a", count: 64)
        let manifest = "{\"schemaVersion\": 2, \"layers\": [{\"digest\": \"sha256:\(digest)\", \"mediaType\": \"application/vnd.ollama.image.model\"}]}"
        try file(library + "\\one\\latest", text: manifest)
        try file(store + "\\blobs\\sha256-" + digest, bytes: 500)
        let row = try #require(try rows(.aiModels).first), stores = AIModelFolders.stores(places, ollamaLog: "")
        let done = AIModelFolders.release(row, places, stores: stores, running: { try? file(library + "\\two\\latest", text: manifest); return [] })
        #expect(done.problem == nil && done.paths == row.paths, "\(done)")
        #expect(AIModelFolders.release(row, places, stores: stores, running: { [] }).problem == .touchedSinceTheScan(row.paths[0]), "the setup: the second does share it")
    }
}
