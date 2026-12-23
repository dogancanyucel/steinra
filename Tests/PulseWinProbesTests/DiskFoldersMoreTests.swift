import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T176 on a made-up home, local and ProgramData in a throwaway folder: crash folders per engine version, developer
/// tool caches named by their tool, Zen held by its server, Android images and their emulators, engine versions and
/// their projects, and an engine's removal with the Launcher's list.
@Suite struct DiskFoldersMoreTests {
    let base: String
    let places: DiskFolders.Places
    let fm = FileManager.default
    let now = Date()

    init() throws {
        let b = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-disk-more-" + UUID().uuidString
        base = b.hasSuffix("\\") ? String(b.dropLast()) : b
        places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home", programData: base + "\\ProgramData")
    }

    func file(_ path: String, bytes: Int = 10, daysOld: Double? = nil, text: String? = nil) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (text.map { Data($0.utf8) } ?? Data(count: bytes)).write(to: URL(fileURLWithPath: path))
        if let daysOld { try fm.setAttributes([.modificationDate: now.addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: path) }
    }

    func clean() { try? fm.removeItem(atPath: base) }

    /// Dates a folder and everything in it `days` back: the walk reads each folder's own write time too, and making a
    /// file inside stamps its folders with now.
    func ageTree(_ root: String, _ days: Double) throws {
        let date = now.addingTimeInterval(-days * 86_400)
        for rel in try fm.subpathsOfDirectory(atPath: root) {
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: root + "\\" + rel.replacingOccurrences(of: "/", with: "\\"))
        }
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: root)
    }

    func group(_ c: WinDiskCategory, running: Set<String> = [], programPaths: [String]? = []) throws -> WinDiskGroup {
        try #require(DiskFolders.scan(places, running: running, programPaths: programPaths, now: now, categories: [c]).first)
    }

    @Test func eachEngineVersionsCrashFolderAndTheLaunchersAreARowTickedWhenOld() throws {
        defer { clean() }
        let unreal = places.local + "\\UnrealEngine"
        try file(unreal + "\\5.5\\Saved\\Crashes\\UECC-Windows-A_0000\\minidump.dmp", bytes: 300, daysOld: 40)
        try file(unreal + "\\5.8\\Saved\\Crashes\\UECC-Windows-B_0000\\log.txt", bytes: 20, daysOld: 1)
        try file(unreal + "\\5.4\\Saved\\Config\\Engine.ini")
        try file(unreal + "\\XmlConfigCache.bin")
        try file(places.local + "\\EpicGamesLauncher\\Saved\\Crashes\\UECC-Windows-C_0000\\x.dmp", bytes: 5, daysOld: 30)
        try ageTree(unreal + "\\5.5\\Saved\\Crashes\\UECC-Windows-A_0000", 40)
        try ageTree(places.local + "\\EpicGamesLauncher\\Saved\\Crashes\\UECC-Windows-C_0000", 30)
        let g = try group(.crashReports)
        #expect(g.items.count == 3)
        let five = try #require(g.items.first { $0.label == .plain("%LOCALAPPDATA%\\UnrealEngine\\5.5\\Saved\\Crashes") })
        #expect(five.bytes == 300)
        #expect(five.ticked)
        #expect(five.paths == [unreal + "\\5.5\\Saved\\Crashes\\UECC-Windows-A_0000"])
        let eight = try #require(g.items.first { $0.label == .plain("%LOCALAPPDATA%\\UnrealEngine\\5.8\\Saved\\Crashes") })
        #expect(!eight.ticked)
        #expect(g.items.contains { $0.label == .plain("%LOCALAPPDATA%\\EpicGamesLauncher\\Saved\\Crashes") && $0.ticked })
    }

    @Test func noCrashFolderSaysNoCrashReports() throws {
        defer { clean() }
        try file(places.local + "\\UnrealEngine\\5.4\\Saved\\Config\\Engine.ini")
        #expect(try group(.crashReports).note == .noCrashReports)
    }

    @Test func developerCachesAreNamedByTheirToolAndTheVaultIsNeverTicked() throws {
        defer { clean() }
        try file(places.home + "\\.gradle\\caches\\modules-2\\x.jar", bytes: 400, daysOld: 60)
        try file(places.programData! + "\\Epic\\EpicGamesLauncher\\VaultCache\\FabLibrary\\listings_v1.db", bytes: 50, daysOld: 60)
        try ageTree(places.home + "\\.gradle\\caches\\modules-2", 60)
        try ageTree(places.programData! + "\\Epic\\EpicGamesLauncher\\VaultCache\\FabLibrary", 60)
        let g = try group(.devCaches)
        let gradle = try #require(g.items.first { $0.label == .plain("Gradle · %USERPROFILE%\\.gradle\\caches") })
        #expect(gradle.ticked)
        #expect(gradle.bytes == 400)
        let vault = try #require(g.items.first { $0.label == .plain("Epic Games Launcher · %PROGRAMDATA%\\Epic\\EpicGamesLauncher\\VaultCache") })
        #expect(vault.use.state != .inUse)
        #expect(!vault.ticked)
        // While the Launcher runs its vault is in use, named as people know it.
        let running = try group(.devCaches, running: ["epicgameslauncher"])
        #expect(running.items.first { $0.paths.first?.contains("VaultCache") == true }?.use.fact == .running("epicgameslauncher"))
        #expect(running.note == .programOpen("epicgameslauncher"))
    }

    @Test func zenIsHeldByItsServerAndSaysSo() throws {
        defer { clean() }
        try file(places.local + "\\UnrealEngine\\Common\\Zen\\Data\\cas\\x", bytes: 70, daysOld: 60)
        let g = try group(.unrealDDC, running: ["zenserver"])
        let zen = try #require(g.items.first)
        #expect(zen.label == .plain("%LOCALAPPDATA%\\UnrealEngine\\Common\\Zen\\Data"))
        #expect(zen.use.fact == .running("zenserver"))
        #expect(!zen.ticked)
        #expect(g.note == .programOpen("zenserver"))
    }

    @Test func anImageIsInUseWhileAnEmulatorNamesItAndLeftOverWhenNoneDoes() throws {
        defer { clean() }
        let images = places.local + "\\Android\\Sdk\\system-images"
        try file(images + "\\android-34\\google_apis\\x86_64\\system.img", bytes: 900)
        try file(images + "\\android-30\\default\\x86\\system.img", bytes: 100)
        let avd = places.home + "\\.android\\avd"
        try file(avd + "\\Pixel_9.ini", text: "path=" + avd + "\\Pixel_9.avd\n")
        try file(avd + "\\Pixel_9.avd\\config.ini", text: "image.sysdir.1=system-images\\android-34\\google_apis\\x86_64\\\n")
        let g = try group(.androidImages)
        let used = try #require(g.items.first { $0.label == .plain("android-34 · google_apis · x86_64") })
        #expect(used.use.fact == .emulatorsUseIt(["Pixel 9"]))
        #expect(!used.ticked)
        #expect(used.bytes == 900)
        let left = try #require(g.items.first { $0.label == .plain("android-30 · default · x86") })
        #expect(left.use.fact == .noEmulatorUsesIt)
        #expect(left.ticked)
        // An emulator that cannot be read may name the other image: unknown, never unused.
        try file(avd + "\\Broken.ini", text: "path=" + avd + "\\Missing.avd\n")
        #expect(try group(.androidImages).items.first { $0.paths == left.paths }?.use.fact == nil)
    }

    // MARK: T179 Android emulators

    /// Two emulators as Android Studio leaves them: Pixel_9 started 40 days ago, Fold never started.
    func emulators() throws -> (avd: String, pixel: String, fold: String) {
        let avd = places.home + "\\.android\\avd"
        let pixel = avd + "\\Pixel_9.avd", fold = avd + "\\Fold.avd"
        try file(avd + "\\Pixel_9.ini", text: "path=" + pixel + "\n")
        try file(pixel + "\\config.ini", text: "avd.ini.displayname=Pixel 9 Pro\nimage.sysdir.1=system-images\\android-34\\\n")
        try file(pixel + "\\userdata-qemu.img", bytes: 700)
        try file(pixel + "\\emu-launch-params.txt", daysOld: 40)
        try file(pixel + "\\hardware-qemu.ini", daysOld: 41)
        try file(avd + "\\Fold.ini", text: "path=" + fold + "\n")
        try file(fold + "\\config.ini", text: "image.sysdir.1=system-images\\android-35\\\n")
        return (avd, pixel, fold)
    }

    @Test func eachEmulatorIsARowNamedAndDatedAsAndroidStudioLeftIt() throws {
        defer { clean() }
        let (avd, pixel, fold) = try emulators()
        let g = DiskFolders.androidEmulators(places, processes: [], now: now)
        #expect(g.items.count == 2 && g.note == nil)
        let p = try #require(g.items.first { $0.label == .plain("Pixel 9 Pro") })
        #expect(p.paths == [pixel, avd + "\\Pixel_9.ini"])
        #expect((p.bytes ?? 0) >= 700)
        guard case .started(let last)? = p.use.fact else { Issue.record("not dated by its last start: \(String(describing: p.use.fact))"); return }
        #expect(abs(last.timeIntervalSince(now.addingTimeInterval(-40 * 86_400))) < 60, "not the newer of the two launch files")
        let f = try #require(g.items.first { $0.label == .plain("Fold") }, "the id stands in for a missing display name")
        guard case .neverStarted? = f.use.fact else { Issue.record("Fold: \(String(describing: f.use.fact))"); return }
        #expect(f.paths == [fold, avd + "\\Fold.ini"])
        #expect(g.items.allSatisfy { !$0.ticked }, "a scan ticked an emulator")
    }

    @Test func aRunningEmulatorIsInUseAndAnUnreadListKnowsNothing() throws {
        defer { clean() }
        _ = try emulators()
        let qemu = AIModels.RunningCommand(path: places.local + "\\Android\\Sdk\\emulator\\qemu\\qemu-system-x86_64.exe",
                                           args: ["qemu-system-x86_64.exe", "-avd", "pixel_9"])
        let running = DiskFolders.androidEmulators(places, processes: [qemu], now: now)
        #expect(running.items.first { $0.label == .plain("Pixel 9 Pro") }?.use.fact == .running("Android Emulator"))
        guard case .neverStarted? = running.items.first(where: { $0.label == .plain("Fold") })?.use.fact else {
            Issue.record("Fold taken for running"); return
        }
        #expect(DiskFolders.androidEmulators(places, processes: nil, now: now).items.allSatisfy { $0.use.fact == nil })
    }

    @Test func noEmulatorFolderSaysSo() throws {
        defer { clean() }
        #expect(DiskFolders.androidEmulators(places, processes: [], now: now).note == .noEmulators)
        try file(places.home + "\\.android\\avd\\Old.ini", text: "path=D:\\avd\\Old.avd\n")
        #expect(DiskFolders.androidEmulators(places, processes: [], now: now).note == .noEmulators,
                "an emulator kept elsewhere is listed")
    }

    @Test func anEmulatorIsDeletedForGoodOnlyWhileNothingRunsIt() throws {
        defer { clean() }
        let (avd, pixel, _) = try emulators()
        let row = try #require(DiskFolders.androidEmulators(places, processes: [], now: now).items.first { $0.label == .plain("Pixel 9 Pro") })
        let qemu = AIModels.RunningCommand(path: "x", args: ["-avd", "Pixel_9"])
        #expect(DiskFolders.moveToRecycleBin([row], places, emulators: { [qemu] }).first?.problems == [.refused(.appRunning("Android Emulator"))])
        #expect(DiskFolders.moveToRecycleBin([row], places, emulators: { nil }).first?.problems == [.refused(.processesUnread)])
        #expect(fm.fileExists(atPath: pixel + "\\userdata-qemu.img"), "a refusal deleted something")
        // Paths the scan never made for this emulator: another folder, or the AVD folder's parent.
        for paths in [[pixel, places.home + "\\Documents"], [avd], [pixel + "\\userdata-qemu.img"]] {
            let forged = WinDiskItem(category: .androidEmulators, label: row.label, paths: paths, bytes: 1, ticked: true)
            #expect(DiskFolders.moveToRecycleBin([forged], places, emulators: { [] }).first?.problems == [.outsideTheSafeFolders(paths[0])])
        }
        #expect(DiskFolders.moveToRecycleBin([row], places, emulators: { [] }).isEmpty)
        #expect(!fm.fileExists(atPath: pixel) && !fm.fileExists(atPath: avd + "\\Pixel_9.ini"))
        #expect(!TestRecycleBin.items().contains { $0.original.lowercased().hasPrefix(pixel.lowercased()) }, "it went to the Recycle Bin")
        #expect(fm.fileExists(atPath: avd + "\\Fold.ini"), "the other emulator went too")
    }

    /// The shell's delete removes a junction inside the folder as a link, never what it points to.
    @Test func aJunctionInsideAnEmulatorIsRemovedAsALinkOnly() throws {
        defer { clean() }
        let (_, pixel, _) = try emulators()
        let outside = places.home + "\\Documents"
        try file(outside + "\\precious.docx", bytes: 9000)
        let mklink = Process()
        mklink.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        mklink.arguments = ["/c", "mklink", "/J", pixel + "\\link", outside]
        mklink.standardOutput = FileHandle.nullDevice
        try mklink.run(); mklink.waitUntilExit()
        try #require(mklink.terminationStatus == 0, "mklink /J made no junction")
        let row = try #require(DiskFolders.androidEmulators(places, processes: [], now: now).items.first { $0.paths.first == pixel })
        #expect(row.bytes.map { $0 < 9000 } ?? false, "the walk counted the junction's target")
        #expect(DiskFolders.moveToRecycleBin([row], places, emulators: { [] }).isEmpty)
        #expect(!fm.fileExists(atPath: pixel))
        #expect(fm.fileExists(atPath: outside + "\\precious.docx"), "the junction's target was deleted")
    }

    @Test func noSdkIsNothingToOffer() throws {
        defer { clean() }
        #expect(try group(.androidImages).note == .nothingCached)
    }

    func launcher(_ engine: String) throws {
        let json = "{\"InstallationList\": [{\"InstallLocation\": \"\(engine.replacingOccurrences(of: "\\", with: "\\\\"))\", \"AppName\": \"UE_5.8\"},"
            + "{\"InstallLocation\": \"\(engine.replacingOccurrences(of: "\\", with: "\\\\"))\", \"AppName\": \"FabPlugin_5.8\"},"
            + "{\"InstallLocation\": \"C:\\\\Games\\\\Other\", \"AppName\": \"Other\"}]}"
        try file(places.programData! + "\\Epic\\UnrealEngineLauncher\\LauncherInstalled.dat", text: json)
        try file(engine + "\\" + WinDiskRules.engineMarker, bytes: 0)  // every real engine holds it; empty, so sizes stay
    }

    /// T202 (G2-2): the Launcher's list is a file any program running as the owner can write. An entry naming the home
    /// folder, Documents, or a folder that holds no engine is no row and is never recycled.
    @Test func aListedFolderThatIsNoEngineIsNeitherOfferedNorRemoved() throws {
        // Purged by this folder's unique name: with the rule broken, the test's own home went to the real bin (red check).
        defer { clean(); TestRecycleBin.purge(containing: (base as NSString).lastPathComponent) }
        let documents = places.home + "\\Documents"
        try file(documents + "\\thesis.docx", bytes: 9000)
        let notAnEngine = base + "\\PF\\Epic Games\\UE_5.4"
        try file(notAnEngine + "\\photos.zip", bytes: 9000)
        for folder in [places.home, documents, notAnEngine] {
            let json = "{\"InstallationList\": [{\"InstallLocation\": \"\(folder.replacingOccurrences(of: "\\", with: "\\\\"))\", \"AppName\": \"UE_5.4\"}]}"
            try file(places.programData! + "\\Epic\\UnrealEngineLauncher\\LauncherInstalled.dat", text: json)
            #expect(DiskFolders.unrealEngines(places, programPaths: [], now: now).items.isEmpty, "\(folder) offered as an engine")
            let item = WinDiskItem(category: .unrealEngines, label: "Unreal Engine 5.4", paths: [folder], bytes: 9000, ticked: true)
            #expect(DiskFolders.removeEngine(item, places, programs: { [] }).problem == .outsideTheSafeFolders(folder))
        }
        #expect(fm.fileExists(atPath: documents + "\\thesis.docx") && fm.fileExists(atPath: notAnEngine + "\\photos.zip"))
    }

    @Test func anEngineIsInUseWhileAProjectNamesItOrAProgramRunsFromIt() throws {
        defer { clean() }
        let engine = base + "\\PF\\Epic Games\\UE_5.8"
        try file(engine + "\\Engine\\Binaries\\Win64\\UnrealEditor.exe", bytes: 1000)
        try launcher(engine)
        try file(places.local + "\\UnrealEngine\\5.8\\Saved\\Config\\x.ini", daysOld: 50)
        try ageTree(places.local + "\\UnrealEngine\\5.8", 50)
        var g = try group(.unrealEngines)
        let row = try #require(g.items.first)
        #expect(row.label == .plain("Unreal Engine 5.8"))
        #expect(row.paths == [engine])
        #expect(row.bytes == 1000)
        #expect(row.ticked, "no project, its data unwritten for 50 days")
        // No process list: unknown, never unused.
        g = try group(.unrealEngines, programPaths: nil)
        #expect(g.items.first?.use.state == .unknown)
        g = try group(.unrealEngines, programPaths: [engine + "\\Engine\\Binaries\\Win64\\UnrealEditor.exe"])
        #expect(g.items.first?.use.fact == .running("unrealeditor"))
        try file(places.home + "\\Desktop\\cairn\\Personal\\game\\Sinew\\Sinew.uproject", text: "{\"EngineAssociation\": \"5.8\"}")
        // A project's own Saved folder is not walked.
        try file(places.home + "\\Desktop\\cairn\\Personal\\game\\Sinew\\Saved\\Old\\Old.uproject", text: "{\"EngineAssociation\": \"5.8\"}")
        g = try group(.unrealEngines)
        #expect(g.items.first?.use.fact == .projectsUseIt(["Sinew"]))
        #expect(g.items.first?.ticked == false)
    }

    @Test func anEngineIsNotRemovedWhileUnrealOrTheLauncherRunsOrWhenTheListNoLongerNamesIt() throws {
        defer { clean() }
        let engine = base + "\\PF\\Epic Games\\UE_5.8"
        try file(engine + "\\x.txt")
        try launcher(engine)
        let item = WinDiskItem(category: .unrealEngines, label: "Unreal Engine 5.8", paths: [engine], bytes: 10, ticked: true)
        func program(_ name: String, _ path: String) -> WinProgram {
            WinProgram(name: name, path: path, pids: [1], bytes: 0, hasWindow: false, isForeground: false)
        }
        #expect(DiskFolders.removeEngine(item, places, programs: { [program("UnrealEditor.exe", "D:\\UE_5.7\\UnrealEditor.exe")] }).problem
                == .refused(.appRunning("Unreal Editor")))
        #expect(DiskFolders.removeEngine(item, places, programs: { [program("ShaderCompileWorker.exe", engine + "\\Engine\\x.exe")] }).problem
                == .refused(.appRunning("Unreal Editor")))
        #expect(DiskFolders.removeEngine(item, places, programs: { [program("EpicGamesLauncher.exe", "C:\\E\\EpicGamesLauncher.exe")] }).problem
                == .refused(.appRunning("Epic Games Launcher")))
        #expect(DiskFolders.removeEngine(item, places, programs: { nil }).problem == .refused(.processesUnread))
        let elsewhere = WinDiskItem(category: .unrealEngines, label: "x", paths: [base + "\\PF\\Epic Games"], bytes: 10, ticked: true)
        #expect(DiskFolders.removeEngine(elsewhere, places, programs: { [] }).problem == .outsideTheSafeFolders(base + "\\PF\\Epic Games"))
        #expect(fm.fileExists(atPath: engine + "\\x.txt"))
    }

    @Test func anEngineGoesToTheRecycleBinAndOffTheLaunchersList() throws {
        let id = "ZzBinProbe" + String(UUID().uuidString.prefix(8))
        let engine = base + "\\" + id + "\\UE_5.8"
        defer { clean(); TestRecycleBin.purge(containing: id) }
        try file(engine + "\\x.txt")
        try launcher(engine)
        let item = WinDiskItem(category: .unrealEngines, label: "Unreal Engine 5.8", paths: [engine], bytes: 10, ticked: true)
        #expect(DiskFolders.removeEngine(item, places, programs: { [] }).problem == nil)
        #expect(!fm.fileExists(atPath: engine))
        let list = try Data(contentsOf: URL(fileURLWithPath: places.programData! + "\\Epic\\UnrealEngineLauncher\\LauncherInstalled.dat"))
        #expect(WinDiskRules.engineInstalls(launcherJSON: list, home: places.home).isEmpty)
        #expect(String(decoding: list, as: UTF8.self).contains("Other"))
        #expect(TestRecycleBin.items().contains { $0.original.lowercased() == engine.lowercased() })
    }
}
