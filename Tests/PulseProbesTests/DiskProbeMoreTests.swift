import Foundation
import Synchronization
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T135: the four kinds added on 2026-12-15 against a real temporary home.
@Suite struct DiskProbeMoreTests {
    final class Log: Sendable {
        let calls = Mutex<[String]>([])
        func add(_ s: String) { calls.withLock { $0.append(s) } }
        var all: [String] { calls.withLock { $0 } }
    }

    let home: String
    let fm = FileManager.default
    init() {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-more-\(UUID().uuidString)").path
    }

    private func dir(_ p: String) throws { try fm.createDirectory(atPath: home + p, withIntermediateDirectories: true) }
    private func file(_ p: String, _ text: String = "", bytes: Int = 0) throws {
        try fm.createDirectory(atPath: ((home + p) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        fm.createFile(atPath: home + p, contents: bytes > 0 ? Data(count: bytes) : Data(text.utf8))
    }
    /// Dates a folder and everything in it `days` back, as a cache nothing wrote for that long.
    private func age(_ p: String, days: Double) throws {
        let old = [FileAttributeKey.modificationDate: Date().addingTimeInterval(-days * 86_400)]
        let e = fm.enumerator(atPath: home + p)
        while let rel = e?.nextObject() as? String { try fm.setAttributes(old, ofItemAtPath: home + p + "/" + rel) }
        try fm.setAttributes(old, ofItemAtPath: home + p)
    }
    private func actions(_ log: Log, processes: [AIModels.RunningCommand]? = []) -> DiskProbe.Actions {
        DiskProbe.Actions(moveToTrash: { log.add("trash " + $0) }, erase: { log.add("erase " + $0) },
                          run: { _, _ in (0, nil) }, admin: { log.add("admin " + $0) }, hasFinishedFile: { _ in false },
                          processes: { processes })
    }

    /// An image an emulator names is in use and names it; one no emulator names is left over and ticked.
    @Test func androidImagesAreInUseWhileAnEmulatorNamesThem() throws {
        defer { try? fm.removeItem(atPath: home) }
        let images = "/Library/Android/sdk/system-images"
        try file(images + "/android-34/android-wear/arm64-v8a/system.img", bytes: 4_096)
        try file(images + "/android-35/google_apis/arm64-v8a/system.img", bytes: 4_096)
        try file(images + "/android-35/package.xml")
        try file("/.android/avd/Watch.ini", "avd.ini.encoding=UTF-8\npath=\(home)/.android/avd/Watch.avd\n")
        try file("/.android/avd/Watch.avd/config.ini", "avd.ini.displayname=Galaxy Watch\nimage.sysdir.1=system-images/android-34/android-wear/arm64-v8a/\n")
        try file("/.android/avd/Wear_small_round.ini", "path.rel=avd/Wear_small_round.avd\n")
        try file("/.android/avd/Wear_small_round.avd/config.ini", "image.sysdir.1=system-images/android-34/android-wear/arm64-v8a/\n")
        let g = DiskProbe.scan(.androidImages, home: home)
        #expect(g.items.count == 2, "package.xml beside a tag folder is no image")
        let wear = try #require(g.items.first { $0.target.hasSuffix("android-34/android-wear/arm64-v8a") })
        #expect(wear.use.fact == .emulatorsUseIt(["Galaxy Watch", "Wear small round"]))
        #expect(!wear.ticked)
        #expect(wear.label == .plain("android-34 · android-wear · arm64-v8a"))
        let apis = try #require(g.items.first { $0.target.hasSuffix("android-35/google_apis/arm64-v8a") })
        #expect(apis.use.fact == .noEmulatorUsesIt)
        #expect(apis.ticked)
        #expect(apis.paths == [apis.target])
        let log = Log()
        _ = DiskProbe.remove([apis], home: home, actions: actions(log))
        #expect(log.all == ["trash " + apis.target])
    }

    /// An emulator whose config cannot be read may run any image: none is called unused then.
    @Test func anUnreadEmulatorLeavesEveryOtherImageUnknown() throws {
        defer { try? fm.removeItem(atPath: home) }
        try file("/Library/Android/sdk/system-images/android-35/google_apis/arm64-v8a/system.img", bytes: 4_096)
        try file("/.android/avd/Broken.ini", "path=\(home)/.android/avd/Broken.avd\n")
        let g = DiskProbe.scan(.androidImages, home: home)
        #expect(g.items.count == 1)
        #expect(g.items[0].use.state == .unknown)
        #expect(!g.items[0].ticked)
    }

    private func launcher(_ engines: [(String, String)]) throws {
        let list = engines.map { #"{"InstallLocation": "\#($0.0)", "AppName": "\#($0.1)"}"# }.joined(separator: ",")
        try file("/Library/Application Support/Epic/UnrealEngineLauncher/LauncherInstalled.dat", #"{"InstallationList": [\#(list)]}"#)
    }

    /// One row per engine; a project's version keeps its engine in use, and an engine no project names is dated by the
    /// last write to Unreal's own folder for that version.
    @Test func anEngineIsInUseWhileAProjectNamesIt() throws {
        defer { try? fm.removeItem(atPath: home) }
        let e58 = home + "/Shared/Epic Games/UE_5.8", e59 = home + "/Shared/Epic Games/UE_5.9"
        try file("/Shared/Epic Games/UE_5.8/Engine/Binaries/a", bytes: 4_096)
        try file("/Shared/Epic Games/UE_5.9/Engine/Binaries/a", bytes: 4_096)
        try launcher([(e58, "UE_5.8"), (e58, "FabPlugin_5.8"), (e59, "UE_5.9"), (home + "/Shared/Gone/UE_5.7", "UE_5.7")])
        try file("/Desktop/Projects/Game/unreal/Game.uproject", #"{"EngineAssociation": "5.9"}"#)
        try file("/Desktop/Projects/Game/unreal/Saved/Old.uproject", #"{"EngineAssociation": "5.8"}"#)
        try file("/Library/Application Support/Epic/UnrealEngine/5.8/Saved/x")
        try age("/Library/Application Support/Epic/UnrealEngine/5.8", days: 60)
        let g = DiskProbe.scan(.unrealEngines, home: home)
        #expect(g.items.map(\.target) == [e58, e59], "an engine whose folder is gone gets no row")
        let r59 = try #require(g.items.first { $0.target == e59 })
        #expect(r59.use.fact == .projectsUseIt(["Game"]))
        #expect(!r59.ticked)
        let r58 = try #require(g.items.first { $0.target == e58 })
        #expect(r58.use.state == .notUsed(days: 60), "a project's Saved folder is not walked")
        #expect(r58.ticked)
        #expect(r58.label == .plain("Unreal Engine 5.8"))
    }

    /// Removal moves the engine folder and takes it and its plugin off the Launcher's list; it refuses while the
    /// Launcher or the engine runs, or for a folder the list does not name, and then changes nothing.
    @Test func removingAnEngineTakesItOffTheLaunchersList() throws {
        defer { try? fm.removeItem(atPath: home) }
        let e58 = home + "/Shared/Epic Games/UE_5.8", e59 = home + "/Shared/Epic Games/UE_5.9"
        try dir("/Shared/Epic Games/UE_5.8"); try dir("/Shared/Epic Games/UE_5.9")
        try launcher([(e58, "UE_5.8"), (e58, "FabPlugin_5.8"), (e59, "UE_5.9")])
        let file = DiskRules.launcherInstalled(home: home)
        let before = try Data(contentsOf: URL(fileURLWithPath: file))
        let row = DiskItem(category: .unrealEngines, target: e58, label: "5.8", paths: [e58], bytes: 9, ticked: true)

        for (running, why) in [("/Applications/Epic Games Launcher.app/Contents/MacOS/EpicGamesLauncher", "Epic Games Launcher"),
                               (e58 + "/Engine/Binaries/Mac/UnrealEditor.app/Contents/MacOS/UnrealEditor", "UnrealEditor")] {
            let log = Log()
            let out = DiskProbe.remove([row], home: home, actions: actions(log, processes: [.init(path: running, args: [])]))
            #expect(log.all.isEmpty)
            #expect(out.failed.first?.problems == [.refused(.appRunning(why))])
            #expect(try Data(contentsOf: URL(fileURLWithPath: file)) == before)
        }
        let log = Log()
        var stranger = row
        stranger.target = home + "/Documents"; stranger.paths = [stranger.target]
        #expect(DiskProbe.remove([stranger], home: home, actions: actions(log)).failed.first?.problems == [.outsideTheSafeFolders(stranger.target)])
        #expect(DiskProbe.remove([row], home: home, actions: actions(log, processes: nil)).failed.first?.problems == [.refused(.processesUnread)])
        #expect(log.all.isEmpty)

        let out = DiskProbe.remove([row], home: home, actions: actions(log))
        #expect(log.all == ["trash " + e58])
        #expect(out.movedToTrash == 9)
        let after = try Data(contentsOf: URL(fileURLWithPath: file))
        #expect(DiskRules.engineInstalls(launcherJSON: after).map(\.location) == [e59])
        #expect(!String(decoding: after, as: UTF8.self).contains("FabPlugin_5.8"))
    }

    /// Each tool's cache is one row naming the tool; the Launcher's vault moved here (T135) and is never ticked.
    @Test func developerCachesNameTheirToolAndTheVaultStaysUnticked() throws {
        defer { try? fm.removeItem(atPath: home) }
        try file("/.gradle/caches/8.10/a.jar", bytes: 4_096)
        try age("/.gradle/caches", days: 40)
        try file("/Library/Caches/go-build/00/x", bytes: 4_096)
        let g = DiskProbe.scan(.devCaches, home: home)
        let gradle = try #require(g.items.first { $0.target == home + "/.gradle/caches" })
        #expect(gradle.label == .plain("Gradle · " + (home + "/.gradle/caches" as NSString).abbreviatingWithTildeInPath))
        #expect(gradle.paths == [home + "/.gradle/caches/8.10"])
        #expect(gradle.ticked, "not written for 40 days")
        let go = try #require(g.items.first { $0.target == home + "/Library/Caches/go-build" })
        #expect(!go.ticked, "written a moment ago")
        #expect(DiskProbe.scan(.appCaches, home: home).items.allSatisfy { $0.target != DiskRules.epicVaultCache })
        // The vault's own folder is the Mac's real one; when it holds packs its row is there and unticked.
        if let vault = g.items.first(where: { $0.target == DiskRules.epicVaultCache }) { #expect(!vault.ticked) }
        let untick = DiskRules.untickAskedFirst(DiskGroup(category: .devCaches, items: [
            DiskItem(category: .devCaches, target: DiskRules.epicVaultCache, label: "v", paths: [], bytes: 1, ticked: true)]), home: home)
        #expect(!untick.items[0].ticked)
    }

    /// One row per app folder of 10 MB or more; Apple's, the small ones and those another section offers get none.
    @Test func otherAppsCachesAreOneRowPerAppWithoutApplesOrTheSmallOnes() throws {
        defer { try? fm.removeItem(atPath: home) }
        let big = Int(DiskRules.libraryCacheMinimumBytes) + 1_000_000
        for name in ["Steamish", "com.apple.python", "CloudKit", "go-build", "pip"] {
            try file("/Library/Caches/\(name)/blob", bytes: big)
        }
        try file("/Library/Caches/tiny/blob", bytes: 4_096)
        try age("/Library/Caches/Steamish", days: 100)
        let g = DiskProbe.scan(.libraryCaches, home: home)
        #expect(g.items.map(\.target) == [home + "/Library/Caches/Steamish"])
        let row = g.items[0]
        #expect(row.label == .plain("Steamish"))
        #expect(row.paths == [home + "/Library/Caches/Steamish/blob"])
        #expect(row.use.state == .notUsed(days: 100))
        #expect(row.ticked)
    }

    // MARK: T140 - Android emulators

    /// An emulator as Android Studio leaves it: `<id>.ini` naming `<id>.avd`, its config, and the files a start writes
    /// (`emu-launch-params.txt`, `hardware-qemu.ini`) dated `startedDaysAgo` back, or none when never started.
    private func emulator(_ id: String, name: String? = nil, startedDaysAgo: Double?) throws -> String {
        let avd = "/.android/avd/\(id).avd"
        try file("/.android/avd/\(id).ini", "avd.ini.encoding=UTF-8\npath=\(home)\(avd)\npath.rel=avd/\(id).avd\n")
        try file(avd + "/config.ini", (name.map { "avd.ini.displayname=\($0)\n" } ?? "") + "image.sysdir.1=system-images/android-35/google_apis/arm64-v8a/\n")
        try file(avd + "/userdata-qemu.img.qcow2", bytes: 8_192)
        if let days = startedDaysAgo {
            try file(avd + "/emu-launch-params.txt", "emulator\n-avd\n\(id)\n")
            try file(avd + "/hardware-qemu.ini", "hw.cpu.arch=arm64\n")
            let then = [FileAttributeKey.modificationDate: Date().addingTimeInterval(-days * 86_400)]
            for f in ["emu-launch-params.txt", "hardware-qemu.ini"] { try fm.setAttributes(then, ofItemAtPath: home + avd + "/" + f) }
        }
        return home + avd
    }

    /// One row per emulator, named as Android Studio names it, dated by its last start (or when it was made, never
    /// started), and never ticked - not even one unused for months; a stray `.ini` or a file named `.avd` is no row.
    @Test func emulatorsAreRowsDatedByTheirLastStartAndNeverTicked() throws {
        defer { try? fm.removeItem(atPath: home) }
        let old = try emulator("Pixel_10_Pro_XL", startedDaysAgo: 40)
        let recent = try emulator("GalaxyWatch4_40mm", name: "Galaxy Watch4 40mm", startedDaysAgo: 2)
        let never = try emulator("Wear_small_round", startedDaysAgo: nil)
        try file("/.android/avd/Gone.ini", "path=\(home)/.android/avd/Gone.avd\n")
        try file("/.android/avd/file.avd", "not a folder")
        let g = DiskProbe.androidEmulators(home: home, now: Date(), processes: [])
        #expect(g.items.map(\.target).sorted() == [old, recent, never].sorted())
        let o = try #require(g.items.first { $0.target == old })
        #expect(o.label == .plain("Pixel 10 Pro XL"))
        #expect(o.use.state == .notUsed(days: 40))
        #expect(o.paths == [old, home + "/.android/avd/Pixel_10_Pro_XL.ini"])
        #expect((o.bytes ?? 0) >= 8_192)
        let r = try #require(g.items.first { $0.target == recent })
        #expect(r.label == .plain("Galaxy Watch4 40mm"))
        #expect(r.use.state == .inUse)
        let n = try #require(g.items.first { $0.target == never })
        guard case .neverStarted? = n.use.fact else { Issue.record("never started: \(String(describing: n.use.fact))"); return }
        #expect(g.items.allSatisfy { !$0.ticked })
        #expect(DiskProbe.androidEmulators(home: home + "/none", now: Date(), processes: []).note == .noEmulators)
    }

    /// A running emulator is in use by name; with no process list every row is unknown, never unused.
    @Test func aRunningEmulatorIsInUseAndAnUnreadListIsUnknown() throws {
        defer { try? fm.removeItem(atPath: home) }
        let avd = try emulator("Pixel_9_API_35", startedDaysAgo: 60)
        let qemu = AIModels.RunningCommand(path: home + "/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64",
                                           args: ["-avd", "Pixel_9_API_35", "-no-window"])
        let running = DiskProbe.androidEmulators(home: home, now: Date(), processes: [qemu]).items
        #expect(running.first?.use.fact == .running("Android Emulator"))
        #expect(running.first?.use.state == .inUse)
        let unread = DiskProbe.androidEmulators(home: home, now: Date(), processes: nil).items
        #expect(unread.first?.target == avd)
        #expect(unread.first?.use.state == .unknown)
    }

    /// Removal erases the emulator's folder and its `.ini`, for good; it refuses while the emulator runs, when the
    /// process list is unread, or for a path that is not an emulator's own, and then erases nothing.
    @Test func removingAnEmulatorErasesItsFolderAndIniForGood() throws {
        defer { try? fm.removeItem(atPath: home) }
        let avd = try emulator("Pixel_10_Pro_Fold", startedDaysAgo: 30)
        let ini = home + "/.android/avd/Pixel_10_Pro_Fold.ini"
        let row = DiskItem(category: .androidEmulators, target: avd, label: "Fold", paths: [avd, ini], bytes: 7, ticked: true)
        let log = Log()
        let qemu = AIModels.RunningCommand(path: "/x/emulator/qemu-system-aarch64", args: ["@Pixel_10_Pro_Fold"])
        #expect(DiskProbe.remove([row], home: home, actions: actions(log, processes: [qemu])).failed.first?.problems
                == [.refused(.appRunning("Android Emulator"))])
        #expect(DiskProbe.remove([row], home: home, actions: actions(log, processes: nil)).failed.first?.problems == [.refused(.processesUnread)])
        for (target, paths) in [(home + "/Documents.avd", [home + "/Documents.avd"]),
                                (home + "/.android/avd/../avd/Pixel_10_Pro_Fold.avd", [avd]),
                                (avd, [avd, home + "/.android/avd/Other.ini"]),
                                (avd, [home + "/Documents"])] {
            var stranger = row
            stranger.target = target; stranger.paths = paths
            #expect(DiskProbe.remove([stranger], home: home, actions: actions(log)).failed.first?.problems == [.outsideTheSafeFolders(target)])
        }
        #expect(log.all.isEmpty)
        let out = DiskProbe.remove([row], home: home, actions: actions(log))
        #expect(out.failed.isEmpty)
        #expect(log.all == ["erase " + avd, "erase " + ini])
        #expect(out.erased == 7)
        #expect(out.movedToTrash == 0)
    }
}
