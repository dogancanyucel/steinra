import Foundation
import Synchronization
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T242, what the laptop's fresh readers had found on Windows (T223), looked for here: a row of Clean up disk is asked about again as its turn comes, a place another
/// section removes from by its own rules is offered nowhere else, and what went is counted as the row was measured.
@Suite struct DiskSinceTheScanTests {
    typealias Log = DiskProbeTests.Log
    let made = TestFolder("pulse-since")
    var home: String { made.path }
    let fm = FileManager.default

    init() throws { try fm.createDirectory(atPath: made.path + "/.Trash", withIntermediateDirectories: true) }

    private func file(_ rel: String, _ text: String = "", bytes: Int = 0) throws {
        try fm.createDirectory(atPath: ((home + rel) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try #require(fm.createFile(atPath: home + rel, contents: bytes > 0 ? Data(count: bytes) : Data(text.utf8)))
    }
    private func rights(_ mode: Int, _ rel: String) throws { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: home + rel) }
    /// Dates a folder and everything in it back, as one nothing wrote to for 60 days.
    private func age(_ rel: String) throws {
        let old = [FileAttributeKey.modificationDate: Date().addingTimeInterval(-60 * 86_400)]
        for inside in fm.subpaths(atPath: home + rel) ?? [] { try fm.setAttributes(old, ofItemAtPath: home + rel + "/" + inside) }
        try fm.setAttributes(old, ofItemAtPath: home + rel)
    }
    /// A Trash that really takes, and an eraser that really erases.
    private func actions(_ log: Log = Log(), processes: [AIModels.RunningCommand] = []) -> DiskProbe.Actions {
        let trash = home + "/.Trash/"
        return DiskProbe.Actions(moveToTrash: { log.add("trash " + $0); try FileManager.default.moveItem(atPath: $0, toPath: trash + UUID().uuidString) },
                                 erase: { log.add("erase " + $0); try FileManager.default.removeItem(atPath: $0) },
                                 run: { _, _ in (0, nil) }, admin: { log.add("admin " + $0) }, hasFinishedFile: { _ in false }, processes: { processes })
    }
    private func problems(_ row: DiskItem, _ actions: DiskProbe.Actions) -> [DiskProblem]? { DiskProbe.remove([row], home: home, actions: actions).failed.first?.problems }

    // MARK: what went

    /// Of 80 GB he had deleted 79 himself, and 80 were said to be in the Trash. An emulator deleted in Android Studio, whose `.ini` was left, was 8 GB freed for good.
    @Test func whatHadGoneByItselfIsNotCounted() throws {
        for f in ["a", "b"] { try file("/.Trash/" + f, bytes: 100_000) }
        let trash = try #require(DiskProbe.scan(.trash, home: home).items.first), a = Uninstaller.size(of: home + "/.Trash/a")
        // Another file under a listed name is not the one he saw: it stays, and is none of what went.
        try fm.removeItem(atPath: home + "/.Trash/b")
        try file("/.Trash/b", bytes: 500_000)
        #expect(DiskProbe.remove([trash], home: home, actions: actions()).erased == a && a >= 100_000)

        let caches = home + "/.gradle/caches", said: UInt64 = 80_000_000_000
        let row = DiskItem(category: .devCaches, target: caches, label: "x", paths: [caches + "/8.10", caches + "/9.0"], bytes: said, ticked: true)
        try file("/.gradle/caches/8.10/jar", bytes: 100_000)
        let left = Uninstaller.size(of: caches + "/8.10"), part = DiskProbe.remove([row], home: home, actions: actions())
        #expect(part.done == [row.id] && left >= 100_000 && part.movedToTrash == left)
        for v in ["8.10", "9.0"] { try file("/.gradle/caches/\(v)/jar") }
        #expect(DiskProbe.remove([row], readAt: [.devCaches: Date()], home: home, actions: actions()).movedToTrash == said, "whole: the scan's own figure, not measured twice")
        // Read an hour ago, its folders are still there and may be empty by now: Homebrew's own clean-up leaves its folder.
        for v in ["8.10", "9.0"] { try file("/.gradle/caches/\(v)/jar") }
        #expect(DiskProbe.remove([row], readAt: [.devCaches: Date(timeIntervalSinceNow: -3_600)], home: home, actions: actions()).movedToTrash < 100_000)
        // A simulator's row names no path: nothing of it can be measured.
        let phone = DiskItem(category: .simulators, target: UUID().uuidString, label: "x", paths: [], bytes: 7, ticked: true)
        #expect(DiskProbe.remove([phone], readAt: [.simulators: .distantPast], home: home, actions: actions()).erased == 7)

        let avd = home + "/.android/avd/Old.avd", ini = home + "/.android/avd/Old.ini"
        try file("/.android/avd/Old.ini", "path=\(avd)\n")
        let emulator = DiskItem(category: .androidEmulators, target: avd, label: "Old", paths: [avd, ini], bytes: 8_000_000_000, ticked: true)
        let freed = DiskProbe.remove([emulator], home: home, actions: actions())
        #expect(freed.done == [emulator.id] && freed.erased < 100_000 && !fm.fileExists(atPath: ini))
    }

    /// Asked first whether its app runs and walked then, for seconds, a cache went from under an Unreal opened meanwhile: every walk comes before the first question. No clock can hold
    /// that in a test, so it is read from the source.
    @Test func whatMustBeMeasuredIsMeasuredBeforeTheFirstQuestion() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/PulseProbes/DiskProbe.swift"), encoding: .utf8)
        let walk = try #require(source.range(of: "stood[item.id] = measured(item, item.paths, home: home) }")), turns = try #require(source.range(of: "        for item in items {\n")), asks = try #require(source.range(of: "func heldSince() -> DiskProblem? {"))
        #expect(walk.upperBound < turns.lowerBound && turns.upperBound < asks.lowerBound && source.contains("            var there = stood[item.id]\n"))
    }

    /// uv and pnpm give a file a name in several folders. One with both names in the row was in no figure of it; and what stayed was measured by what its files hold,
    /// more than the row had said, so that nothing had been freed.
    @Test func whatStayedOfASharedCacheIsMeasuredAsItsRowWas() throws {
        let uv = home + "/.cache/uv", mb = 1_048_576
        try file("/.cache/uv/archive/own", bytes: 4 * mb)
        try file("/.cache/uv/archive/both", bytes: 2 * mb)
        try file("/.cache/uv/wheels/shared", bytes: 9 * mb)
        try file("/project/x")
        try fm.linkItem(atPath: uv + "/archive/both", toPath: uv + "/wheels/both")
        try fm.linkItem(atPath: uv + "/wheels/shared", toPath: home + "/project/shared")
        let row = try #require(DiskProbe.scan(.devCaches, home: home).items.first { $0.target == uv }), bytes = try #require(row.bytes)
        #expect((UInt64(6 * mb)..<UInt64(7 * mb)).contains(bytes), "its own four, and the two with both their names in it: \(bytes)")
        var some = actions()
        let move = some.moveToTrash
        some.moveToTrash = { if $0.hasSuffix("/wheels") { throw CocoaError(.fileWriteNoPermission) }; try move($0) }
        let out = DiskProbe.remove([row], home: home, actions: some)
        #expect(out.partly.count == 1 && out.movedToTrash >= UInt64(4 * mb), "\(out.movedToTrash)")
    }

    // MARK: who uses it

    /// A cache of which a folder could not be listed was dated by the rest, "not used", and ticked.
    @Test func aCacheReadInPartIsNotCalledUnused() throws {
        for f in ["/.gradle/caches/8.10/jar", "/.gradle/caches/locked/new"] { try file(f, bytes: 4_096) }
        func row() throws -> DiskItem { try #require(DiskProbe.scan(.devCaches, home: home).items.first { $0.target == home + "/.gradle/caches" }) }
        try age("/.gradle/caches")
        #expect(try row().ticked, "set up")
        defer { try? rights(0o755, "/.gradle/caches/locked") }
        try rights(0, "/.gradle/caches/locked")
        let unread = try row()
        #expect(unread.use.state == .unknown && !unread.ticked)
        // A change that is recent by itself says enough.
        try file("/.gradle/caches/8.10/jar2")
        #expect(try row().use.state == .inUse)
    }

    private let engineData = "/Library/Application Support/Epic/UnrealEngine/5.8"
    /// An engine the Launcher lists, and the settings of its editor.
    private func engine() throws -> (path: String, settings: String) {
        let path = home + "/Shared/Epic Games/UE_5.8", settings = engineData + "/Saved/Config/MacEditor/EditorSettings.ini"
        try file("/Shared/Epic Games/UE_5.8/" + DiskRules.engineMarker, "{}")
        try file("/Library/Application Support/Epic/UnrealEngineLauncher/LauncherInstalled.dat", #"{"InstallationList": [{"InstallLocation": "\#(path)", "AppName": "UE_5.8"}]}"#)
        try file(settings)
        return (path, settings)
    }

    private func engineRow() throws -> DiskItem { try #require(DiskProbe.scan(.unrealEngines, home: home).items.first) }

    /// Tens of GB were ticked as nobody's although a project of his could not be read: Documents refused to Steinra read as "no project".
    @Test(arguments: ["/Desktop/Projects/Other", "/Desktop/Projects/Other/Other.uproject", "/Documents/Unreal Projects", "/Documents/Unreal Projects/Notes",
                      "/Library/Application Support/Epic/UnrealEngine/5.8/Saved/Config/MacEditor/EditorSettings.ini"])
    func anEngineIsNobodysOnlyWhenAllCouldBeRead(unread: String) throws {
        let (path, _) = try engine(), log = Log()
        try file("/Desktop/Projects/Other/Other.uproject", #"{"EngineAssociation": "5.9"}"#)
        try file("/Documents/Unreal Projects/Notes/a.txt")
        try age(engineData)
        let free = try engineRow()
        #expect(free.ticked, "set up")
        defer { try? rights(0o755, unread) }
        try rights(0, unread)
        let now = try engineRow()
        #expect(now.use.state == .unknown && !now.ticked)
        #expect(problems(free, actions(log)) == [.touchedSinceTheScan(path)] && log.all.isEmpty, "not read since the scan")
    }

    /// Unreal writes its settings as UTF-16 once they hold a letter outside ASCII: the project they named held no engine.
    @Test func aProjectNamedInUTF16HoldsItsEngine() throws {
        let (_, settings) = try engine()
        try file("/Été/Kule/Kule.uproject", #"{"EngineAssociation": "5.8"}"#)
        let recent = "RecentlyOpenedProjectFiles=(ProjectName=\"\(home)/Été/Kule/Kule.uproject\",LastOpenTime=2026.12.16-04.38.52)\r\n"
        try #require(recent.data(using: .utf16)).write(to: URL(fileURLWithPath: home + settings))
        #expect(try engineRow().use.fact == .projectsUseIt(["Kule"]))
    }

    /// Removed by hand since the scan, an engine stood on the Launcher's list for good: Windows' Steinra puts that right.
    @Test func anEngineRemovedByHandLeavesTheLaunchersList() throws {
        let (path, _) = try engine(), list = DiskRules.launcherInstalled(home: home), log = Log()
        func listed() throws -> [String] { DiskRules.engineInstalls(launcherJSON: try #require(fm.contents(atPath: list))).map(\.location) }
        let row = DiskItem(category: .unrealEngines, target: path, label: "5.8", paths: [path], bytes: 54_000_000_000, ticked: true)
        try fm.removeItem(atPath: path)
        let launcher = AIModels.RunningCommand(path: "/Applications/Epic Games Launcher.app/Contents/MacOS/EpicGamesLauncher", args: [])
        #expect(problems(row, actions(log, processes: [launcher])) == [.refused(.appRunning("Epic Games Launcher"))])
        #expect(try listed() == [path], "the Launcher writes its list back from memory")
        let out = DiskProbe.remove([row], home: home, actions: actions(log))
        #expect(out.done == [row.id] && out.movedToTrash == 0 && log.all.isEmpty)
        #expect(try listed().isEmpty)
    }

    /// T274: an old ~/.android/avd left empty said "no emulator uses it" of images that emulators run which a variable keeps elsewhere, and they were ticked.
    @Test func anImageIsNotCalledUnusedWhereAVariableMovesTheEmulators() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("avd-elsewhere-\(UUID().uuidString)").path, fm = FileManager.default
        defer { try? fm.removeItem(atPath: home) }
        try fm.createDirectory(atPath: home + "/.android/avd", withIntermediateDirectories: true)
        func said(_ profile: String?, _ name: String = ".zshrc") throws -> DiskUseFact? {
            try? fm.removeItem(atPath: home + "/" + name)
            if let profile { try profile.write(toFile: home + "/" + name, atomically: true, encoding: .utf8) }
            return DiskProbe.imageFact(home: home, ["/sdk/image"])("/sdk/image")
        }
        #expect(try said(nil) == .noEmulatorUsesIt)
        #expect(try said("export ANDROID_HOME=\"$HOME/Library/Android/sdk\"\n# export ANDROID_AVD_HOME=/Volumes/x\n") == .noEmulatorUsesIt, "the SDK's own place, and a comment")
        #expect(try said("alias a=b\n  export ANDROID_AVD_HOME=/Volumes/x\n") == nil)
        #expect(try said(nil) == .noEmulatorUsesIt)
        #expect(try said("set -gx ANDROID_USER_HOME /Volumes/x", ".profile") == nil, "in the other shells' files too")
        #expect(DiskProbe.emulatorsAreElsewhere(home: "/nowhere", environment: ["ANDROID_EMULATOR_HOME": "/Volumes/x"]) && !DiskProbe.emulatorsAreElsewhere(home: "/nowhere", environment: ["ANDROID_AVD_HOME": ""]))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: home + "/.profile")
        try "nothing".write(toFile: home + "/.zshrc", atomically: true, encoding: .utf8)
        #expect(DiskProbe.emulatorsAreElsewhere(home: home, environment: [:]), "one that cannot be read may name it")
    }

    /// The scan had said that no emulator runs the image; by the press one of them cannot be read.
    @Test func anImageStaysOnceNobodyCanSayWhoRunsIt() throws {
        let images = "/Library/Android/sdk/system-images/", a = "android-35/google_apis/arm64-v8a", b = "android-34/default/arm64-v8a", log = Log()
        for image in [a, b] { try file(images + image + "/system.img", bytes: 4_096) }
        try file("/.android/avd/Pixel.ini", "path=\(home)/.android/avd/Pixel.avd\n")
        try file("/.android/avd/Pixel.avd/config.ini", "image.sysdir.1=system-images/\(b)/\n")
        func rows() -> [DiskItem] { DiskProbe.scan(.androidImages, home: home).items }
        let free = try #require(rows().first { $0.target.hasSuffix(a) }), used = try #require(rows().first { $0.target.hasSuffix(b) })
        #expect(free.ticked && used.use.fact == .emulatorsUseIt(["Pixel"]), "set up")
        try file("/.android/avd/New.ini", "path=/Volumes/\(UUID().uuidString)/New.avd\n")
        #expect(problems(free, actions(log)) == [.touchedSinceTheScan(free.target)] && log.all.isEmpty)
        let told = try #require(rows().first { $0.target == free.target })
        #expect(told.use.state == .unknown && DiskProbe.remove([told], home: home, actions: actions(log)).done == [told.id], "he was told that nobody knows")
        // One he let go although an emulator runs it, before one that nobody uses: what the emulators say is asked once, before the first goes.
        try fm.removeItem(atPath: home + "/.android/avd/New.ini")
        try file(images + a + "/system.img", bytes: 4_096)
        #expect(DiskProbe.remove([used, free], home: home, actions: actions(log)).done == [used.id, free.id])
    }

    /// He had moved the emulator to another disk and left its old folder: the `.ini` is the living one's, and went for good with the leftover.
    @Test func theOldFolderOfAMovedEmulatorLeavesItsIni() throws {
        let old = home + "/.android/avd/Pixel.avd", ini = home + "/.android/avd/Pixel.ini", log = Log()
        for folder in ["/.android/avd/Pixel.avd", "/Disk/Pixel.avd"] { try file(folder + "/config.ini", bytes: 4_096) }
        try file("/.android/avd/Pixel.ini", "path=\(old)\n")
        func row() throws -> DiskItem { try #require(DiskProbe.androidEmulators(home: home, now: Date(), processes: []).items.first) }
        let before = try row()
        #expect(before.paths == [old, ini], "set up")
        try file("/.android/avd/Pixel.ini", "path=\(home)/Disk/Pixel.avd\n")
        #expect(problems(before, actions(log)) == [.touchedSinceTheScan(ini)] && log.all.isEmpty, "moved since the scan")
        let leftover = try row()
        #expect(leftover.paths == [old])
        #expect(DiskProbe.remove([leftover], home: home, actions: actions(log)).done == [leftover.id] && log.all == ["erase " + old])
    }

    /// The emulator itself reads a dead `path=` as `path.rel=` (tried 2026-12-23): after his home folder was renamed the emulator went for good and its `.ini` stayed.
    @Test func anEmulatorOfARenamedHomeGoesWithItsIni() throws {
        let folder = home + "/.android/avd/Pixel.avd", ini = home + "/.android/avd/Pixel.ini"
        try file("/.android/avd/Pixel.avd/config.ini", "image.sysdir.1=system-images/a/b/c/\n")
        func paths(_ path: String) throws -> [String]? {
            try file("/.android/avd/Pixel.ini", "path=\(path)\npath.rel=avd/Pixel.avd\n")
            return DiskProbe.androidEmulators(home: home, now: Date(), processes: []).items.first?.paths
        }
        #expect(try paths("/Users/x/.android/avd/Pixel.avd") == [folder, ini])
        #expect(DiskProbe.emulators(home: home, sdk: "/sdk").users == ["/sdk/system-images/a/b/c": ["Pixel"]], "and its image is in use")
        let away = "/Volumes/\(UUID().uuidString)"
        #expect(try paths(away + "/Pixel.avd") == [folder], "on a disk that is out it may well stand")
        // A link leads there.
        try fm.createSymbolicLink(atPath: home + "/AVDs", withDestinationPath: away)
        #expect(try paths(home + "/AVDs/Pixel.avd") == [folder])
        let said = DiskProbe.emulators(home: home, sdk: "/sdk")
        #expect(said.users.isEmpty && !said.allRead, "the old folder does not answer for the emulator that is away")
    }

    // MARK: whose it is

    /// A model store he had moved, an emulator or an engine stood in Your folders or among the old files too: counted twice, and gone from there without the question whether
    /// it runs.
    @Test func whatAnotherSectionRemovesIsOfferedNowhereElse() throws {
        let store = home + "/Models/ollama", link = home + "/link", lm = home + "/Models/lm", engine = home + "/Games/UE_5.8", old = store + "/blobs/sha256-aa", film = lm + "/films/summer.mov"
        // Ollama is told of its store by a link.
        // Of one he had tried months ago and emptied, and of a folder of his that lives on.
        for folder in ["/Downloads/test/blobs", "/Downloads/test/manifests"] { try fm.createDirectory(atPath: home + folder, withIntermediateDirectories: true) }
        try file("/.ollama/logs/server.log", [link, home + "/Downloads/test", home + "/Movies"].map { "time=x level=INFO msg=\"server config\" env=\"map[OLLAMA_HOST:http://127.0.0.1:11434 OLLAMA_MODELS:\($0) OLLAMA_NOPRUNE:false]\"\n" }.joined())
        try file("/.lmstudio/settings.json", #"{"downloadsFolder": "\#(lm)"}"#)
        for f in ["/Models/ollama/blobs/sha256-aa", "/Models/lm/maker/model/m.gguf", "/Models/lm/films/summer.mov", "/AVD/Pixel.avd/disk.img", "/Movies/blobs/sha256-bb", "/Movies/clip.mov"] { try file(f, bytes: 200_000) }
        for f in ["/Models/notes", "/Downloads/a"] { try file(f) }
        try file("/Games/UE_5.8/" + DiskRules.engineMarker, "{}")
        try file("/Library/Application Support/Epic/UnrealEngineLauncher/LauncherInstalled.dat", #"{"InstallationList": [{"InstallLocation": "\#(engine)", "AppName": "UE_5.8"}]}"#)
        try file("/.android/avd/Pixel.ini", "path=\(home)/AVD/Pixel.avd\n")
        try fm.createSymbolicLink(atPath: link, withDestinationPath: store)
        let offered = OwnFolderList.offeredElsewhere(home: home), defaults = MemoryDefaults()
        for held in [store, home + "/Models", store + "/blobs", link, lm, lm + "/maker", home + "/.android/avd", engine, home + "/Games", home + "/Movies/blobs"] {
            #expect(OwnFolderList.add(held, home: home, offered: offered, defaults: defaults)?.why == .alreadyOffered, "\(held)")
        }
        #expect(OwnFolderList.add(lm + "/films", home: home, offered: offered, defaults: defaults) == nil, "a folder of his that LM Studio points at may hold other things")
        #expect(OwnFolderList.add(home + "/Downloads", home: home, offered: offered, defaults: defaults) == nil, "a store given up keeps nothing off")
        let listed = DiskProbe.oldFiles(.deep, home: home, own: [], minimum: 100_000, touched: { _ in .distantPast }).items.map(\.target)
        #expect(listed.sorted() == [film, home + "/Movies/clip.mov"], "no piece of an emulator he moved either")

        // Moved there after his folder was added, or after the old files were listed.
        let log = Log()
        var asked = actions(log)
        asked.offeredElsewhere = { OwnFolderList.offeredElsewhere(home: $0) }
        asked.stillUntouched = { _, _ in true }
        let his = [home + "/Models", lm + "/films"]
        asked.ownFolders = { his }
        func row(_ c: DiskCategory, _ target: String, _ path: String) -> DiskItem { DiskItem(category: c, target: target, label: "x", paths: [path], bytes: 1, ticked: true) }
        #expect(problems(row(.oldFiles, old, old), asked) == [.outsideTheSafeFolders(old)])
        #expect(log.all.isEmpty)
        // Of a folder of his that child alone stays.
        var mixed = row(.ownFolders, home + "/Models", store)
        mixed.paths.append(home + "/Models/notes")
        #expect(DiskProbe.remove([mixed], home: home, actions: asked).partly.first?.problems == [.outsideTheSafeFolders(store)] && log.all == ["trash " + home + "/Models/notes"])
        #expect(DiskProbe.remove([row(.ownFolders, lm + "/films", film)], home: home, actions: asked).done.count == 1)
        // The emulator he moved has no section of its own: it goes with a folder of his, but not while it runs, and never in pieces.
        let avd = home + "/AVD/Pixel.avd"
        #expect(OwnFolderList.add(home + "/AVD", home: home, offered: offered, defaults: defaults) == nil)
        #expect(problems(row(.oldFiles, avd + "/disk.img", avd + "/disk.img"), asked) == [.outsideTheSafeFolders(avd + "/disk.img")])
        asked.ownFolders = { [avd.replacing("/Pixel.avd", with: "")] }
        asked.processes = { [AIModels.RunningCommand(path: "/x/emulator/qemu-system-aarch64", args: ["-avd", "Pixel"])] }
        #expect(problems(row(.ownFolders, home + "/AVD", avd), asked) == [.refused(.appRunning("Android Emulator"))])
        asked.processes = { nil }
        #expect(problems(row(.ownFolders, home + "/AVD", avd), asked) == [.refused(.processesUnread)])
        // One macOS gives no arguments of may be this one, and a file of it held open says that it runs (T252).
        asked.processes = { [AIModels.RunningCommand(path: "/x/emulator/qemu-system-aarch64", args: [])] }
        #expect(problems(row(.ownFolders, home + "/AVD", avd), asked) == [.refused(.processesUnread)])
        asked.processes = { [] }
        let held = try #require(FileHandle(forReadingAtPath: avd + "/disk.img"))
        #expect(problems(row(.ownFolders, home + "/AVD", avd), asked) == [.refused(.appRunning("Android Emulator"))])
        try held.close()
        asked.processes = { [] }
        #expect(DiskProbe.remove([row(.ownFolders, home + "/AVD", avd)], home: home, actions: asked).done.count == 1 && !fm.fileExists(atPath: avd))
    }

    /// Android Studio is told of an emulator's folder by a link: compared as named alone, its disk image stood among the old files, and with a folder of his it went while it ran.
    /// His own folder may be such a link too: what is in it was counted twice.
    @Test func whatALinkNamesIsKnownWhereItLies() throws {
        let avd = home + "/Big/AVDs/Pixel.avd", disk = avd + "/disk.img", link = home + "/AVDs", log = Log(), defaults = MemoryDefaults()
        for f in ["/Big/AVDs/Pixel.avd/disk.img", "/Movies/raw/a.mov"] { try file(f, bytes: 200_000) }
        try file("/.android/avd/Pixel.ini", "path=\(link)/Pixel.avd\n")
        try fm.createSymbolicLink(atPath: link, withDestinationPath: home + "/Big/AVDs")
        try fm.createSymbolicLink(atPath: home + "/raw", withDestinationPath: home + "/Movies/raw")
        func listed(_ own: [String]) -> [String] { DiskProbe.oldFiles(.deep, home: home, own: own, minimum: 100_000, touched: { _ in .distantPast }).items.map(\.target) }
        #expect(listed([]) == [home + "/Movies/raw/a.mov"])
        #expect(OwnFolderList.add(home + "/raw", home: home, offered: [], defaults: defaults) == nil)
        #expect(listed(OwnFolderList.ownPlaces(home: home, defaults)).isEmpty, "its own folder's row counts it")

        var asked = actions(log)
        let big = home + "/Big"
        asked.stillUntouched = { _, _ in true }
        asked.ownFolders = { [big] }
        asked.processes = { [AIModels.RunningCommand(path: "/x/emulator/qemu-system-aarch64", args: ["-avd", "Pixel"])] }
        func row(_ c: DiskCategory, _ target: String, _ path: String) -> DiskItem { DiskItem(category: c, target: target, label: "x", paths: [path], bytes: 1, ticked: true) }
        #expect(problems(row(.oldFiles, disk, disk), asked) == [.outsideTheSafeFolders(disk)])
        #expect(problems(row(.ownFolders, big, big + "/AVDs"), asked) == [.refused(.appRunning("Android Emulator"))])
        #expect(log.all.isEmpty && fm.fileExists(atPath: disk))
    }

    /// The disk was taken out since the scan: "Removed" stood there for a folder of his that was only out of reach.
    @Test func whatLiesOnADiskThatIsOutIsNotSaidToBeRemoved() throws {
        let away = "/Volumes/\(UUID().uuidString)/x", log = Log()
        for c in [DiskCategory.ownFolders, .aiModels, .unrealEngines] {
            let row = DiskItem(category: c, target: away, label: "x", paths: [away + "/a"], bytes: 1, ticked: true)
            #expect(problems(row, actions(log)) == [.refused(.gone)], "\(c)")
        }
        // A cache that a link leads to that disk.
        let caches = home + "/.gradle/caches"
        try fm.createDirectory(atPath: home + "/.gradle", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: caches, withDestinationPath: away)
        #expect(problems(DiskItem(category: .devCaches, target: caches, label: "x", paths: [caches + "/8.10"], bytes: 1, ticked: true), actions(log)) == [.refused(.gone)])
        // Gone from a disk that is here.
        let gone = DiskItem(category: .ownFolders, target: home + "/Gone", label: "x", paths: [home + "/Gone/a"], bytes: 1, ticked: true)
        #expect(problems(gone, actions(log)) == [.refused(.gone)] && log.all.isEmpty)
    }

    /// Asked for each child, the look for a project in the folder listed a Downloads of 2,000 entries 2,000 times.
    @Test func aFolderOfHisIsJudgedOnce() throws {
        for i in 0..<20 { try file("/Downloads/f\(i)") }
        let folder = home + "/Downloads", row = DiskProbe.ownFolders([folder], now: Date()).items[0], asked = Log()
        var judge = actions()
        judge.ownFolders = { [folder] }
        judge.holdsProject = { asked.add($0); return false }
        let out = DiskProbe.remove([row], home: home, actions: judge)
        #expect(out.done == [row.id] && row.paths.count == 20 && asked.all.count <= 2, "as named and where it leads: \(asked.all.count)")
    }
}
