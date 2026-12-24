import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T211: what the Mac's second scan found, as Windows had it too, on made-up folders: what a row says is asked again right
/// before anything goes.
@Suite struct MacScanProbeTests {
    let base: String
    let places: DiskFolders.Places
    let fm = FileManager.default
    let now = Date()

    init() {
        let tmp = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\")
        base = (tmp.hasSuffix("\\") ? tmp : tmp + "\\") + "steinra-scan-" + UUID().uuidString
        places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home", programData: base + "\\ProgramData")
    }

    func file(_ path: String, bytes: Int = 10, daysOld: Double? = nil, text: String? = nil) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (text.map { Data($0.utf8) } ?? Data(count: bytes)).write(to: URL(fileURLWithPath: path))
        if let daysOld { try fm.setAttributes([.modificationDate: now.addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: path) }
    }

    func clean() { try? fm.removeItem(atPath: base) }

    /// With its rule broken (a red check) a test here moves its file to the owner's real Recycle Bin: taken out again by its unique name.
    func cleanBinToo() {
        clean()
        TestRecycleBin.purge(containing: (base as NSString).lastPathComponent)
    }

    func rows(_ c: WinDiskCategory) throws -> WinDiskGroup {
        try #require(DiskFolders.scan(places, running: [], programPaths: [], now: now, categories: [c]).first)
    }

    func program(_ name: String) -> WinProgram { WinProgram(name: name, path: "C:\\x\\" + name, pids: [1], bytes: 0, hasWindow: false, isForeground: false) }

    /// `ollama cp gemma4:26b mine` after the scan: removing the first took the weights away from the second.
    @Test func aModelAnotherOneSharesSinceTheScanStays() throws {
        defer { cleanBinToo() }
        let store = WinAIModels.ollama(home: places.home), library = store + "\\manifests\\registry.ollama.ai\\library"
        let digest = String(repeating: "a", count: 64)
        let manifest = "{\"schemaVersion\": 2, \"layers\": [{\"digest\": \"sha256:\(digest)\", \"mediaType\": \"application/vnd.ollama.image.model\"}]}"
        try file(library + "\\gemma4\\26b", text: manifest)
        try file(store + "\\blobs\\sha256-" + digest, bytes: 500)
        try file(library + "\\gemma4\\desktop.ini", text: "[x]")
        let row = try #require(try rows(.aiModels).items.first)
        let stores = AIModelFolders.stores(places, ollamaLog: "")
        #expect(AIModelFolders.release(row, places, stores: stores).problem == nil)
        try file(library + "\\mine\\latest", text: manifest)
        let failures = DiskFolders.moveToRecycleBin([row], places, now: now)
        #expect(failures.first?.problems == [.touchedSinceTheScan(row.paths[0])])
        #expect(fm.fileExists(atPath: store + "\\blobs\\sha256-" + digest))
        try fm.removeItem(atPath: library + "\\mine")
        // A manifest that cannot be understood may name any file: no model of its store is listed, none goes.
        try file(library + "\\gemma4\\odd", text: "not json")
        let unread = try rows(.aiModels)
        #expect(unread.note == .folderUnread && unread.items.isEmpty)
        #expect(AIModelFolders.release(row, places, stores: stores).problem == .touchedSinceTheScan(row.paths[0]))
    }

    @Test func aCacheItsProgramOpenedSinceTheScanStays() throws {
        defer { cleanBinToo() }
        let entry = places.local + "\\Steam\\htmlcache\\a"
        try file(entry, daysOld: 60)
        let row = try #require(try rows(.steamWebCache).items.first)
        #expect(row.ticked)
        #expect(DiskFolders.moveToRecycleBin([row], places, now: now, programs: { [program("Steam.exe")] }).first?.problems == [.refused(.appRunning("Steam"))])
        #expect(DiskFolders.moveToRecycleBin([row], places, now: now, programs: { nil }).first?.problems == [.refused(.processesUnread)])
        #expect(fm.fileExists(atPath: entry))
    }

    @Test func anImageAnEmulatorNamesByNowStaysAndWithoutTheEmulatorsNothingIsKnown() throws {
        defer { cleanBinToo() }
        let image = places.local + "\\Android\\Sdk\\system-images\\android-34\\google_apis\\x86_64", avd = places.home + "\\.android\\avd"
        try file(image + "\\system.img", bytes: 900)
        #expect(try rows(.androidImages).items.first?.use.fact == nil, "ANDROID_AVD_HOME may have put the emulators elsewhere")
        try fm.createDirectory(atPath: avd, withIntermediateDirectories: true)
        let row = try #require(try rows(.androidImages).items.first)
        #expect(row.use.fact == .noEmulatorUsesIt && row.ticked)
        try file(avd + "\\P.ini", text: "path=" + avd + "\\P.avd\n")
        try file(avd + "\\P.avd\\config.ini", text: "image.sysdir.1=system-images\\android-34\\google_apis\\x86_64\\\n")
        #expect(DiskFolders.moveToRecycleBin([row], places, now: now).first?.problems == [.touchedSinceTheScan(image)])
        #expect(fm.fileExists(atPath: image + "\\system.img"))
        // One that names an image not in the list names it in a way not known here.
        try file(avd + "\\P.avd\\config.ini", text: "image.sysdir.1=elsewhere\\x86_64\\\n")
        #expect(try rows(.androidImages).items.first?.use.fact == nil)
    }

    /// The laptop's Sinew lies in C:\Projects, on no walked path: its engine read as used by none.
    @Test func aProjectTheEditorOpenedLastHoldsItsEngineWhereverItLies() throws {
        defer { clean() }
        let project = base + "\\Far\\Sinew\\Sinew.uproject", settings = places.local + "\\UnrealEngine\\5.8\\Saved\\Config\\WindowsEditor\\EditorSettings.ini"
        try file(project, text: "{\"EngineAssociation\": \"5.8\"}")
        let line = "RecentlyOpenedProjectFiles=(ProjectName=\"" + project.replacingOccurrences(of: "\\", with: "/") + "\",LastOpenTime=x)\r\n"
        try file(settings, text: line)
        func found() -> [String] { DiskFolders.unrealProjects(places).found.map { $0.name + " " + $0.version } }
        #expect(found() == ["Sinew 5.8"])
        try (Data([0xFF, 0xFE]) + line.data(using: .utf16LittleEndian)!).write(to: URL(fileURLWithPath: settings))
        #expect(found() == ["Sinew 5.8"], "UTF-16, as Unreal writes it once a path has a letter outside ASCII")
    }

    /// One busy file of many: the row said nothing was cleaned.
    @Test func aRowThatWentInPartSaysWhatWent() throws {
        let id = "ZzBinProbe" + String(UUID().uuidString.prefix(8))
        defer { clean(); TestRecycleBin.purge(containing: id) }
        let old = places.local + "\\Temp\\" + id + ".old", young = places.local + "\\Temp\\" + id + ".young"
        try file(old, bytes: 3000, daysOld: 20)
        try file(young, bytes: 200)
        let row = WinDiskItem(category: .temp, label: "Temp", paths: [old, young], bytes: 3200, ticked: true)
        let failure = try #require(DiskFolders.moveToRecycleBin([row], places, now: now).first)
        #expect(failure.problems == [.touchedSinceTheScan(young)] && failure.freed == 3000)
        #expect(DiskFolders.moveToRecycleBin([WinDiskItem(category: .temp, label: "Temp", paths: [young], bytes: 200, ticked: true)], places, now: now).first?.freed == nil)
    }

    @Test func aLargeFileInOneOfHisFoldersIsCountedThereOnly() throws {
        defer { clean() }
        let p = WinPlaces(home: places.home, roaming: places.home + "\\AppData\\Roaming", local: places.local, programData: base + "\\ProgramData",
                          programFiles: base + "\\PF", programFilesX86: base + "\\PF86", windows: base + "\\Windows", startMenus: [], ownFolder: places.local + "\\Programs\\Steinra")
        for name in ["Mine\\a.mkv", "Other\\b.mkv"] {
            try file(places.home + "\\" + name, bytes: 0)
            let handle = try #require(FileHandle(forWritingAtPath: places.home + "\\" + name))
            try handle.truncate(atOffset: OldFiles.minimumBytes)
            try handle.close()
        }
        func found(_ own: [String], from root: String) -> [String] { LargeFiles.walk(root, hidden: false, places: p, own: own).files.map { ($0.0 as NSString).lastPathComponent }.sorted() }
        #expect(found([], from: places.home) == ["a.mkv", "b.mkv"])
        #expect(found([places.home.uppercased() + "\\MINE"], from: places.home) == ["b.mkv"])
        #expect(found([places.home + "\\Mine"], from: places.home + "\\Mine\\Sub").isEmpty && found([places.home + "\\Mine"], from: places.home + "\\Mine").isEmpty)
    }

    @Test func aLeftoverWithLocalHistoryIsSeenAsSuch() throws {
        defer { clean() }
        try file(base + "\\JetBrains\\PyCharm2026.2\\LocalHistory\\changes.storageData")
        try file(base + "\\Plain\\Cache\\x")
        #expect(GoneLeftovers.folderLook(base + "\\JetBrains").history && GoneLeftovers.folderLook(base + "\\JetBrains\\PyCharm2026.2").history)
        #expect(!GoneLeftovers.folderLook(base + "\\Plain").history)
    }

    /// The app target has no test module: that its pages ask these rules is read from their sources.
    @Test func thePagesAskTheRules() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")
        for (page, words) in [("DiskPage.swift", ["WinDiskRules.ticks(diskTicked, rescanned: g, seen: diskSeen)", "WinDiskWords.result(lastCleanSelection, cleaned.failures,", "places: winPlaces, own: mine, offered: DiskFolders.keptOffLargeFiles(places),", "programs.map { $0.flatMap(\\.places) }"]),
                              ("LoginPage.swift", ["WinFreeUp.rows([program],"]), ("BackgroundPage.swift", ["WinBackground.stillOpen(item, among:", "item.running ? (factLine([t(.bgStateDisabled), t(.commonRunning)])"]), ("UpdatesApps.swift", ["let running = WinFreeUp.rows(open,", "WinApps.open(running, "]),
                              ("FreeUpMemoryPage.swift", ["WinFreeUp.runningNow(waiting.program, in: programs)", "WinFreeUp.runningNow(offer, in: programs)"])] {
            let source = try String(contentsOf: folder.appendingPathComponent(page), encoding: .utf8)
            for w in words { #expect(source.contains(w), "\(page): \(w)") }
        }
    }
}
