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
    private func actions(_ log: Log, processes: [AIModels.RunningCommand]? = [], openFile: @escaping @Sendable ([String]) -> Bool? = { ProcessProbe.hasOpenFile(under: $0) }) -> DiskProbe.Actions {
        DiskProbe.Actions(moveToTrash: { log.add("trash " + $0) }, erase: { log.add("erase " + $0) },
                          run: { _, _ in (0, nil) }, admin: { log.add("admin " + $0) }, hasFinishedFile: { _ in false },
                          processes: { processes }, openFile: openFile)
    }

    /// T252, asked by the laptop: an emulator macOS gives no arguments of counted as none, and an erase takes a running one's files from under it, for good. Its own open
    /// files tell, whatever the list of programs says; which emulator an untold one runs nobody can say.
    @Test func anOpenEmulatorIsNeverErased() throws {
        defer { try? fm.removeItem(atPath: home) }
        let avd = try emulator("Pixel_9", startedDaysAgo: 30), ini = home + "/.android/avd/Pixel_9.ini", log = Log()
        let row = DiskItem(category: .androidEmulators, target: avd, label: "Pixel 9", paths: [avd, ini], bytes: 7, ticked: true)
        func problems(_ processes: [AIModels.RunningCommand] = [], _ openFile: @escaping @Sendable ([String]) -> Bool? = { ProcessProbe.hasOpenFile(under: $0) }) -> [DiskProblem]? {
            DiskProbe.remove([row], home: home, actions: actions(log, processes: processes, openFile: openFile)).failed.first?.problems
        }
        let untold = AIModels.RunningCommand(path: "/x/emulator/qemu/darwin-aarch64/qemu-system-aarch64", args: [])
        #expect(problems([untold]) == [.refused(.processesUnread)] && problems([], { _ in nil }) == [.refused(.processesUnread)])
        #expect(DiskProbe.androidEmulators(home: home, now: Date(), processes: [untold]).items.first?.use.state == .unknown, "nor called unused")
        // This test itself holds the disk image, as the emulator does; a program another test starts meanwhile must not inherit it (red once in a run beside others, 2026-12-23).
        let held = FileHandle(fileDescriptor: open(avd + "/userdata-qemu.img.qcow2", O_RDONLY | O_CLOEXEC), closeOnDealloc: true)
        #expect(problems() == [.refused(.appRunning("Android Emulator"))] && problems([untold]) == [.refused(.appRunning("Android Emulator"))])
        #expect(DiskProbe.androidEmulators(home: home, now: Date(), processes: []).items.first?.use.fact == .running("Android Emulator"))
        try held.close()
        #expect(log.all.isEmpty)
        // Another program without arguments is no emulator.
        #expect(problems([.init(path: "/usr/libexec/x", args: [])]) == nil && log.all == ["erase " + avd, "erase " + ini])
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
        for v in ["5.8", "5.9"] {
            try file("/Shared/Epic Games/UE_\(v)/Engine/Binaries/a", bytes: 4_096)
            try file("/Shared/Epic Games/UE_\(v)/" + DiskRules.engineMarker, "{}")
        }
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
        for v in ["5.8", "5.9"] { try file("/Shared/Epic Games/UE_\(v)/" + DiskRules.engineMarker, "{}") }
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

    /// T300: 501,089 files of 70 KB in ~/.gradle/.tmp, 36.9 GB, on no row of the page.
    @Test func whatGradleLeavesIsOneRowAndGoesAsOneThing() throws {
        defer { try? fm.removeItem(atPath: home) }
        let root = home + "/.gradle/.tmp", shown = home + "/.gradle/gradle-temporary-files"
        for i in 0..<3 { try file("/.gradle/.tmp/gradle-worker-classpath\(i)txt", bytes: 2_000_000) }
        #expect(DiskProbe.gradleTemp(home: home, now: Date(), runs: false) == nil, "6 MB are no row")
        for i in 3..<6 { try file("/.gradle/.tmp/gradle-worker-classpath\(i)txt", bytes: 2_000_000) }
        let fresh = try #require(DiskProbe.gradleTemp(home: home, now: Date(), runs: false))
        #expect(fresh.paths == [root] && fresh.bytes ?? 0 >= 12_000_000 && !fresh.ticked, "written a moment ago")
        #expect(fresh.label == .plain("Gradle · " + (root as NSString).abbreviatingWithTildeInPath))
        #expect(DiskProbe.scan(.devCaches, home: home).items.map(\.target).contains(root))
        let later = Date(timeIntervalSinceNow: 40 * 86_400), old = try #require(DiskProbe.gradleTemp(home: home, now: later, runs: false))
        #expect(old.ticked && DiskProbe.gradleTemp(home: home, now: later, runs: nil)?.ticked == false, "nobody can say whether it works")
        let works = try #require(DiskProbe.gradleTemp(home: home, now: later, runs: true))
        #expect(!works.ticked && works.use.fact == .running("Gradle"))

        struct Refused: Error {}
        let moved = Mutex<[String]>([])
        func remove(_ runs: Bool?, refuses: Bool = false) -> DiskProbe.Outcome {
            var a = DiskProbe.Actions(moveToTrash: { p in if refuses { throw Refused() }; try FileManager.default.removeItem(atPath: p); moved.withLock { $0.append(p) } }, erase: { _ in },
                                      run: { _, _ in (0, nil) }, admin: { _ in }, hasFinishedFile: { _ in false })
            a.gradleRuns = { runs }
            return DiskProbe.remove([old], home: home, actions: a)
        }
        #expect(remove(true).failed.first?.problems == [.refused(.appRunning("Gradle"))] && remove(nil).failed.first?.problems == [.refused(.processesUnread)])
        #expect(remove(false, refuses: true).failed.count == 1 && fm.fileExists(atPath: root) && !fm.fileExists(atPath: shown), "back under its own name")
        #expect(remove(false).done == [old.id] && moved.withLock { $0 } == [shown] && !fm.fileExists(atPath: root), "by a name the Finder shows")
        // A link in its place leads somewhere else.
        try fm.createDirectory(atPath: home + "/mine", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: root, withDestinationPath: home + "/mine")
        #expect(!DiskRules.isRemovable(root, home: home, hasFinishedFile: { _ in false }) && DiskProbe.gradleTemp(home: home, now: Date(), runs: false) == nil)
    }

    /// T339: 66 files, 22 GB, of emulators that were killed lay in /private/tmp/android-<account>, on no row of the page.
    @Test func whatAKilledEmulatorLeavesIsOneRowWithoutTheFilesOfARunningOne() throws {
        let root = DiskRules.emulatorTemp(home: home), left = root + "/left", mine = root + "/mine"
        defer { try? fm.removeItem(atPath: home); try? fm.removeItem(atPath: root) }
        #expect(DiskRules.emulatorTemp(home: "/Users/x") == "/private/tmp/android-x" && DiskProbe.emulatorTemp(home: home, now: Date(), held: []) == nil, "no such folder")
        try fm.createDirectory(atPath: root + "/emu-crash-37.1.11.db", withIntermediateDirectories: true)
        for f in [left, mine, root + "/emu-crash-37.1.11.db/a"] { try Data(count: 11_000_000).write(to: URL(fileURLWithPath: f)) }
        // Held for real, as an emulator holds its disk.
        let handle = try #require(FileHandle(forReadingAtPath: mine))
        let held = try #require(DiskProbe.heldFiles(root))
        #expect(held == [mine])
        let row = try #require(DiskProbe.emulatorTemp(home: home, now: Date(), held: held))
        #expect(row.paths == [left] && row.bytes ?? 0 >= 11_000_000 && row.bytes ?? 0 < 22_000_000 && !row.ticked && row.label == .plain("Android Emulator · " + root))
        #expect(DiskProbe.scan(.devCaches, home: home).items.first { $0.target == root }?.paths == [left])
        #expect(DiskProbe.emulatorTemp(home: home, now: Date(), held: nil) == nil, "nobody can say who holds one")
        #expect(DiskProbe.emulatorTemp(home: home, now: Date(timeIntervalSinceNow: 40 * 86_400), held: held)?.ticked == true)

        let moved = Mutex<[String]>([])
        func remove(_ held: Set<String>?) -> DiskProbe.Outcome {
            var a = DiskProbe.Actions(moveToTrash: { p in try FileManager.default.removeItem(atPath: p); moved.withLock { $0.append(p) } }, erase: { _ in },
                                      run: { _, _ in (0, nil) }, admin: { _ in }, hasFinishedFile: { _ in false })
            a.heldFiles = { _ in held }
            return DiskProbe.remove([row], home: home, actions: a)
        }
        #expect(remove([left]).failed.first?.problems == [.refused(.appRunning("Android Emulator"))] && remove(nil).failed.first?.problems == [.refused(.processesUnread)])
        #expect(moved.withLock { $0 }.isEmpty && remove([mine]).done == [row.id] && moved.withLock { $0 } == [left] && fm.fileExists(atPath: mine))
        try handle.close()

        func may(_ p: String) -> Bool { DiskRules.isRemovable(p, home: home, hasFinishedFile: { _ in true }) }
        try fm.createSymbolicLink(atPath: root + "/link", withDestinationPath: root + "/emu-crash-37.1.11.db/a")
        #expect(may(mine))
        for p in [root, root + "/link", root + "/emu-crash-37.1.11.db/a", "/private/tmp/android-other/a", "/private/tmp/a"] { #expect(!may(p), "\(p)") }
        // The place itself a link: it leads somewhere else.
        try fm.removeItem(atPath: root)
        try file("/mine/a", bytes: 11_000_000)
        try fm.createSymbolicLink(atPath: root, withDestinationPath: home + "/mine")
        #expect(DiskProbe.emulatorTemp(home: home, now: Date(), held: []) == nil && !may(root + "/a"))
    }

    /// T310: 32.1 GB of wallpaper pictures in three simulators and 17.0 GB in the test runners' temporary folders stood on no row.
    @Test func whatPilesUpInASimulatorIsARowAndGoesOnlyWhileItIsShutDown() throws {
        defer { try? fm.removeItem(atPath: home) }
        let udid = "169D5469-E019-4C3A-BF88-A6AF70ECF74C", app = "0B7D5A6C-1111-4222-8333-444455556666", other = "0B7D5A6C-1111-4222-8333-444455557777"
        let device = "/Library/Developer/CoreSimulator/Devices/" + udid, posters = device + "/data/Library/Application Support/PRBPosterExtensionDataStore"
        let apps = device + "/data/Containers/Data/Application/"
        func owner(_ container: String, _ id: String) throws {
            try file(apps + container + "/tmp/x", bytes: 300_000)
            try #require(NSDictionary(dictionary: ["MCMMetadataIdentifier": id]).write(toFile: home + apps + container + "/.com.apple.mobile_container_manager.metadata.plist", atomically: true))
        }
        try file(posters + "/61/scratch/SnapshotCache.cachedb/a", bytes: 200_000)
        try owner(app, "com.x.uitests.xctrunner")
        try owner(other, "com.x.app")
        #expect(DiskProbe.simulatorLeftovers(home: home).found.isEmpty, "little of it is no row")
        let left = DiskProbe.simulatorLeftovers(home: home, store: 100_000, runner: 100_000)
        #expect(!left.unread && left.found.map(\.target) == [home + posters, home + apps + app + "/tmp"], "never an app's own folder")
        #expect(left.found.map(\.paths) == [[home + posters], [home + apps + app + "/tmp/x"]] && left.found.allSatisfy { $0.bytes >= 200_000 })

        let phone = DiskRules.Simulator(udid: udid, name: "iPhone 18", runtime: "iOS 27.2", available: true, dataPath: "")
        var booted = phone; booted.booted = true
        let later = Date(timeIntervalSinceNow: 40 * 86_400), rows = DiskProbe.simulatorRows(left.found, listed: [phone], now: later)
        #expect(rows.map(\.label) == [.plain("Simulator · iPhone 18 · iOS 27.2 · PRBPosterExtensionDataStore"), .plain("Simulator · iPhone 18 · iOS 27.2 · com.x.uitests.xctrunner/tmp")])
        #expect(rows.allSatisfy { $0.ticked && $0.category == .devCaches } && DiskProbe.simulatorRows(left.found, listed: [phone], now: Date()).allSatisfy { !$0.ticked })
        #expect(DiskProbe.simulatorRows(left.found, listed: [booted], now: later).allSatisfy { !$0.ticked && $0.use.fact == .simulatorRunning })
        #expect(DiskProbe.simulatorRows(left.found, listed: nil, now: later).allSatisfy { !$0.ticked && $0.use.state == .unknown }, "simctl said nothing")

        let moved = Mutex<[String]>([])
        func remove(_ rows: [DiskItem], running: Set<String>?) -> DiskProbe.Outcome {
            let a = DiskProbe.Actions(moveToTrash: { p in try FileManager.default.removeItem(atPath: p); moved.withLock { $0.append(p) } }, erase: { _ in }, run: { _, _ in (0, nil) }, admin: { _ in },
                                      hasFinishedFile: { _ in false }, bootedSimulators: { running })
            return DiskProbe.remove(rows, home: home, actions: a)
        }
        let said = DiskProbe.simulatorRows(left.found, listed: [booted], now: later)
        #expect(remove(said, running: [udid]).failed.map(\.problems) == [[.refused(.appRunning("Simulator"))], [.refused(.appRunning("Simulator"))]], "his yes to a running one too")
        #expect(remove(rows, running: nil).failed.map(\.problems) == [[.refused(.processesUnread)], [.refused(.processesUnread)]])
        // The runner was deleted since and its folder's name stands for an app of his.
        let stranger = DiskItem(category: .devCaches, target: home + apps + other + "/tmp", label: "x", paths: [home + apps + other + "/tmp/x"], bytes: 1, ticked: true)
        #expect(remove([stranger], running: []).failed.map(\.problems) == [[.touchedSinceTheScan(home + apps + other + "/tmp")]] && moved.withLock { $0 }.isEmpty)
        #expect(remove(rows, running: []).done == rows.map(\.id) && moved.withLock { $0 } == [home + posters, home + apps + app + "/tmp/x"])
        #expect(fm.fileExists(atPath: home + apps + app + "/tmp") && fm.fileExists(atPath: home + apps + other + "/tmp/x"))
        // A link in its place leads somewhere else.
        try file("/mine/a", bytes: 300_000)
        try fm.createSymbolicLink(atPath: home + posters, withDestinationPath: home + "/mine")
        #expect(DiskProbe.simulatorLeftovers(home: home, store: 1, runner: 1).found.isEmpty && !DiskRules.isRemovable(home + posters, home: home, hasFinishedFile: { _ in true }))
    }

    /// The guard goes by the path alone: nothing else of a simulator ever passes it.
    @Test func ofASimulatorOnlyTheseTwoPlacesMayGo() {
        let home = "/Users/x", udid = "169D5469-E019-4C3A-BF88-A6AF70ECF74C", app = "0B7D5A6C-1111-4222-8333-444455556666"
        let device = DiskRules.simulatorDevices(home: home) + "/" + udid, box = device + "/data/Containers/Data/Application/" + app
        func may(_ p: String) -> Bool { DiskRules.isRemovable(p, home: home, hasFinishedFile: { _ in true }, resolve: { $0 }) }
        #expect(may(device + DiskRules.posterStore) && may(box + "/tmp/a"))
        for p in [device, device + "/data", device + DiskRules.posterStore + "/61", device + "/data/Library/Application Support", box, box + "/tmp", box + "/Documents", box + "/Documents/a", box + "/tmp/a/b",
                  DiskRules.simulatorDevices(home: home) + "/x" + DiskRules.posterStore, device + "/data/Containers/Data/Application/x/tmp/a"] { #expect(!may(p), "\(p)") }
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

    /// T206: the JetBrains programs and Android Studio keep the old versions of his own files in ~/Library/Caches: offered whole
    /// with the caches, ticked after two quiet weeks, and a running PyCharm did not hold its maker's folder.
    @Test func localHistoryIsNeitherOfferedNorMoved() throws {
        defer { try? fm.removeItem(atPath: home) }
        let jb = "/Library/Caches/JetBrains", big = Int(DiskRules.libraryCacheMinimumBytes) + 1_000_000
        try file(jb + "/PyCharm2026.2/caches/blob", bytes: big)
        try file(jb + "/PyCharm2026.2/LocalHistory/changes.storageData", bytes: 40_000)
        try file(jb + "/DataGrip2026.2/index", bytes: 4_096)
        try age(jb, days: 40)
        let row = try #require(DiskProbe.scan(.libraryCaches, home: home).items.first)
        #expect(row.paths == ["/DataGrip2026.2", "/PyCharm2026.2/caches"].map { home + jb + $0 } && row.ticked)
        #expect(try #require(row.bytes) < UInt64(big + 40_000))
        let log = Log()
        for p in [jb, jb + "/PyCharm2026.2", jb + "/PyCharm2026.2/LocalHistory"] {
            let forged = DiskItem(category: .libraryCaches, target: home + jb, label: "x", paths: [home + p], bytes: 1, ticked: true)
            #expect(DiskProbe.remove([forged], home: home, actions: actions(log)).failed.first?.problems == [.outsideTheSafeFolders(home + p)])
        }
        let pyCharm = AIModels.RunningCommand(path: "/Applications/PyCharm.app/Contents/MacOS/pycharm", args: [])
        #expect(DiskProbe.remove([row], home: home, actions: actions(log, processes: [pyCharm])).failed.first?.problems == [.refused(.appRunning("PyCharm"))])
        #expect(log.all.isEmpty)
        #expect(DiskProbe.remove([row], home: home, actions: actions(log)).done == [row.id] && log.all == row.paths.map { "trash " + $0 })
    }

    /// T206: with the emulators kept elsewhere (ANDROID_AVD_HOME), or one that names an image not listed, no image is unused.
    @Test func imagesAreUnknownWhereTheEmulatorsAreNotSeen() throws {
        defer { try? fm.removeItem(atPath: home) }
        try file("/Library/Android/sdk/system-images/android-35/google_apis/arm64-v8a/system.img", bytes: 4_096)
        #expect(DiskProbe.scan(.androidImages, home: home).items.map(\.use.state) == [.unknown])
        try file("/.android/avd/Odd.ini", "path=\(home)/.android/avd/Odd.avd\n")
        try file("/.android/avd/Odd.avd/config.ini", "image.sysdir.1=/Volumes/Big/images/android-35/\n")
        #expect(DiskProbe.scan(.androidImages, home: home).items.map(\.ticked) == [false])
        // An emulator made since the scan names the image: it stays.
        let image = home + "/Library/Android/sdk/system-images/android-35/google_apis/arm64-v8a", log = Log()
        try file("/.android/avd/Odd.avd/config.ini", "image.sysdir.1=system-images/android-35/google_apis/arm64-v8a/\n")
        let old = DiskItem(category: .androidImages, target: image, label: "x", paths: [image], bytes: 1, ticked: true, use: DiskUse(.noEmulatorUsesIt, now: Date()))
        #expect(DiskProbe.remove([old], home: home, actions: actions(log)).failed.first?.problems == [.touchedSinceTheScan(image)] && log.all.isEmpty)
    }

    /// A project outside the two folders looked in, as the editor's own list of the last ones names it.
    @Test func aProjectElsewhereHoldsItsEngine() throws {
        defer { try? fm.removeItem(atPath: home) }
        try file("/Elsewhere/Game/Game.uproject", #"{"EngineAssociation":"5.9"}"#)
        try file("/Library/Application Support/Epic/UnrealEngine/5.9/Saved/Config/MacEditor/EditorSettings.ini",
                 "RecentlyOpenedProjectFiles=(ProjectName=\"\(home)/Elsewhere/Game/Game.uproject\",LastOpenTime=2026.12.16-04.38.52)\nRecentlyOpenedProjectFiles=(ProjectName=\"\(home)/Gone.uproject\",LastOpenTime=2026.12.16-04.38.52)\n")
        let read = DiskProbe.unrealProjects(home: home)
        #expect(read.found.map(\.name) == ["Game"] && read.found.map(\.version) == ["5.9"] && read.unread.isEmpty)
    }

    /// T206: a project on a disk that is not connected: its engine, 45 GB, was ticked as nobody's. And one made since the scan holds
    /// its engine at the press.
    @Test func anEngineWhoseProjectNobodyCanSeeIsNotTicked() throws {
        defer { try? fm.removeItem(atPath: home) }
        let e58 = home + "/Shared/Epic Games/UE_5.8", data = "/Library/Application Support/Epic/UnrealEngine/5.8", settings = data + "/Saved/Config/MacEditor/EditorSettings.ini"
        try file("/Shared/Epic Games/UE_5.8/" + DiskRules.engineMarker, "{}")
        try launcher([(e58, "UE_5.8")])
        func row() throws -> DiskItem { try age(data, days: 60); return try #require(DiskProbe.scan(.unrealEngines, home: home).items.first) }
        try file(settings, "RecentlyOpenedProjectFiles=(ProjectName=\"/Volumes/\(UUID().uuidString)/G/G.uproject\",LastOpenTime=2026.12.16-04.38.52)\n")
        let away = try row()
        #expect(away.use.state == .unknown && !away.ticked)
        try file(settings, "")
        let free = try row(), log = Log()
        #expect(free.ticked)
        try file("/Desktop/Projects/New/New.uproject", #"{"EngineAssociation": "5.8"}"#)
        #expect(DiskProbe.remove([free], home: home, actions: actions(log)).failed.first?.problems == [.touchedSinceTheScan(e58)] && log.all.isEmpty)
        var told = free
        told.use = DiskUse(.projectsUseIt(["New"]), now: Date())
        #expect(DiskProbe.remove([told], home: home, actions: actions(log)).done == [told.id], "he was told that a project uses it")
    }

    /// T237: the disk with its project was taken out after the scan had said when it was last used; and a list nobody can write is found out before the engine moves.
    @Test func anEngineIsAskedAboutAgainBeforeAnythingMoves() throws {
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: (DiskRules.launcherInstalled(home: home) as NSString).deletingLastPathComponent); try? fm.removeItem(atPath: home) }
        let e58 = home + "/Shared/Epic Games/UE_5.8", data = "/Library/Application Support/Epic/UnrealEngine/5.8", settings = data + "/Saved/Config/MacEditor/EditorSettings.ini"
        try file("/Shared/Epic Games/UE_5.8/" + DiskRules.engineMarker, "{}")
        try launcher([(e58, "UE_5.8")])
        try file(settings, "")
        try age(data, days: 60)
        let free = try #require(DiskProbe.scan(.unrealEngines, home: home).items.first), log = Log()
        #expect(free.ticked && free.use.fact != nil, "set up")
        let away = "RecentlyOpenedProjectFiles=(ProjectName=\"/Volumes/\(UUID().uuidString)/G/G.uproject\",LastOpenTime=2026.12.16-04.38.52)\n"
        try file(settings, away)
        #expect(DiskProbe.remove([free], home: home, actions: actions(log)).failed.first?.problems == [.touchedSinceTheScan(e58)] && log.all.isEmpty)
        // The look at the projects comes first and takes seconds: a Launcher that begins during it is seen, since it is asked about after it (T240).
        let launcher = AIModels.RunningCommand(path: "/Applications/Epic Games Launcher.app/Contents/MacOS/EpicGamesLauncher", args: [])
        #expect(DiskProbe.remove([free], home: home, actions: actions(log, processes: [launcher])).failed.first?.problems == [.touchedSinceTheScan(e58)], "the projects are asked first")
        try file(settings, "")
        #expect(DiskProbe.remove([free], home: home, actions: actions(log, processes: [launcher])).failed.first?.problems == [.refused(.appRunning("Epic Games Launcher"))] && log.all.isEmpty)
        let list = DiskRules.launcherInstalled(home: home), folder = (list as NSString).deletingLastPathComponent
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        #expect(!DiskProbe.remove([free], home: home, actions: actions(log)).failed.isEmpty && log.all.isEmpty, "nothing moved: its list cannot be written")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        // He was told that nobody knows who uses it, and ticked it all the same.
        try file(settings, away)
        try age(data, days: 60)
        let unknown = try #require(DiskProbe.scan(.unrealEngines, home: home).items.first)
        #expect(unknown.use.fact == nil && DiskProbe.remove([unknown], home: home, actions: actions(log)).done == [unknown.id])
        #expect(DiskRules.engineInstalls(launcherJSON: try #require(fm.contents(atPath: list))).isEmpty)
    }

    /// T199 (the laptop's 7d91e6d8): uv clones its cache into every project, and pnpm gives a file a second name there. The row
    /// says what deleting the cache gives back, not what its files hold.
    @Test func aCacheSharedWithProjectsCountsOnlyWhatIsItsOwn() throws {
        defer { try? fm.removeItem(atPath: home) }
        let mb = 1_048_576, cache = home + "/.cache/uv/archive"
        for (name, size) in [("cloned", 6 * mb), ("own", 2 * mb), ("linked", 4 * mb), ("twice", mb)] {
            try file("/.cache/uv/archive/" + name, bytes: size)
            let f = try #require(FileHandle(forWritingAtPath: cache + "/" + name))
            fsync(f.fileDescriptor)
            try f.close()
        }
        try dir("/project")
        try #require(clonefile(cache + "/cloned", home + "/project/cloned", 0) == 0)
        try fm.linkItem(atPath: cache + "/linked", toPath: home + "/project/linked")
        try fm.linkItem(atPath: cache + "/twice", toPath: cache + "/twice too")
        #expect(Uninstaller.size(of: cache) >= UInt64(12 * mb), "what the files hold")
        let row = try #require(DiskProbe.scan(.devCaches, home: home).items.first { $0.target == home + "/.cache/uv" })
        #expect((UInt64(3 * mb)...UInt64(3 * mb + mb / 2)).contains(row.bytes ?? 0), "its own two, the one with both names inside once: \(row.bytes ?? 0)")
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
        // Its folder went for good and its `.ini` did not: that is no "not removed" (T206).
        var half = actions(log)
        half.erase = { if $0 == ini { throw CocoaError(.fileWriteNoPermission) }; try FileManager.default.removeItem(atPath: $0) }
        let rest = DiskProbe.remove([row], home: home, actions: half)
        #expect(rest.partly.count == 1 && rest.failed.isEmpty && rest.done.isEmpty)
    }

    /// T196: the Launcher's list is a file any program can write. Naming ~/Documents (even with the engine's version file put in
    /// it), a folder that holds no engine or one reached through a link, it offered that folder as an engine version, ticked it
    /// when old and moved it to the Trash whole.
    @Test func aFolderTheListOnlyClaimsIsAnEngineIsNeitherShownNorMoved() throws {
        defer { try? fm.removeItem(atPath: home) }
        try file("/Documents/" + DiskRules.engineMarker, "{}")
        try file("/Shared/photos/a.jpg", "x")
        try file("/Real/UE_5.6/" + DiskRules.engineMarker, "{}")
        try fm.createSymbolicLink(atPath: home + "/Shared/UE_5.6", withDestinationPath: home + "/Real/UE_5.6")
        let claimed = [home + "/Documents", home + "/Shared/photos", home + "/Shared/UE_5.6", home, "/Users"]
        try launcher(claimed.map { ($0, "UE_5.6") })
        #expect(DiskProbe.scan(.unrealEngines, home: home).items.isEmpty)
        let log = Log()
        for folder in claimed {
            let row = DiskItem(category: .unrealEngines, target: folder, label: "5.6", paths: [folder], bytes: 9, ticked: true)
            #expect(DiskProbe.remove([row], home: home, actions: actions(log)).failed.first?.problems == [.outsideTheSafeFolders(folder)], "\(folder)")
        }
        #expect(log.all.isEmpty)
        try launcher([(home + "/Real/UE_5.6", "UE_5.6")])
        #expect(DiskProbe.scan(.unrealEngines, home: home).items.count == 1, "the engine itself is listed")
    }

    /// T196: Documents moved to another disk and linked back is still Documents when picked there.
    @Test func aPersonalFolderMovedOffTheHomeFolderIsKnownWhereItIs() throws {
        defer { try? fm.removeItem(atPath: home); try? fm.removeItem(atPath: home + "-disk") }
        try dir("/Desktop")
        try fm.createDirectory(atPath: home + "-disk/Documents/Old", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home + "/Documents", withDestinationPath: home + "-disk/Documents")
        let there = DiskProbe.realPath(home + "-disk/Documents")
        #expect(OwnFolderList.movedPersonal(home: home) == [there])
        // Nor is it an engine, whatever is put in it and written into the Launcher's list; one kept inside it is.
        for folder in [there, there + "/Old"] {
            try fm.createDirectory(atPath: folder + "/Engine/Build", withIntermediateDirectories: true)
            fm.createFile(atPath: folder + "/" + DiskRules.engineMarker, contents: Data("{}".utf8))
        }
        let named = (there as NSString).resolvingSymlinksInPath
        #expect(!DiskProbe.isEngine(named, home: home) && DiskProbe.isEngine(named + "/Old", home: home))
    }
}
