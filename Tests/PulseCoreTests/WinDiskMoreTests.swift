import Foundation
import Testing
@testable import PulseCore

/// T176 (the Mac's T129, T134, T135, dc90e077): Unreal's crash folders, Zen, the Launcher's vault and engine list,
/// developer tool caches and Android images on Windows - which paths may go, who holds a row, what a scan ticks.
@Suite struct WinDiskMoreTests {
    let local = "C:\\Users\\me\\AppData\\Local"
    let home = "C:\\Users\\me"
    let programData = "C:\\ProgramData"
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func removable(_ path: String, resolved: String? = nil, programData: String? = nil) -> Bool {
        WinDiskRules.isRemovable(path, resolved: resolved ?? path, local: local, home: home, programData: programData)
    }

    /// T179 (the Mac's T140): only `<AVDs>\<id>.avd` and its `<id>.ini` may be deleted, compared without case.
    @Test func onlyAnEmulatorsOwnFolderAndItsIniMayGo() throws {
        let avds = home + "\\.android\\avd"
        let paths = try #require(WinDiskRules.avdPaths(avds + "\\Pixel_9.avd", home: home))
        #expect(paths.folder == avds + "\\Pixel_9.avd" && paths.ini == avds + "\\Pixel_9.ini")
        #expect(WinDiskRules.avdPaths("C:\\USERS\\ME\\.ANDROID\\AVD\\Fold.AVD", home: home)?.ini == avds + "\\Fold.ini")
        // `x\Pixel_9.avd` ends in .avd: only the one-level rule refuses it (its .ini would be read as `x\Pixel_9.ini`).
        for refused in [avds + "\\Pixel_9.avd\\data", avds + "\\x\\Pixel_9.avd", avds + "\\.avd", avds + "\\.hidden.avd", avds + "\\Pixel_9",
                        avds + "\\Pixel_9.avd.", home + "\\elsewhere\\Pixel_9.avd", "D:\\avd\\Pixel_9.avd", avds] {
            #expect(WinDiskRules.avdPaths(refused, home: home) == nil, "\(refused) may be deleted")
        }
    }

    @Test func anEmulatorIsFoundByItsIdInItsArgumentsWithoutCase() {
        let sdk = local + "\\Android\\Sdk\\emulator"
        #expect(WinDiskRules.mayBeEmulator(sdk + "\\emulator.exe"))
        #expect(WinDiskRules.mayBeEmulator(sdk + "\\qemu\\windows-x86_64\\qemu-system-x86_64.exe"))
        #expect(WinDiskRules.mayBeEmulator("D:\\tools\\qemu-system-aarch64.exe"))
        #expect(!WinDiskRules.mayBeEmulator(local + "\\Programs\\Android Studio\\bin\\studio64.exe"))
        #expect(WinDiskRules.runsEmulator("Pixel_9", args: ["emulator.exe", "-avd", "pixel_9", "-no-snapshot"]))
        #expect(WinDiskRules.runsEmulator("Pixel_9", args: ["emulator.exe", "@Pixel_9"]))
        #expect(!WinDiskRules.runsEmulator("Pixel_9", args: ["emulator.exe", "-avd", "Pixel_9_2"]))
        #expect(!WinDiskRules.runsEmulator("Pixel_9", args: ["emulator.exe", "Pixel_9"]))
    }

    /// An emulator holds its installed apps and sign-ins: never ticked, whatever its use, and deleted for good.
    @Test func anEmulatorIsNeverTickedAndGoesForGood() {
        #expect(WinDiskCategory.androidEmulators.permanent && !WinDiskCategory.androidEmulators.tickedByDefault)
        for fact: DiskUseFact in [.started(now.addingTimeInterval(-400 * 86_400)), .neverStarted(now.addingTimeInterval(-90 * 86_400))] {
            #expect(!WinDiskRules.ticked(.androidEmulators, use: DiskUse(fact, now: now)))
        }
    }

    @Test func anEngineVersionsCrashReportIsRemovableAndNothingElseOfItsFolder() {
        let crashes = local + "\\UnrealEngine\\5.5\\Saved\\Crashes"
        #expect(WinDiskRules.engineCrashes(of: crashes + "\\UECC-Windows-1_0000", local: local) == crashes)
        #expect(removable(crashes + "\\UECC-Windows-1_0000"))
        #expect(removable(crashes + "\\UECC-Windows-1_0000\\minidump.dmp"))
        #expect(!removable(crashes))
        #expect(!removable(local + "\\UnrealEngine\\5.5\\Saved\\Config\\x.ini"))
        #expect(!removable(local + "\\UnrealEngine\\5.5\\Saved"))
        // A link in the crash folder that leads to the version's settings is outside it.
        #expect(!removable(crashes + "\\link", resolved: local + "\\UnrealEngine\\5.5\\Saved\\Config"))
        #expect(WinDiskRules.engineCrashes(of: local + "\\Other\\x", local: local) == nil)
        #expect(removable(local + "\\EpicGamesLauncher\\Saved\\Crashes\\UECC-Windows-2_0000"))
    }

    @Test func zenIsAnUnrealCacheHeldByItsServerAndTheEditor() {
        let zen = local + "\\UnrealEngine\\Common\\Zen\\Data"
        #expect(WinDiskRules.roots(local: local, home: home).contains { $0.category == .unrealDDC && $0.path == zen })
        #expect(removable(zen + "\\cas"))
        #expect(!removable(local + "\\UnrealEngine\\Common\\Zen\\Install\\zenserver.exe"))
        #expect(WinDiskRules.holders(.unrealDDC, root: zen) == ["zenserver", "unrealeditor"])
        #expect(WinDiskRules.holders(.unrealDDC, root: local + "\\UnrealEngine\\Common\\DerivedDataCache") == ["unrealeditor"])
        #expect(WinDiskRules.useFact(.unrealDDC, root: zen, newest: now, running: ["zenserver"]) == .running("zenserver"))
        #expect(WinDiskRules.useFact(.unrealDDC, root: zen, newest: now, running: ["chrome"]) == .used(now))
    }

    @Test func theVaultIsARootOnlyWithProgramDataAndAScanNeverTicksIt() {
        let vault = programData + "\\Epic\\EpicGamesLauncher\\VaultCache"
        #expect(removable(vault + "\\FabLibrary", programData: programData))
        #expect(!removable(vault + "\\FabLibrary"))
        #expect(!removable(programData + "\\Epic\\UnrealEngineLauncher\\LauncherInstalled.dat", programData: programData))
        #expect(WinDiskRules.askedFirst(vault.uppercased(), programData: programData))
        #expect(!WinDiskRules.askedFirst(home + "\\.gradle\\caches", programData: programData))
        #expect(WinDiskRules.holders(.devCaches, root: vault) == ["epicgameslauncher"])
        #expect(WinDiskRules.holders(.devCaches, root: home + "\\.gradle\\caches").isEmpty)
    }

    @Test func eachDeveloperToolCacheIsARootNamedByItsToolAndGosModulesAreNot() {
        let roots = WinDiskRules.devCacheRoots(local: local, home: home, programData: programData)
        for r in roots { #expect(removable(r.path + "\\x", programData: programData), "\(r.path)") }
        #expect(roots.first { $0.path == home + "\\.gradle\\caches" }?.tool == "Gradle")
        #expect(!removable(home + "\\go\\pkg\\mod\\x"))
        #expect(!removable(home + "\\.nuget\\packages\\x"))
        #expect(!removable(home + "\\.cargo\\bin\\cargo.exe"))
        #expect(WinDiskRules.devCacheTools == ["Gradle", "Cargo", "Go", "Yarn", "pnpm", "node-gyp", "NuGet", "Epic Games Launcher"])
    }

    /// T308 (the Mac's T300): a file for each test process Gradle ever started goes with its folder, as one thing.
    @Test func gradlesTemporaryFolderMayGoItselfAndNothingBesideIt() {
        let temp = WinDiskRules.gradleTemp(home: home)
        #expect(temp == home + "\\.gradle\\.tmp" && removable(temp) && removable(temp.uppercased()))
        for other in [temp + "\\a", temp + "\\", temp + "2", home + "\\.gradle", home + "\\.gradle\\daemon"] { #expect(!removable(other), "\(other)") }
        for elsewhere in [home + "\\Documents", home + "\\.gradle\\caches", temp + "\\a"] { #expect(!removable(temp, resolved: elsewhere), "a junction to \(elsewhere)") }
        let offered = WinDiskRules.offered(local: local, home: home)
        #expect(offered.last == temp && offered.dropLast() == WinDiskRules.roots(local: local, home: home).map(\.path)[...])
    }

    /// T359 (the Mac's T339): files of up to 2.5 GB that killed emulators leave, each a row's own path.
    @Test func aFileOfAKilledEmulatorMayGoAndNotItsPlace() {
        let temp = WinDiskRules.emulatorTemp(local: local)
        #expect(temp == local + "\\Temp\\AndroidEmulator" && removable(temp + "\\TMP4A2C.tmp") && removable(temp.uppercased() + "\\TMP4A2C.TMP"))
        for other in [temp, temp + "\\", temp + "\\emu-crash.db\\a", temp + "2\\..\\AndroidEmulator\\a"] { #expect(!removable(other), "\(other)") }
        for elsewhere in [home + "\\Documents\\a", temp + "\\b", temp] { #expect(!removable(temp + "\\a", resolved: elsewhere), "a link to \(elsewhere)") }
        #expect(WinDiskRules.tempIsKept("AndroidEmulator") && !WinDiskRules.tempOffered(name: "AndroidEmulator", newestChange: .distantPast, now: Date()), "not once more as an entry of Temp's")
    }

    @Test func anEngineIsAUEEntryAtAPlainFolderAndItsPluginsAreNot() throws {
        let json = """
        {"InstallationList": [
          {"InstallLocation": "C:\\\\Program Files\\\\Epic Games\\\\UE_5.8", "AppName": "FabPlugin_5.8"},
          {"InstallLocation": "C:\\\\Program Files\\\\Epic Games\\\\UE_5.8", "AppName": "UE_5.8"},
          {"InstallLocation": "C:\\\\", "AppName": "UE_5.1"},
          {"InstallLocation": "C:\\\\Epic", "AppName": "UE_5.2"},
          {"InstallLocation": "C:\\\\Games\\\\Fortnite", "AppName": "Fortnite"}
        ], "Other": 1}
        """
        let installs = WinDiskRules.engineInstalls(launcherJSON: Data(json.utf8), home: "C:\\Users\\me")
        #expect(installs == [DiskRules.EngineInstall(location: "C:\\Program Files\\Epic Games\\UE_5.8", version: "5.8")])
        #expect(WinDiskRules.engineInstalls(launcherJSON: Data("not json".utf8), home: "C:\\Users\\me").isEmpty)

        let without = try #require(WinDiskRules.launcherInstalled(Data(json.utf8), without: "c:\\program files\\epic games\\ue_5.8"))
        let root = try #require(try JSONSerialization.jsonObject(with: without) as? [String: Any])
        let left = try #require(root["InstallationList"] as? [[String: Any]]).compactMap { $0["AppName"] as? String }
        #expect(left == ["UE_5.1", "UE_5.2", "Fortnite"])
        #expect(root["Other"] as? Int == 1)
    }

    @Test func aProgramRunsFromAnEngineOnlyInsideItsFolder() {
        let engine = "C:\\Program Files\\Epic Games\\UE_5.8"
        #expect(WinDiskRules.runsFrom(engine, programPath: "c:\\program files\\epic games\\ue_5.8\\Engine\\Binaries\\Win64\\UnrealEditor.exe"))
        #expect(!WinDiskRules.runsFrom(engine, programPath: "C:\\Program Files\\Epic Games\\UE_5.8b\\UnrealEditor.exe"))
        #expect(!WinDiskRules.runsFrom(engine, programPath: ""))
    }

    @Test func anEmulatorsImageReadsWithWindowsSeparatorsFromEitherKind() {
        #expect(WinDiskRules.avdImage(config: "image.sysdir.1=system-images\\android-34\\google_apis\\x86_64\\\n")
                == "system-images\\android-34\\google_apis\\x86_64")
        #expect(WinDiskRules.avdImage(config: "image.sysdir.1 = system-images/android-35/default/x86_64/") == "system-images\\android-35\\default\\x86_64")
        #expect(WinDiskRules.avdImage(config: "hw.ramSize=2048") == nil)
        #expect(WinDiskRules.avdFolders(ini: "path.rel=avd/Pixel.avd\npath=D:/Big/Pixel.avd\n", bases: [home + "\\.android"]) == ["D:\\Big\\Pixel.avd", home + "\\.android\\avd\\Pixel.avd"], "the whole path first")
        #expect(WinDiskRules.avdFolders(ini: "target=android-35\npath.rel=avd\\Pixel.avd\n", bases: ["E:\\a", home + "\\.android"]) == ["E:\\a\\avd\\Pixel.avd"] + [home + "\\.android\\avd\\Pixel.avd"])
        #expect(WinDiskRules.avdFolders(ini: "target=android-35\n", bases: [home]).isEmpty)
        #expect(WinDiskRules.avdFolders(ini: "path=/Users/me/.android/avd/P.avd\n", bases: [home]).isEmpty, "a Mac's path is no place here (T254)")
        #expect(WinDiskRules.avdFolders(ini: "path=//server/avd/P.avd\n", bases: []) == ["\\\\server\\avd\\P.avd"])
    }

    /// T254: each variable by the folder it stands for, whatever its case, quotes and slashes; one that names no folder here is said so. A HOME that is no path
    /// of Windows' is passed over, one on another computer is not: the emulator goes there, and what lies there nobody can say (T257).
    @Test func eachVariableNamesItsPlaceForTheEmulators() {
        let own = home + "\\.android\\avd"
        func folders(_ name: String, _ value: String) -> WinDiskRules.AndroidFolders { WinDiskRules.androidFolders(home: home, variables: [.init(name: name, value: value)]) }
        #expect(WinDiskRules.androidFolders(home: home, variables: []) == .init(avds: [own], bases: [home + "\\.android"]))
        #expect(folders("Android_Avd_Home", " \"D:/A/avd/\" ") == .init(avds: [own, "D:\\A\\avd"], bases: ["D:\\A", home + "\\.android"], named: ["D:\\A\\avd"]))
        #expect(folders("ANDROID_EMULATOR_HOME", "D:\\A").avds == [own, "D:\\A\\avd"])
        for name in ["ANDROID_USER_HOME", "ANDROID_PREFS_ROOT", "ANDROID_SDK_HOME"] { #expect(folders(name, "D:\\").avds == [own, "D:\\avd", "D:\\.android\\avd"], "\(name)") }
        #expect(folders("HOME", "D:\\A") == .init(avds: [own, "D:\\A\\.android\\avd"], bases: ["D:\\A\\.android", home + "\\.android"]))
        for (value, home) in [("\\\\server\\avd", true), ("avd", false), ("D:avd", false), ("/c/Users/me", false)] {
            #expect(folders("ANDROID_AVD_HOME", value).isElsewhere && folders("HOME", value).isElsewhere == home, "\(value)")
        }
        #expect(folders("ANDROID_AVD_HOME", "  ") == folders("PATH", "D:\\A") && !folders("ANDROID_AVD_HOME", "").isElsewhere)
    }

    /// T254: any emulator at all, and one Windows shows by its name alone.
    @Test func anEmulatorIsKnownWhicheverItIsAndByItsName() {
        #expect(WinDiskRules.runsAnEmulator(args: ["emulator.exe", "-AVD", "P"]) && WinDiskRules.runsAnEmulator(args: ["@P"]) && !WinDiskRules.runsAnEmulator(args: ["emulator.exe", "-list-avds"]))
        #expect(["Emulator.exe", "qemu-system-x86_64-headless.exe"].allSatisfy(WinDiskRules.isNamedLikeAnEmulator) && !WinDiskRules.isNamedLikeAnEmulator("dolphin-emulator.exe"))
    }

    @Test func anImageIsUnusedOnlyWhenEveryEmulatorWasRead() {
        let sdk = local + "\\Android\\Sdk"
        let image = sdk + "\\system-images\\android-34\\google_apis\\x86_64"
        let users = WinDiskRules.imageUsers(sdk: sdk, emulators: [("Pixel 9", "system-images\\android-34\\google_apis\\x86_64"),
                                                                ("Fold", "system-images\\android-34\\google_apis\\x86_64")])
        #expect(WinDiskRules.imageFact(image.uppercased(), users: users, allRead: true) == .emulatorsUseIt(["Fold", "Pixel 9"]))
        let other = sdk + "\\system-images\\android-30\\default\\x86"
        #expect(WinDiskRules.imageFact(other, users: users, allRead: true) == .noEmulatorUsesIt)
        #expect(WinDiskRules.imageFact(other, users: users, allRead: false) == nil)
        #expect(removable(image))
        #expect(!removable(sdk + "\\platform-tools\\adb.exe"))
    }

    @Test func theLaterKindsTickWhenUnusedButTheWeeklyCacheIdeaKeepsItsSix() {
        let unused = DiskUse(.used(now.addingTimeInterval(-40 * 86_400)), now: now)
        for c in [WinDiskCategory.devCaches, .androidImages, .unrealEngines, .crashReports] {
            #expect(WinDiskRules.ticked(c, use: unused), "\(c)")
            #expect(!WinDiskRules.ticked(c, use: DiskUse(.used(now), now: now)), "\(c)")
            #expect(!c.isRebuiltCache, "\(c)")
        }
        #expect(!WinDiskRules.ticked(.unrealEngines, use: DiskUse(.projectsUseIt(["Sinew"]), now: now)))
        #expect(WinDiskRules.ticked(.androidImages, use: DiskUse(.noEmulatorUsesIt, now: now)))
        let engine = WinDiskItem(category: .unrealEngines, label: "Unreal Engine 5.8", paths: ["C:\\E\\UE_5.8"], bytes: 50, ticked: true)
        let pip = WinDiskItem(category: .pip, label: "pip", paths: ["C:\\p\\x"], bytes: 7, ticked: true)
        let record = DiskScanRecord(windows: [WinDiskGroup(category: .unrealEngines, items: [engine]),
                                              WinDiskGroup(category: .pip, items: [pip])], isTicked: { _ in true }, at: 0)
        #expect(record.tickedBytes == 7)
    }
}
