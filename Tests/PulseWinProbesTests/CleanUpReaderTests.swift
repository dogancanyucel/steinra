import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T223, group B: what a fresh reader found in Clean up disk on Windows, on a made-up home in a throwaway folder.
@Suite struct CleanUpReaderTests {
    let base: String, id: String
    let places: DiskFolders.Places
    let fm = FileManager.default, now = Date()

    init() {
        id = "steinra-clean-" + UUID().uuidString
        base = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + id
        places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home", programData: base + "\\ProgramData")
    }

    func clean() { try? fm.removeItem(atPath: base); TestRecycleBin.purge(containing: id) }
    func file(_ path: String, bytes: Int = 10, daysOld: Double? = nil, text: String? = nil) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (text.map { Data($0.utf8) } ?? Data(count: bytes)).write(to: URL(fileURLWithPath: path))
        if let daysOld { try age(path, daysOld) }
    }
    func age(_ path: String, _ days: Double) throws { try fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: path) }
    func rows(_ c: WinDiskCategory, places p: DiskFolders.Places? = nil) throws -> [WinDiskItem] {
        try #require(DiskFolders.scan(p ?? places, running: [], programPaths: [], now: now, categories: [c], emulators: { [] }).first).items
    }
    /// Opens a file as a program that does not let it be deleted.
    func hold(_ path: String) throws -> HANDLE {
        let handle = withWide(path) { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
        return try #require(handle.flatMap { $0 == INVALID_HANDLE_VALUE ? nil : $0 })
    }

    /// B9: a cloud, compressed or deduplicated entry is a reparse point and no link; a link's tag says that it stands for another place.
    @Test func onlyANameForAnotherPlaceIsALink() {
        func entry(_ tag: UInt32, _ attributes: Int32 = FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) -> WIN32_FIND_DATAW {
            var data = WIN32_FIND_DATAW()
            (data.dwFileAttributes, data.dwReserved0) = (DWORD(bitPattern: attributes), tag)
            return data
        }
        for link: UInt32 in [0xA000_0003, 0xA000_000C, 0xA000_001D] { #expect(DiskFolders.isLink(entry(link))) }
        for own: UInt32 in [0x9000_601A, 0x9000_001A, 0x8000_0013, 0x8000_0017] { #expect(!DiskFolders.isLink(entry(own))) }
        #expect(!DiskFolders.isLink(entry(0xA000_0003, FILE_ATTRIBUTE_DIRECTORY)), "the field says nothing without the mark")
        // The list of large files and the move ask one question.
        #expect(LargeFiles.isMovable(entry(0x9000_601A, FILE_ATTRIBUTE_ARCHIVE | FILE_ATTRIBUTE_REPARSE_POINT)), "OneDrive's own file, here on the disk")
        for never in [entry(0xA000_000C, FILE_ATTRIBUTE_REPARSE_POINT), entry(0, 0x40_0000), entry(0), entry(0, FILE_ATTRIBUTE_SYSTEM)] { #expect(!LargeFiles.isMovable(never)) }
        #expect(DiskFolders.isCloudOnly(entry(0, 0x40_0000)) && DiskFolders.isCloudOnly(entry(0, FILE_ATTRIBUTE_OFFLINE)) && !DiskFolders.isCloudOnly(entry(0, FILE_ATTRIBUTE_ARCHIVE)))
        var walk = DiskFolders.Walk(), cloud = entry(0, 0x40_0000), here = entry(0, FILE_ATTRIBUTE_ARCHIVE)
        (cloud.nFileSizeLow, here.nFileSizeLow) = (700, 30)
        DiskFolders.add(cloud, "a", to: &walk, nil)
        DiskFolders.add(here, "b", to: &walk, nil)
        #expect(walk.bytes == 30, "a file kept in the cloud alone frees nothing here")
    }

    /// B10: `newest` was the newest of what could be read.
    @Test func whatCouldNotBeListedKeepsAnEntry() throws {
        defer { clean() }
        let temp = places.local + "\\Temp\\setup", npm = places.local + "\\npm-cache\\_cacache"
        for folder in [temp, npm + "\\content"] {
            try file(folder + "\\closed\\today.bin")
            try file(folder + "\\old.bin", daysOld: 40)
            try age(folder + "\\closed\\today.bin", 40)
            for f in ["\\closed", ""] { try age(folder + f, 40) }
        }
        #expect(try rows(.temp).first?.paths == [temp] && rows(.npm).first?.ticked == true, "the setup: read whole, both are old")
        let user = environmentValue("USERNAME") ?? "", closed = [temp + "\\closed", npm + "\\content\\closed"]
        func icacls(_ arguments: [String]) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: RunningPrograms.windowsFolder() + "\\System32\\icacls.exe")
            p.arguments = arguments
            p.standardOutput = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            return p.terminationStatus
        }
        defer { for c in closed { _ = try? icacls([c, "/remove:d", user]) } }
        for c in closed { try #require(try icacls([c, "/deny", user + ":(RD)"]) == 0) }
        #expect(try rows(.temp).isEmpty, "a file of today may lie in the part it could not list")
        let row = try #require(try rows(.npm).first)
        #expect(row.use.fact == nil && !row.ticked && row.bytes == nil, "\(row)")
        let asked = WinDiskItem(category: .temp, label: "Temp", paths: [temp], bytes: 20, ticked: true)
        #expect(DiskFolders.moveToRecycleBin([asked], places, now: now).first?.problems == [.touchedSinceTheScan(temp)] && fm.fileExists(atPath: temp), "nor may it go")
    }

    func engine(project: String?) throws -> String {
        let engine = base + "\\PF\\Epic Games\\UE_5.8"
        try file(engine + "\\" + WinDiskRules.engineMarker, bytes: 0)
        try file(WinDiskRules.launcherInstalled(programData: places.programData!),
                 text: "{\"InstallationList\": [{\"InstallLocation\": \"\(engine.replacingOccurrences(of: "\\", with: "\\\\"))\", \"AppName\": \"UE_5.8\"}]}")
        let data = places.local + "\\UnrealEngine\\5.8", settings = data + "\\Saved\\Config\\WindowsEditor\\EditorSettings.ini"
        try file(settings, daysOld: 60, text: project.map { "RecentlyOpenedProjectFiles=(ProjectName=\"" + $0 + "\",LastOpenTime=x)\r\n" } ?? "\r\n")
        for folder in ["", "\\Saved", "\\Saved\\Config", "\\Saved\\Config\\WindowsEditor"] { try age(data + folder, 60) }
        return engine
    }

    /// B4: its project's drive was taken out after the scan: tens of GB went on a row that said "not used for 60 days".
    @Test func anEngineNobodyCanSpeakForAnyMoreStays() throws {
        defer { clean() }
        let folder = try engine(project: nil), row = try #require(try rows(.unrealEngines).first)
        try #require(row.ticked)
        let free = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        _ = try engine(project: free + "/Games/Sinew.uproject")
        let done = DiskFolders.removeEngine(row, places, programs: { [] }, recycle: { _ in nil })
        #expect(done.problem == .touchedSinceTheScan(folder) && done.went == 0)
        // A row that said nobody can say: he ticked it all the same.
        let unknown = try #require(try rows(.unrealEngines).first)
        #expect(unknown.use.fact == nil && DiskFolders.removeEngine(unknown, places, programs: { [] }, recycle: { _ in nil }).problem == nil)
    }

    /// B4, the images: an emulator made since whose files cannot be read may be the one that runs it.
    @Test func anImageStaysOnceAnEmulatorCannotBeRead() throws {
        defer { clean() }
        let sdk = places.local + "\\Android\\Sdk\\system-images\\android-34\\google_apis\\", images = ["x86_64", "arm64"].map { sdk + $0 }, avd = places.home + "\\.android\\avd"
        for image in images { try file(image + "\\system.img", bytes: 900) }
        try fm.createDirectory(atPath: avd, withIntermediateDirectories: true)
        let both = try rows(.androidImages)
        try #require(both.count == 2 && both.allSatisfy { $0.use.fact == .noEmulatorUsesIt })
        try file(avd + "\\Broken.ini", text: "path=" + avd + "\\Missing.avd\n")
        let stayed = DiskFolders.moveToRecycleBin(both, places, now: now)
        #expect(stayed.map(\.problems) == both.map { [.touchedSinceTheScan($0.paths[0])] } && images.allSatisfy { fm.fileExists(atPath: $0) })
        // One in use, for which he answered, and one that is not: the first gone must not make the second unknown.
        try file(avd + "\\Broken.ini", text: "path=" + avd + "\\P.avd\n")
        try file(avd + "\\P.avd\\config.ini", text: "image.sysdir.1=system-images\\android-34\\google_apis\\x86_64\\\n")
        let now2 = try rows(.androidImages).sorted { a, _ in a.use.fact != .noEmulatorUsesIt }
        try #require(now2.map(\.paths) == images.map { [$0] })
        #expect(DiskFolders.moveToRecycleBin(now2, places, now: now).isEmpty && images.allSatisfy { !fm.fileExists(atPath: $0) })
    }

    /// K1: the drive was taken out days after the scan: the Launcher's list lost an engine that is still on it.
    @Test func anEngineOnADriveThatIsOutStaysTheLaunchers() throws {
        defer { clean() }
        let free = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") }), away = free + "\\Epic Games\\UE_5.8"
        try file(WinDiskRules.launcherInstalled(programData: places.programData!),
                 text: #"{"InstallationList": [{"InstallLocation": "\#(away.replacingOccurrences(of: "\\", with: "\\\\"))", "AppName": "UE_5.8"}]}"#)
        let row = WinDiskItem(category: .unrealEngines, label: "Unreal Engine 5.8", paths: [away], bytes: 30, ticked: true, use: DiskUse(.used(now.addingTimeInterval(-60 * 86_400)), now: now))
        var writes = 0
        let done = DiskFolders.removeEngine(row, places, programs: { [] }, recycle: { _ in nil }, write: { _, _ in writes += 1 })
        #expect(done.problem == .refused(.gone) && done.went == 0 && writes == 0)
        // Any other row on such a drive is out of reach too, not gone by itself.
        let cache = WinDiskItem(category: .npm, label: "npm", paths: [free + "\\npm\\a"], bytes: 5, ticked: true)
        #expect(DiskFolders.moveToRecycleBin([cache], places, now: now).first?.problems == [.refused(.gone)])
    }

    /// K6: his Documents lie on a drive that is out: which engine a project there needs nobody can say.
    @Test func projectsOutOfReachMakeEveryEngineUnknown() throws {
        defer { clean() }
        _ = try engine(project: nil)
        let free = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        var moved = places
        moved.folders = WinUserFolders(home: places.home, documents: free + "\\Documents")
        let away = try #require(try rows(.unrealEngines, places: moved).first)
        #expect(away.use.fact == nil && !away.ticked, "\(away)")
        // Moved to a place that is there: a project left behind in the old one still counts.
        moved.folders = WinUserFolders(home: places.home, documents: base + "\\Docs")
        #expect(try rows(.unrealEngines, places: moved).first?.ticked == true, "the setup")
        try file(places.home + "\\Documents\\Unreal Projects\\Sinew\\Sinew.uproject", text: #"{"EngineAssociation": "5.8"}"#)
        #expect(try rows(.unrealEngines, places: moved).first?.use.fact == .projectsUseIt(["Sinew"]))
    }

    /// K7: he deleted the big one himself; the page said that all of it was moved.
    @Test func onlyWhatWasStillThereCountsAsMoved() throws {
        defer { clean() }
        let junk = places.home + "\\Junk", paths = ["a.bin", "b.bin"].map { junk + "\\" + $0 }
        func row() throws -> WinDiskItem {
            try file(paths[0], bytes: 1000)
            try file(paths[1], bytes: 3000)
            return WinDiskItem(category: .ownFolders, label: "Junk", paths: paths, bytes: 4000, ticked: true, folder: junk)
        }
        let item = try row()
        try fm.removeItem(atPath: paths[1])
        #expect(DiskFolders.moveToRecycleBin([item], places, ownFolders: { [junk] }) == [DiskFailure(label: "Junk", problems: [], key: item.tickKey, freed: 1000)])
        #expect(DiskFolders.moveToRecycleBin([try row()], places, ownFolders: { [junk] }).isEmpty, "whole: nothing to say")
    }

    /// K8: Uninstall apps' walk by the same rules as Clean up disk's.
    @Test func aFolderOfOneDrivesIsLookedInto() {
        func entry(_ tag: UInt32, _ attributes: Int32, bytes: DWORD = 0) -> WIN32_FIND_DATAW {
            var data = WIN32_FIND_DATAW()
            (data.dwFileAttributes, data.dwReserved0, data.nFileSizeLow) = (DWORD(bitPattern: attributes), tag, bytes)
            return data
        }
        let folder = FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT
        var walk = InstalledApps.Walk()
        #expect(InstalledApps.take(entry(0x9000_601A, folder), "Tool", into: &walk) && !InstalledApps.take(entry(0xA000_0003, folder), "junction", into: &walk) && !walk.unread)
        #expect(!InstalledApps.take(entry(0, 0x40_0000, bytes: 700), "tool.exe", into: &walk) && walk.bytes == 0 && walk.programs, "in the cloud alone: a program all the same")
        #expect(!InstalledApps.take(entry(0, FILE_ATTRIBUTE_ARCHIVE, bytes: 30), "a", into: &walk) && walk.bytes == 30)
        #expect(!InstalledApps.take(entry(0x9000_601A, FILE_ATTRIBUTE_DIRECTORY | 0x4_0000), "away", into: &walk) && walk.unread, "it would be fetched: what it holds is not known")
    }

    /// B5: the folder went, the list could not be written, and the page said "not removed" of 32 GB in the bin; the Launcher listed a dead engine for good.
    @Test func anEngineGoesWithItsRecordOrNotAtAll() throws {
        defer { clean() }
        let folder = try engine(project: nil), row = try #require(try rows(.unrealEngines).first), list = WinDiskRules.launcherInstalled(programData: places.programData!)
        let before = try Data(contentsOf: URL(fileURLWithPath: list))
        var recycled: [String] = []
        let held = DiskFolders.removeEngine(row, places, programs: { [] }, recycle: { recycled.append($0); return nil }, write: { _, _ in throw CocoaError(.fileWriteNoPermission) })
        #expect(held.problem == .refused(.notPermitted) && held.went == 0 && recycled.isEmpty, "the list first: nothing is touched when it cannot be written")
        // Windows asks him about one too big for the bin: the Launcher has it all the while, and after his no.
        var meanwhile: Data?
        let refused = DiskFolders.removeEngine(row, places, programs: { [] }, recycle: { _ in meanwhile = fm.contents(atPath: list); return .cancelled })
        #expect(refused.problem == .refused(.cancelled) && refused.went == 0 && meanwhile == before && fm.contents(atPath: list) == before)
        // Held only once the folder had gone: it went, and the page says what stayed.
        var writes = 0
        let late = DiskFolders.removeEngine(row, places, programs: { [] }, recycle: { _ in nil }, write: { _, _ in
            writes += 1
            if writes == 2 { throw CocoaError(.fileWriteNoPermission) }
        })
        #expect(late.problem == .refused(.notPermitted) && late.went == 1 && writes == 2)
        #expect(DiskFolders.removeEngine(row, places, programs: { [] }).went == 1 && !fm.fileExists(atPath: folder))
        // Removed by hand since the scan: the record is put right, and nothing of it was moved.
        _ = try engine(project: nil)
        try fm.removeItem(atPath: folder)
        let gone = DiskFolders.removeEngine(row, places, programs: { [] })
        let named = WinDiskRules.engineInstalls(launcherJSON: try Data(contentsOf: URL(fileURLWithPath: list)), home: places.home)
        #expect(gone.problem == nil && gone.went == 0 && named.isEmpty)
    }

    /// B6: "80 GB moved to the Recycle Bin" of a drive that was not there.
    @Test func whatWasNotThereWasNotMoved() throws {
        defer { clean() }
        let free = try #require("QRSTUVWXYZ".map { "\($0):" }.first { !DiskFolders.exists($0 + "\\") })
        let away = WinDiskItem(category: .ownFolders, label: "Old", paths: [free + "\\Old\\a"], bytes: 80, ticked: true, folder: free + "\\Old")
        #expect(DiskFolders.moveToRecycleBin([away], places, ownFolders: { [free + "\\Old"] }).first?.problems == [.refused(.gone)])
        let junk = places.home + "\\Junk"
        try fm.createDirectory(atPath: junk, withIntermediateDirectories: true)
        let unlisted = WinDiskItem(category: .ownFolders, label: "Junk", paths: [], bytes: nil, ticked: true, folder: junk)
        #expect(DiskFolders.moveToRecycleBin([unlisted], places, ownFolders: { [junk] }).first?.problems == [.refused(.notPermitted)], "what could not be listed was not moved")
        // Cleared by its own program since the scan: no failure, and none of its size.
        let cleared = WinDiskItem(category: .npm, label: "npm", paths: [places.local + "\\npm-cache\\_cacache\\content"], bytes: 5_000, ticked: true)
        let done = DiskFolders.moveToRecycleBin([cleared], places, now: now)
        #expect(done == [DiskFailure(label: "npm", problems: [], key: cleared.tickKey, freed: 0)])
    }

    /// B2, B3: a model store he moved and the emulators were in two rows, and went past their own questions.
    @Test func whatAnotherSectionOffersIsOnlyThere() throws {
        defer { clean() }
        let store = places.home + "\\AI\\ollama", avd = places.home + "\\.android\\avd"
        var p = places
        p.ollamaModels = [store]
        for folder in [store + "\\blobs", avd + "\\P.avd", places.home + "\\Films"] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try file(store + "\\blobs\\sha256-x")  // an empty one is a folder of his (T251)
        for folder in [store, places.home + "\\AI", avd, places.home + "\\.android"] { #expect(DiskFolders.ownFolderRefusal(folder, saved: [], p) == .alreadyOffered, "\(folder)") }
        #expect(DiskFolders.ownFolderRefusal(places.home + "\\Films", saved: [], p) == nil)
        for big in [store + "\\blobs\\sha256-x", avd + "\\P.avd\\userdata-qemu.img", places.home + "\\Films\\a.mkv"] {
            try file(big, bytes: 0)
            let handle = try #require(FileHandle(forWritingAtPath: big))
            try handle.truncate(atOffset: OldFiles.minimumBytes)
            try handle.close()
        }
        let w = WinPlaces(home: places.home, roaming: places.home + "\\AppData\\Roaming", local: places.local, programData: base + "\\ProgramData", programFiles: base + "\\PF",
                          programFilesX86: base + "\\PF86", windows: base + "\\Windows", startMenus: [], ownFolder: places.local + "\\Programs\\Steinra")
        #expect(LargeFiles.walk(places.home, hidden: true, places: w).files.count == 3, "the setup")
        // K9: LM Studio's folder may be one of his where other things lie too: only the models in it are that section's.
        let ai = places.home + "\\AI", model = ai + "\\maker\\model", checkpoint = ai + "\\ComfyUI\\big.safetensors"
        try file(places.home + "\\.lmstudio\\settings.json", text: #"{"downloadsFolder": "\#(ai.replacingOccurrences(of: "\\", with: "\\\\"))"}"#)
        for path in [model + "\\weights.gguf", checkpoint] {
            try file(path, bytes: 0)
            let handle = try #require(FileHandle(forWritingAtPath: path))
            try handle.truncate(atOffset: OldFiles.minimumBytes)
            try handle.close()
        }
        let offered = DiskFolders.offeredElsewhere(p)
        #expect(offered.contains(model) && !offered.contains(ai), "\(offered)")
        #expect(LargeFiles.walk(ai, hidden: true, places: w, own: offered).files.map(\.0) == [checkpoint])
        try fm.removeItem(atPath: model)
        try fm.removeItem(atPath: ai + "\\ComfyUI")
        #expect(LargeFiles.walk(places.home, hidden: true, places: w, own: DiskFolders.offeredElsewhere(p)).files.map(\.0) == [places.home + "\\Films\\a.mkv"])
        let page = try MeasuringCopyTests.source("DiskPage.swift")
        #expect(page.contains("LargeFiles.scan(depth, places: winPlaces, own: mine, offered: DiskFolders.keptOffLargeFiles(places), noEmulators: DiskFolders.mayMissAnEmulator(places))"))
        #expect(page.contains("LargeFiles.moveToRecycleBin(large, depth: depth, places: winPlaces, offered: DiskFolders.keptOffLargeFiles(places),"))
        #expect(page.contains("diskSeen = WinDiskRules.seen(diskSeen, rescanned: g)") && page.contains("took = lastCleanSelection.filter { $0.category != .recycleBin || binWent }"))
        #expect(page.contains("ticksAfterCleanUp(diskTicked, cleaned: took, failed: stayed)") && page.contains("seenAfterCleanUp(diskSeen, cleaned: took, failed: stayed)"))
    }

    /// B12: Swift counts CR and LF together as one character, so a line that kept its CR swallowed the next one.
    @Test func aLogWithBothLineEndsKeepsEachLine() throws {
        defer { clean() }
        let blob = String(repeating: "a", count: 64)
        try file(WinAIModels.ollamaLogs(local: places.local) + "\\server.log",
                 text: "time=2026-10-01T10:00:00.000Z msg=load model=sha256-\(blob)\nllama_model_loader: loaded from sha256-\(blob)\r\ntime=2026-12-20T10:00:00.000Z msg=load model=sha256-\(blob)\n")
        let log = AIModelFolders.ollamaLogs(local: places.local)
        #expect(log.split(separator: "\n").count == 3, "\(log)")
        #expect(AIModels.ollamaLoads(log)[blob] == ISO8601DateFormatter().date(from: "2026-12-20T10:00:00Z"))
    }

    /// B13: what is left of a cache was counted in full where the row had counted only what removing it frees.
    @Test func whatWentOfALinkedCacheIsMeasuredAsItsRow() throws {
        defer { clean() }
        let cache = places.local + "\\uv\\cache", project = places.home + "\\project"
        try file(cache + "\\archive\\own.bin", bytes: 1000)
        try file(cache + "\\busy\\used.bin", bytes: 4000)
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        try #require(withWide(project + "\\used.bin") { n in withWide(cache + "\\busy\\used.bin") { CreateHardLinkW(n, $0, nil) } })
        let row = try #require(try rows(.uv).first)
        try #require(row.bytes == 1000)
        let held = try hold(cache + "\\busy\\used.bin")
        defer { CloseHandle(held) }
        let failure = try #require(DiskFolders.moveToRecycleBin([row], places, now: now).first)
        #expect(failure.partly && failure.freed == 1000, "\(failure)")
    }

    /// B14: the manifest went first, the weights were held: they stayed on the disk on no page.
    @Test func aModelWhoseWeightsAreHeldStaysWhole() throws {
        defer { clean() }
        let store = WinAIModels.ollama(home: places.home), blob = String(repeating: "c", count: 64), weights = store + "\\blobs\\sha256-" + blob
        let manifest = store + "\\manifests\\registry.ollama.ai\\library\\one\\latest"
        try file(manifest, text: "{\"schemaVersion\": 2, \"layers\": [{\"digest\": \"sha256:\(blob)\", \"mediaType\": \"application/vnd.ollama.image.model\"}]}")
        try file(weights, bytes: 500)
        let row = try #require(try rows(.aiModels).first)
        let held = try hold(weights)
        let failure = DiskFolders.moveToRecycleBin([row], places, now: now).first
        CloseHandle(held)
        if case .refused(.held)? = failure?.problems.first {} else { Issue.record("held: \(String(describing: failure))") }
        #expect(failure?.partly == false && fm.fileExists(atPath: manifest) && fm.fileExists(atPath: weights))
        #expect(DiskFolders.moveToRecycleBin([row], places, now: now).isEmpty && !fm.fileExists(atPath: manifest) && !fm.fileExists(atPath: weights), "let go: it goes whole")
    }

    /// B17: he moved an emulator to another drive; the old folder's row took the `.ini` that lists the living one along.
    @Test func theIniOfAnEmulatorHeMovedStays() throws {
        defer { clean() }
        let avd = places.home + "\\.android\\avd", folder = avd + "\\Pixel_9.avd", ini = avd + "\\Pixel_9.ini"
        try file(folder + "\\config.ini", bytes: 30)
        try file(ini, text: "path=" + folder.uppercased() + "\n")
        #expect(try rows(.androidEmulators).first?.paths == [folder, ini], "its own, however it is written")
        let before = try #require(try rows(.androidEmulators).first)
        try file(ini, text: "path=D:\\avd\\Pixel_9.avd\n")
        #expect(DiskFolders.removeEmulator(before, places, processes: { [] }).problem == .touchedSinceTheScan(ini) && fm.fileExists(atPath: folder), "moved since the scan")
        let row = try #require(try rows(.androidEmulators).first)
        #expect(row.paths == [folder])
        #expect(DiskFolders.removeEmulator(row, places, processes: { [] }).went == 1 && !fm.fileExists(atPath: folder) && fm.fileExists(atPath: ini))
    }
}
