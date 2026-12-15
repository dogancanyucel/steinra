import Foundation
import Testing
@testable import PulseCore

/// T135: the rules of the four kinds added on 2026-12-15 - Android system images, Unreal Engine versions, developer tool
/// caches and other apps' caches. Pure: no disk.
@Suite struct DiskCleanMoreTests {
    let home = "/Users/x"

    @Test func anEmulatorsImageIsReadFromItsConfig() {
        let config = "avd.ini.encoding=UTF-8\nimage.sysdir.1=system-images/android-34/android-wear/arm64-v8a/\nhw.lcd.density=320\n"
        #expect(DiskRules.avdImage(config: config) == "system-images/android-34/android-wear/arm64-v8a")
        #expect(DiskRules.iniValue("path", in: "path=/Users/x/.android/avd/Pixel.avd\ntarget=android-35") == "/Users/x/.android/avd/Pixel.avd")
        #expect(DiskRules.iniValue("path", in: "path.rel=avd/Pixel.avd") == nil, "path.rel is another key")
        #expect(DiskRules.iniValue("path", in: "path=") == nil)
        #expect(DiskRules.avdImage(config: "hw.ramSize=2048") == nil)
    }

    /// A row says who holds it by the name a person knows: the app around a helper, else the executable; and an
    /// emulator without a display name reads as Android Studio shows its file name.
    @Test func theHolderAndTheEmulatorAreNamedAsPeopleSeeThem() {
        #expect(DiskRules.processName("/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper") == "Google Chrome")
        #expect(DiskRules.processName("/Users/x/Library/Application Support/Epic/UnrealEngine/Common/Zen/Install/zenserver") == "zenserver")
        #expect(DiskRules.avdName("Pixel_10_Pro_Fold") == "Pixel 10 Pro Fold")
    }

    static let launcher = """
    {"InstallationList": [
      {"InstallLocation": "/Users/Shared/Epic Games/UE_5.8", "AppName": "UE_5.8", "AppVersion": "5.8.3"},
      {"InstallLocation": "/Users/Shared/Epic Games/UE_5.8", "AppName": "FabPlugin_5.8", "AppVersion": "5.8.0"},
      {"InstallLocation": "/Users/Shared/Epic Games/UE_5.9", "AppName": "UE_5.9", "AppVersion": "5.9.0"},
      {"InstallLocation": "/", "AppName": "UE_bad"},
      {"InstallLocation": "/Users/Shared/Epic Games/UE_5.7/", "AppName": "UE_5.7"}
    ], "Other": 1}
    """

    @Test func theLauncherListNamesOnlyEnginesAtPlainPaths() {
        let installs = DiskRules.engineInstalls(launcherJSON: Data(Self.launcher.utf8))
        #expect(installs == [DiskRules.EngineInstall(location: "/Users/Shared/Epic Games/UE_5.8", version: "5.8"),
                             DiskRules.EngineInstall(location: "/Users/Shared/Epic Games/UE_5.9", version: "5.9")])
        #expect(DiskRules.engineInstalls(launcherJSON: Data("not json".utf8)).isEmpty)
    }

    /// Removing 5.8 takes the engine and its plugin off the Launcher's list and keeps every other entry and key.
    @Test func theLauncherListLosesTheEngineAndItsPluginsOnly() throws {
        let out = try #require(DiskRules.launcherInstalled(Data(Self.launcher.utf8), without: "/Users/Shared/Epic Games/UE_5.8"))
        let root = try #require(try JSONSerialization.jsonObject(with: out) as? [String: Any])
        let list = try #require(root["InstallationList"] as? [[String: Any]])
        #expect(list.compactMap { $0["AppName"] as? String } == ["UE_5.9", "UE_bad", "UE_5.7"])
        #expect(root["Other"] as? Int == 1)
        #expect(DiskRules.launcherInstalled(Data("[]".utf8), without: "/x") == nil)
    }

    @Test func aProjectNamesItsEngineVersion() {
        #expect(DiskRules.engineAssociation(uproject: Data(#"{"FileVersion": 3, "EngineAssociation": "5.9"}"#.utf8)) == "5.9")
        #expect(DiskRules.engineAssociation(uproject: Data(#"{"EngineAssociation": ""}"#.utf8)) == nil)
        #expect(DiskRules.engineAssociation(uproject: Data("x".utf8)) == nil)
    }

    /// Apple's folders, Steinra's own and the ones another section offers get no row of their own.
    @Test func onlyOtherAppsCacheFoldersGetARow() {
        for name in ["Google", "JetBrains", "Steam", "com.microsoft.VSCode", "com.epicgames.EpicGamesLauncher"] {
            #expect(DiskRules.isOtherAppCache(name, home: home), "\(name)")
        }
        for name in ["com.apple.python", "CloudKit", "GeoServices", "Homebrew", "pip", "org.blenderfoundation.blender",
                     "com.epicgames.UnrealEngine", "go-build", "org.swift.swiftpm", "node-gyp", ThisApp.bundleID, ".hidden", ""] {
            #expect(!DiskRules.isOtherAppCache(name, home: home), "\(name)")
        }
    }

    /// ~/Library/Caches became a root: an app's folder may go, Apple's never, written or reached through a link.
    @Test func theCachesRootNeverLetsApplesFoldersGo() {
        let caches = home + "/Library/Caches"
        let none: (String) -> Bool = { _ in false }
        #expect(DiskRules.isRemovable(caches + "/Google/Chrome", home: home, hasFinishedFile: none, resolve: { $0 }))
        #expect(!DiskRules.isRemovable(caches + "/com.apple.python/x", home: home, hasFinishedFile: none, resolve: { $0 }))
        #expect(!DiskRules.isRemovable(caches + "/CloudKit/x", home: home, hasFinishedFile: none, resolve: { $0 }))
        #expect(!DiskRules.isRemovable(caches + "/Google/link", home: home, hasFinishedFile: none,
                                       resolve: { _ in caches + "/com.apple.helpd/x" }))
        #expect(!DiskRules.isRemovable(caches, home: home, hasFinishedFile: none, resolve: { $0 }))
        #expect(DiskRules.isRemovable(DiskRules.androidSystemImages(home: home) + "/android-34/android-wear/arm64-v8a",
                                      home: home, hasFinishedFile: none, resolve: { $0 }))
        #expect(DiskRules.isRemovable(home + "/.gradle/caches/8.10", home: home, hasFinishedFile: none, resolve: { $0 }))
    }

    @Test func anImageOrEngineInUseIsNeverTicked() {
        let now = Date()
        #expect(!DiskUseRules.ticked(.androidImages, DiskUse(.emulatorsUseIt(["Pixel 9"]), now: now)))
        #expect(DiskUseRules.ticked(.androidImages, DiskUse(.noEmulatorUsesIt, now: now)))
        #expect(!DiskUseRules.ticked(.androidImages, .unknown))
        #expect(!DiskUseRules.ticked(.unrealEngines, DiskUse(.projectsUseIt(["Sinew"]), now: now)))
        #expect(!DiskUseRules.ticked(.unrealEngines, DiskUse(.used(now.addingTimeInterval(-3 * 86_400)), now: now)))
        #expect(DiskUseRules.ticked(.unrealEngines, DiskUse(.used(now.addingTimeInterval(-40 * 86_400)), now: now)))
        #expect(DiskUseRules.ticked(.libraryCaches, DiskUse(.used(now.addingTimeInterval(-40 * 86_400)), now: now)))
        #expect(!DiskUseRules.ticked(.devCaches, DiskUse(.running("Gradle"), now: now)))
    }

    /// T140: an emulator is never ticked, whatever its use, and goes for good (asked a second time).
    @Test func anEmulatorIsNeverTickedAndGoesForGood() {
        let now = Date()
        for fact in [DiskUseFact.started(now.addingTimeInterval(-200 * 86_400)), .neverStarted(now.addingTimeInterval(-90 * 86_400)),
                     .running("Android Emulator")] {
            #expect(!DiskUseRules.ticked(.androidEmulators, DiskUse(fact, now: now)))
        }
        #expect(DiskCategory.androidEmulators.permanent)
        let row = DiskItem(category: .androidEmulators, target: "x", label: "x", paths: [], bytes: 1, ticked: true,
                           use: DiskUse(.started(now.addingTimeInterval(-200 * 86_400)), now: now))
        #expect(DiskUseRules.asksAfterFirst([row]) == [.permanent])
    }

    /// Only an emulator's own folder in ~/.android/avd and the `.ini` beside it; a process runs it by `-avd <id>` or `@<id>`.
    @Test func anEmulatorsPathsAndItsProcess() {
        let home = "/Users/x", dir = home + "/.android/avd"
        #expect(DiskRules.avdPaths(dir + "/Pixel_9.avd", home: home)! == (dir + "/Pixel_9.avd", dir + "/Pixel_9.ini"))
        for bad in [dir + "/.avd", dir + "/Pixel_9", dir + "/a/Pixel_9.avd", home + "/Pixel_9.avd", dir + "/../avd/Pixel_9.avd", dir + "/..avd"] {
            #expect(DiskRules.avdPaths(bad, home: home) == nil, "\(bad)")
        }
        let run = { (args: [String]) in DiskRules.runsEmulator("Pixel_9", AIModels.RunningCommand(path: "/q", args: args)) }
        #expect(run(["-avd", "Pixel_9", "-no-window"]))
        #expect(run(["@Pixel_9"]))
        #expect(!run(["-avd", "Pixel_9_Pro"]))
        #expect(!run(["Pixel_9", "-avd"]))
        #expect(!run([]))
        #expect(DiskRules.mayBeEmulator("/Users/x/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64"))
        #expect(!DiskRules.mayBeEmulator("/Applications/Safari.app/Contents/MacOS/Safari"))
    }
}
