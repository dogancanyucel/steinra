import Foundation
import Synchronization
import Testing
@testable import PulseCore
@testable import PulseProbes

/// The remover against a real temporary folder tree: what reaches the mover is exactly what the guard allows.
@Suite struct DiskProbeTests {
    final class Log: Sendable {
        let calls = Mutex<[String]>([])
        func add(_ s: String) { calls.withLock { $0.append(s) } }
        var all: [String] { calls.withLock { $0 } }
    }

    let home: String
    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-disk-\(UUID().uuidString)").path
        let fm = FileManager.default
        for d in ["/Library/Developer/Xcode/DerivedData/Pulse-abcdefghijklmnopqrstuvwxyzab", "/Library/Caches/pip/http",
                  "/Library/Caches/pip/wheels", "/Desktop/Projects/Film/renders/shot1", "/Desktop/Projects/Film/renders/shot2",
                  "/Documents/thesis", "/.Trash/old"] {
            try fm.createDirectory(atPath: home + d, withIntermediateDirectories: true)
        }
        fm.createFile(atPath: home + "/Desktop/Projects/Film/renders/shot1/FINISHED", contents: Data())
        // Hidden files beside the folders: skipping "descendants" of a file once cut the real walk to 823 of 32,844.
        for f in ["/Desktop/Projects/.DS_Store", "/Desktop/Projects/Film/.DS_Store", "/Desktop/Projects/Film/renders/.DS_Store",
                  "/Desktop/Projects/Film/renders/.a", "/Desktop/Projects/Film/renders/.z"] {
            fm.createFile(atPath: home + f, contents: Data())
        }
        fm.createFile(atPath: home + "/Library/Caches/pip/http/blob", contents: Data(count: 10_000))
        try fm.createSymbolicLink(atPath: home + "/Library/Developer/Xcode/DerivedData/evil", withDestinationPath: home + "/Documents")
    }

    private func recorder(_ log: Log, simExit: Int32 = 0, tmutilExit: Int32 = 0) -> DiskProbe.Actions {
        DiskProbe.Actions(moveToTrash: { log.add("trash " + $0) }, erase: { log.add("erase " + $0) },
                          run: { (tool: String, args: [String]) -> (Int32, Refusal?) in
                              log.add(([tool] + args).joined(separator: " "))
                              let code = tool.hasSuffix("xcrun") ? simExit : tmutilExit
                              return (code, code == 0 ? nil : .exitedSilently(tool: (tool as NSString).lastPathComponent, code: code)) },
                          admin: { log.add("admin " + $0) },
                          hasFinishedFile: { FileManager.default.fileExists(atPath: $0 + "/FINISHED") })
    }

    @Test func scanningACacheOffersItsChildrenNotTheFolder() {
        let g = DiskProbe.scan(.pip, home: home)
        #expect(g.items.count == 1)
        #expect(g.items[0].paths == [home + "/Library/Caches/pip/http", home + "/Library/Caches/pip/wheels"])
        #expect((g.items[0].bytes ?? 0) >= 10_000)
        // Written a moment ago: in use, so not ticked (T73).
        #expect(g.items[0].use.state == .inUse)
        #expect(g.items[0].use.fact?.date != nil)
        #expect(!g.items[0].ticked)
    }

    /// T129: each engine version's `Saved/Crashes` is one row of its crash folders; `Common`, `Editor` and a file beside
    /// them add no row and leave the section readable, and the remover reaches only the crash folders.
    @Test func unrealCrashReportsAreOneRowPerEngineVersion() throws {
        let fm = FileManager.default
        let unreal = home + "/Library/Application Support/Epic/UnrealEngine"
        #expect(DiskProbe.scan(.crashReports, home: home).note == .noCrashReports, "no Unreal at all")
        for d in ["/5.8/Saved/Crashes/CrashReport-UE-a", "/5.8/Saved/Crashes/CrashReport-UE-b", "/5.8/Saved/Config/MacEditor",
                  "/5.5/Saved/Crashes/CrashReport-UE-c", "/5.9/Saved/Logs", "/Common/DerivedDataCache", "/Editor"] {
            try fm.createDirectory(atPath: unreal + d, withIntermediateDirectories: true)
        }
        fm.createFile(atPath: unreal + "/5.8/Saved/Crashes/CrashReport-UE-a/UEMinidump.dmp", contents: Data(count: 50_000))
        fm.createFile(atPath: unreal + "/XmlConfigCache-UE_5.8.bin", contents: Data())
        let g = DiskProbe.scan(.crashReports, home: home)
        #expect(g.note == nil)
        // Both in use (written a moment ago): the larger first.
        #expect(g.items.map(\.target) == [unreal + "/5.8/Saved/Crashes", unreal + "/5.5/Saved/Crashes"])
        #expect(g.items[0].paths == [unreal + "/5.8/Saved/Crashes/CrashReport-UE-a", unreal + "/5.8/Saved/Crashes/CrashReport-UE-b"])
        #expect((g.items[0].bytes ?? 0) >= 50_000)
        #expect(g.items[0].use.state == .inUse && !g.items[0].ticked, "a crash written a moment ago is still being looked into")

        let log = Log()
        var row = g.items[0]
        row.paths.append(unreal + "/5.8/Saved/Config/MacEditor")
        let out = DiskProbe.remove([row], home: home, actions: recorder(log))
        #expect(log.all == ["trash " + unreal + "/5.8/Saved/Crashes/CrashReport-UE-a", "trash " + unreal + "/5.8/Saved/Crashes/CrashReport-UE-b"])
        #expect(out.failed.first?.problems == [.outsideTheSafeFolders(unreal + "/5.8/Saved/Config/MacEditor")])
    }

    /// The hub's shared layout as huggingface_hub writes it (measured on the owner's Mac 2026-11-21): a model's
    /// `blobs/<sha>` and its snapshot file link to `hub/blobs/<2 hex>/<sha256>`, beside a `.refs` and a `.lock`.
    @Test func aHuggingFaceModelCountsAndTakesItsSharedWeights() throws {
        let fm = FileManager.default
        let hub = home + "/.cache/huggingface/hub"
        let weights = hub + "/blobs/bb/bb5f"
        let shared = hub + "/blobs/aa/aa01"
        try fm.createDirectory(atPath: hub + "/blobs/bb", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: hub + "/blobs/aa", withIntermediateDirectories: true)
        fm.createFile(atPath: weights, contents: Data(count: 2_000_000))
        fm.createFile(atPath: weights + ".refs", contents: Data("models--Qwen--Q/blobs/fdf7".utf8))
        fm.createFile(atPath: weights + ".lock", contents: Data())
        fm.createFile(atPath: shared, contents: Data(count: 300_000))
        for m in ["models--Qwen--Q", "models--gpt2"] {
            try fm.createDirectory(atPath: hub + "/\(m)/snapshots/rev1", withIntermediateDirectories: true)
            try fm.createDirectory(atPath: hub + "/\(m)/blobs", withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: hub + "/\(m)/blobs/tok", withDestinationPath: "../../blobs/aa/aa01")
        }
        try fm.createSymbolicLink(atPath: hub + "/models--Qwen--Q/blobs/fdf7", withDestinationPath: "../../blobs/bb/bb5f")
        try fm.createSymbolicLink(atPath: hub + "/models--Qwen--Q/snapshots/rev1/model.safetensors",
                                  withDestinationPath: "../../../blobs/bb/bb5f")

        let g = DiskProbe.scan(.huggingFace, home: home)
        let qwen = try #require(g.items.first { $0.label == "Qwen/Q" })
        let gpt2 = try #require(g.items.first { $0.label == "gpt2" })
        #expect(qwen.paths == [hub + "/models--Qwen--Q", weights, weights + ".refs", weights + ".lock"])
        #expect((qwen.bytes ?? 0) >= 2_000_000, "the weights in the shared folder are counted")
        #expect(gpt2.paths == [hub + "/models--gpt2"], "a file both models link to stays")
        // macOS moves a file's last-read date only on the first read after a write (measured 2026-11-22), so it cannot
        // say when a model was last loaded: the use is unknown, and an unknown row is never ticked.
        #expect([qwen, gpt2].allSatisfy { $0.use.state == .unknown && !$0.ticked })
        #expect((gpt2.bytes ?? 0) < 300_000)

        let log = Log()
        let out = DiskProbe.remove([qwen], home: home, actions: recorder(log))
        #expect(log.all == qwen.paths.map { "trash " + $0 }, "the shared files pass the guard and reach the Trash")
        #expect(out.done == [qwen.id])
    }

    @Test func hubFilesNoModelUsesAreOneRowAndAFreshDownloadIsLeftAlone() throws {
        let fm = FileManager.default
        let store = home + "/.cache/huggingface/hub/blobs"
        try fm.createDirectory(atPath: store + "/cc", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: store + "/ee", withIntermediateDirectories: true)
        fm.createFile(atPath: store + "/.huggingface-shared-blobs", contents: Data("1".utf8))
        fm.createFile(atPath: store + "/cc/gone", contents: Data(count: 50_000))
        fm.createFile(atPath: store + "/cc/gone.refs", contents: Data())
        fm.createFile(atPath: store + "/ee/new", contents: Data(count: 50_000))
        let old = Date().addingTimeInterval(-3 * 86_400)
        for f in ["/cc/gone", "/cc/gone.refs", "/.huggingface-shared-blobs"] {
            try fm.setAttributes([.modificationDate: old], ofItemAtPath: store + f)
        }
        let g = DiskProbe.scan(.huggingFace, home: home)
        let row = try #require(g.items.first { $0.label == .huggingFaceUnused(1) })
        #expect(row.paths == [store + "/cc/gone", store + "/cc/gone.refs"], "the fresh download and the marker stay")
        // A leftover nothing links to: ticked (T73, owner 2026-11-22 "leftovers and what is not used").
        #expect(row.use.state == .leftover && row.ticked)
        let log = Log()
        _ = DiskProbe.remove([row], home: home, actions: recorder(log))
        #expect(log.all == row.paths.map { "trash " + $0 })
    }

    /// T45 against a real folder tree: what each scan lists, by made-up dates (the date a file arrived in its folder
    /// cannot be set) and a 1 kB floor instead of 500 MB.
    @Test func theOldFileScansListOnlyOldLargePlainFilesInTheirFolders() throws {
        let fm = FileManager.default
        let now = Date()
        func file(_ rel: String, _ size: Int = 16_384) throws {
            try fm.createDirectory(atPath: home + "/" + (rel as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: home + "/" + rel, contents: Data(repeating: 1, count: size))
        }
        for f in ["Downloads/old.iso", "Downloads/new.iso", "Documents/half.zip", "top.iso", "Library/Mail/old.mbox",
                  "Desktop/Projects/Film/old.mov", "Movies/.hidden/old.mov", "Documents/Tool.app/Contents/old.bin", "Pictures/old.heic"] {
            try file(f)
        }
        try file("Downloads/small.bin", 10)
        // APFS gives the 10-byte file a whole 4 kB block: the floor sits above that, below the 16 kB files.
        #expect((try URL(fileURLWithPath: home + "/Downloads/small.bin").resourceValues(forKeys: [.totalFileAllocatedSizeKey])
                    .totalFileAllocatedSize ?? 0) < 10_000)
        try fm.createSymbolicLink(atPath: home + "/Movies/link.mbox", withDestinationPath: home + "/Library/Mail/old.mbox")
        let monthsAgo: [String: Int] = ["new.iso": 0, "half.zip": 6]
        let touched: (URL) -> Date? = { u in
            Calendar.current.date(byAdding: .month, value: -(monthsAgo[u.lastPathComponent] ?? 24), to: now)
        }
        func listed(_ d: OldFiles.Depth) -> [String] {
            DiskProbe.oldFiles(d, home: home, now: now, minimum: 10_000, touched: touched).items.map { String($0.target.dropFirst(home.count + 1)) }.sorted()
        }
        #expect(listed(.quick) == ["Documents/half.zip", "Downloads/old.iso"])
        // T130 (owner 2026-12-13): every large file, old or not, anywhere but Library, Projects, hidden folders and packages.
        #expect(listed(.deep) == ["Documents/half.zip", "Downloads/new.iso", "Downloads/old.iso", "Pictures/old.heic", "top.iso"])
        let deep = DiskProbe.oldFiles(.deep, home: home, now: now, minimum: 10_000, touched: touched)
        #expect(deep.note == .oldFiles(.deep) && deep.items.allSatisfy { !$0.ticked })
        #expect(deep.items.last?.target == home + "/Downloads/new.iso" && deep.items.last?.use.state == .inUse,
                "a file opened today is listed last, marked in use")
        let unread = DiskProbe.oldFiles(.deep, home: home, now: now, minimum: 10_000, touched: { _ in nil })
        #expect(unread.items.count == 5 && unread.items.allSatisfy { $0.use == .unknown }, "dates unread: listed, use unknown")
        #expect(DiskProbe.oldFiles(.quick, home: home, now: now, minimum: 10_000, touched: { _ in nil }).items.isEmpty)
        let g = DiskProbe.oldFiles(.quick, home: home, now: now, minimum: 10_000, touched: touched)
        #expect(g.note == .oldFiles(.quick))
        #expect(g.items.allSatisfy { !$0.ticked })
        #expect(g.items.map(\.label) == [.oldFile(path: "~/Downloads/old.iso"), .oldFile(path: "~/Documents/half.zip")],
                "the longest untouched first (T73), and the label says ~/")
        #expect(g.items.map(\.use.fact) == [.opened(touched(URL(fileURLWithPath: "old.iso"))!),
                                            .opened(touched(URL(fileURLWithPath: "half.zip"))!)])
    }

    @Test func anOldFileGoesOnlyThroughItsOwnGuardAndOnlyIfStillUntouched() {
        let log = Log()
        func old(_ rel: String) -> DiskItem {
            DiskItem(category: .oldFiles, target: home + rel, label: "x", paths: [home + rel], bytes: 600_000_000, ticked: true,
                     use: DiskUse(.opened(Date(timeIntervalSince1970: 1_700_000_000)), now: Date()))
        }
        var actions = recorder(log)
        let seen = Log()
        actions.stillUntouched = { p, scanned in
            seen.add("\(scanned.map { $0.timeIntervalSince1970 } ?? -1)")
            return p.hasSuffix("moved.iso") ? nil : !p.hasSuffix("opened.iso")
        }
        let items = [old("/Downloads/old.iso"), old("/Downloads/opened.iso"), old("/Library/Mail/x.mbox"),
                     old("/Library/Caches/pip/http/blob"), old("/Downloads/moved.iso")]
        let out = DiskProbe.remove(items, home: home, actions: actions)
        #expect(log.all == ["trash " + home + "/Downloads/old.iso"], "a cache root is no way in for an old file")
        #expect(out.done == [items[0].id, items[4].id], "a file already gone is not a failure")
        #expect(out.failed.map(\.problems) == [[.touchedSinceTheScan(home + "/Downloads/opened.iso")],
                                                [.outsideTheSafeFolders(home + "/Library/Mail/x.mbox")],
                                                [.outsideTheSafeFolders(home + "/Library/Caches/pip/http/blob")]])
        #expect(out.movedToTrash == 600_000_000, "and frees nothing here")
        #expect(seen.all == ["1700000000.0", "1700000000.0", "1700000000.0"], "the recheck gets the date the scan read")
    }

    /// The real date reader: a file that arrived today is not old, whatever its last read and change say.
    @Test func aFileThatArrivedTodayIsNeverOldOnTheDisk() throws {
        let fm = FileManager.default
        let p = home + "/Downloads/copied.iso"
        try fm.createDirectory(atPath: home + "/Downloads", withIntermediateDirectories: true)
        fm.createFile(atPath: p, contents: Data(repeating: 1, count: 8_192))
        var times = [timespec(tv_sec: 1_600_000_000, tv_nsec: 0), timespec(tv_sec: 1_600_000_000, tv_nsec: 0)]
        #expect(utimensat(AT_FDCWD, p, &times, 0) == 0)
        let v = try URL(fileURLWithPath: p).resourceValues(forKeys: [.contentModificationDateKey])
        #expect(v.contentModificationDate == Date(timeIntervalSince1970: 1_600_000_000), "the setup really set the old dates")
        #expect(!DiskProbe.isStillUntouched(p, home: home, scanned: Date(timeIntervalSince1970: 1_600_000_000), minimum: 1_000),
                "arrived after the date the scan read")
        #expect(!OldFiles.isOld(DiskProbe.lastTouched(URL(fileURLWithPath: p)), depth: .quick, now: Date()))
        let arrived = DiskProbe.lastTouched(URL(fileURLWithPath: p))
        #expect(DiskProbe.isStillUntouched(p, home: home, scanned: arrived, minimum: 1_000), "untouched since the scan saw it")
        #expect(!DiskProbe.isStillUntouched(home + "/Downloads", home: home, scanned: nil, minimum: 0), "a folder is never a listed file")
    }

    @Test func scanningRendersFindsOnlyFoldersWithAFinishedFile() {
        let g = DiskProbe.scan(.renders, home: home)
        #expect(g.items.map(\.paths) == [[home + "/Desktop/Projects/Film/renders/shot1"]])
        #expect(g.items.allSatisfy { !$0.ticked })
    }

    @Test func onlyGuardedPathsReachTheTrash() {
        let log = Log()
        let dd = home + "/Library/Developer/Xcode/DerivedData"
        let items = [
            DiskItem(category: .derivedData, target: dd + "/Pulse", label: "Pulse", paths: [dd + "/Pulse-abcdefghijklmnopqrstuvwxyzab"], bytes: 5, ticked: true),
            DiskItem(category: .derivedData, target: dd + "/evil", label: "evil", paths: [dd + "/evil"], bytes: 1, ticked: true),
            DiskItem(category: .pip, target: "x", label: "forged", paths: [home + "/Documents/thesis"], bytes: 1, ticked: true),
            DiskItem(category: .renders, target: "r1", label: "shot1", paths: [home + "/Desktop/Projects/Film/renders/shot1"], bytes: 7, ticked: true),
            DiskItem(category: .renders, target: "r2", label: "shot2", paths: [home + "/Desktop/Projects/Film/renders/shot2"], bytes: 1, ticked: true),
        ]
        let out = DiskProbe.remove(items, home: home, actions: recorder(log))
        #expect(log.all == ["trash " + dd + "/Pulse-abcdefghijklmnopqrstuvwxyzab", "trash " + home + "/Desktop/Projects/Film/renders/shot1"])
        #expect(out.done == ["derivedData:" + dd + "/Pulse", "renders:r1"])
        #expect(out.failed.count == 3)
        #expect(out.movedToTrash == 12)
        #expect(out.erased == 0)
    }

    @Test func emptyingTheTrashErasesOnlyItsChildren() {
        let log = Log()
        let item = DiskItem(category: .trash, target: home + "/.Trash", label: "Trash",
                            paths: [home + "/.Trash/old", home + "/.Trash", home + "/Documents/thesis"], bytes: 9, ticked: true)
        let out = DiskProbe.remove([item], home: home, actions: recorder(log))
        #expect(log.all == ["erase " + home + "/.Trash/old"])
        #expect(out.done.isEmpty, "a refused path fails the item, so its size is never reported as freed")
        #expect(out.erased == 0)
    }

    @Test func simulatorAndSnapshotIdsAreCheckedBeforeAnyCommandRuns() {
        let log = Log()
        let udid = "11111111-1111-1111-1111-111111111111"
        let items = [DiskItem(category: .simulators, target: udid, label: "iPhone", paths: [], bytes: 3, ticked: true),
                     DiskItem(category: .simulators, target: "x; rm -rf ~", label: "bad", paths: [], bytes: 1, ticked: true),
                     DiskItem(category: .snapshots, target: "2026-11-12-010203", label: "s", paths: [], bytes: nil, ticked: true),
                     DiskItem(category: .snapshots, target: "2026-11-12'; rm -rf ~", label: "bad", paths: [], bytes: nil, ticked: true)]
        let out = DiskProbe.remove(items, home: home, actions: recorder(log))
        #expect(log.all == ["/usr/bin/xcrun simctl delete " + udid, "/usr/bin/tmutil deletelocalsnapshots 2026-11-12-010203"])
        #expect(out.done.count == 2)
        #expect(out.erased == 3)
    }

    /// tmutil refusing without root falls back to macOS's password prompt — never silently skipped.
    @Test func aSnapshotTmutilRefusesGoesThroughTheAdminPrompt() {
        let log = Log()
        let item = DiskItem(category: .snapshots, target: "2026-11-12-010203", label: "s", paths: [], bytes: nil, ticked: true)
        _ = DiskProbe.remove([item], home: home, actions: recorder(log, tmutilExit: 1))
        #expect(log.all.last == "admin /usr/bin/tmutil deletelocalsnapshots '2026-11-12-010203'")
    }

    /// T134: a runtime row runs `simctl runtime delete` with its own id, and a target that is not an id runs nothing.
    @Test func aRuntimeRowDeletesTheRuntimeByItsIdOnly() {
        let log = Log()
        let id = "3E07895D-0CA1-4EC8-812D-35538F281F5F"
        let items = [DiskItem(category: .simulators, target: DiskRules.runtimePrefix + id, label: .simRuntime("iOS 26.5"),
                              paths: [], bytes: 8, ticked: true),
                     DiskItem(category: .simulators, target: DiskRules.runtimePrefix + "x; rm -rf ~", label: "bad", paths: [],
                              bytes: 1, ticked: true)]
        let out = DiskProbe.remove(items, home: home, actions: recorder(log))
        #expect(log.all == ["/usr/bin/xcrun simctl runtime delete " + id])
        #expect(out.done.count == 1 && out.failed.count == 1)
        #expect(out.erased == 8)
    }

    /// T134: Zen's store and the Launcher's vault are offered whole, never ticked by a scan, and the remover reaches
    /// their children only - never Zen's server under `Install`.
    @Test func zenAndTheVaultCacheAreListedUntickedAndOnlyTheirChildrenGo() throws {
        let fm = FileManager.default, log = Log()
        let zen = DiskRules.unrealZen(home: home)
        try fm.createDirectory(atPath: zen + "/cas", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: home + "/Library/Application Support/Epic/UnrealEngine/Common/Zen/Install", withIntermediateDirectories: true)
        let g = DiskProbe.scan(.appCaches, home: home)
        let row = try #require(g.items.first { $0.target == zen })
        #expect(row.paths == [zen + "/cas"])
        #expect(!row.ticked)
        let install = home + "/Library/Application Support/Epic/UnrealEngine/Common/Zen/Install"
        var bad = row
        bad.paths = [install, zen + "/cas"]
        _ = DiskProbe.remove([bad], home: home, actions: recorder(log))
        #expect(log.all == ["trash " + zen + "/cas"])
        #expect(DiskRules.isRemovable(DiskRules.epicVaultCache + "/Lyra_5.8", home: home, hasFinishedFile: { _ in false }))
        #expect(!DiskRules.isRemovable(DiskRules.epicVaultCache, home: home, hasFinishedFile: { _ in false }))
    }

    @Test func aFailedSimulatorDeleteIsReportedNotCounted() {
        let log = Log()
        let item = DiskItem(category: .simulators, target: "11111111-1111-1111-1111-111111111111", label: "iPhone", paths: [], bytes: 3, ticked: true)
        let out = DiskProbe.remove([item], home: home, actions: recorder(log, simExit: 1))
        #expect(out.done.isEmpty)
        #expect(out.failed.count == 1)
        #expect(out.erased == 0)
    }

    /// T17: the date folder an archive leaves empty follows it to the Trash; one still holding an archive stays. The
    /// mover really removes here, so the folder is seen empty exactly as on the Mac.
    @Test func anArchiveDateFolderLeftEmptyFollowsItsLastArchiveToTheTrash() throws {
        let fm = FileManager.default, log = Log()
        let archives = home + "/Library/Developer/Xcode/Archives"
        for a in ["/2026-10-22/A.xcarchive", "/2026-10-12/B.xcarchive", "/2026-10-12/C.xcarchive", "/2026-10-13/D.xcarchive"] {
            try fm.createDirectory(atPath: archives + a, withIntermediateDirectories: true)
        }
        fm.createFile(atPath: archives + "/2026-10-22/.DS_Store", contents: Data())
        var actions = recorder(log)
        actions.moveToTrash = { p in
            if p.hasSuffix("D.xcarchive") { throw CocoaError(.fileWriteNoPermission) }
            log.add("trash " + p); try FileManager.default.removeItem(atPath: p)
        }
        let items = ["2026-10-22/A", "2026-10-12/B", "2026-10-13/D"].map { (a: String) -> DiskItem in
            DiskItem(category: .archives, target: archives + "/" + a, label: .plain(a), paths: [archives + "/" + a + ".xcarchive"],
                     bytes: 1, ticked: true)
        }
        let out = DiskProbe.remove(items, home: home, actions: actions)
        #expect(log.all == ["trash " + archives + "/2026-10-22/A.xcarchive", "trash " + archives + "/2026-10-22",
                            "trash " + archives + "/2026-10-12/B.xcarchive"])
        #expect(fm.fileExists(atPath: archives + "/2026-10-12/C.xcarchive"))
        #expect(fm.fileExists(atPath: archives + "/2026-10-13"), "a failed archive move never takes its folder")
        #expect(out.done.count == 2)
        #expect(out.failed.count == 1)
    }

    /// A date folder already empty (left by Xcode's Organizer or before T17) is offered as its own unticked row; a
    /// plain file in Archives is not a date folder and is never offered.
    @Test func scanningArchivesOffersADateFolderThatIsAlreadyEmpty() throws {
        let fm = FileManager.default
        let archives = home + "/Library/Developer/Xcode/Archives"
        try fm.createDirectory(atPath: archives + "/2026-10-12/B.xcarchive", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: archives + "/2026-10-22", withIntermediateDirectories: true)
        fm.createFile(atPath: archives + "/2026-10-22/.DS_Store", contents: Data())
        fm.createFile(atPath: archives + "/notes.txt", contents: Data())
        let g = DiskProbe.scan(.archives, home: home)
        // The empty folder is a leftover, so it comes first (T73); archives are never ticked.
        #expect(g.items.map(\.label) == [.emptyArchiveDay("2026-10-22"), .plain("B · 2026-10-12")])
        #expect(g.items.map(\.paths) == [[archives + "/2026-10-22"], [archives + "/2026-10-12/B.xcarchive"]])
        #expect(g.items.allSatisfy { !$0.ticked })
    }

    /// Removing an empty date folder row never walks one level further up: Archives itself, now empty, stays.
    @Test func removingTheLastEmptyDateFolderNeverTakesArchivesItself() throws {
        let fm = FileManager.default, log = Log()
        let archives = home + "/Library/Developer/Xcode/Archives"
        try fm.createDirectory(atPath: archives + "/2026-10-22", withIntermediateDirectories: true)
        var actions = recorder(log)
        actions.moveToTrash = { p in log.add("trash " + p); try FileManager.default.removeItem(atPath: p) }
        let item = DiskItem(category: .archives, target: archives + "/2026-10-22", label: .emptyArchiveDay("2026-10-22"),
                            paths: [archives + "/2026-10-22"], bytes: 0, ticked: true)
        let out = DiskProbe.remove([item], home: home, actions: actions)
        #expect(log.all == ["trash " + archives + "/2026-10-22"])
        #expect(fm.fileExists(atPath: archives))
        #expect(out.done.count == 1)
    }

    /// A path gone between the scan and the click (Homebrew's own cleanup, a parent render folder moved first) is not a
    /// failure; an item whose every path was gone frees nothing, so it adds no bytes. Any other error still fails.
    @Test func aPathAlreadyGoneIsNotAFailureAndFreesNothing() {
        let log = Log()
        let pip = home + "/Library/Caches/pip"
        var actions = recorder(log)
        actions.moveToTrash = { p in
            if p.hasSuffix("/gone") { throw CocoaError(.fileNoSuchFile) }
            if p.hasSuffix("/locked") { throw CocoaError(.fileWriteNoPermission) }
            log.add("trash " + p)
        }
        actions.erase = { _ in throw CocoaError(.fileNoSuchFile) }
        let items = [
            DiskItem(category: .pip, target: "a", label: "part", paths: [pip + "/http", pip + "/gone"], bytes: 10, ticked: true),
            DiskItem(category: .pip, target: "b", label: "all", paths: [pip + "/gone"], bytes: 7, ticked: true),
            DiskItem(category: .pip, target: "c", label: "locked", paths: [pip + "/locked"], bytes: 3, ticked: true),
            DiskItem(category: .trash, target: home + "/.Trash", label: "Trash", paths: [home + "/.Trash/old"], bytes: 4, ticked: true),
        ]
        let out = DiskProbe.remove(items, home: home, actions: actions)
        #expect(out.done == ["pip:a", "pip:b", "trash:" + home + "/.Trash"])
        #expect(out.failed.map(\.label) == ["locked"])
        #expect(out.movedToTrash == 10)
        #expect(out.erased == 0)
    }

    /// A folder that exists but cannot be listed is not empty (T39 section 7). A locked Archives date folder was read
    /// as empty and offered for the Trash with the archives in it; after its last readable archive went, a folder
    /// listable no more was tidied away the same way. A locked cache folder said "Nothing cached".
    @Test func aFolderThatCannotBeListedIsNeverTakenForEmpty() throws {
        let fm = FileManager.default, log = Log()
        let archives = home + "/Library/Developer/Xcode/Archives"
        let locked = archives + "/2026-10-30", writeOnly = archives + "/2026-10-31", pip = home + "/Library/Caches/pip"
        try fm.createDirectory(atPath: locked + "/Kept.xcarchive", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: writeOnly + "/A.xcarchive", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: writeOnly + "/Other.xcarchive", withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
        defer { for d in [locked, writeOnly, pip] { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: d) } }

        let g = DiskProbe.scan(.archives, home: home)
        #expect(!g.items.contains { $0.paths == [locked] }, "a locked date folder is not offered as empty")
        #expect(g.note == .folderUnread)
        #expect(g.bytes == nil)

        // Write and search, no read: the archive can be moved out, the folder can no longer be listed.
        try fm.setAttributes([.posixPermissions: 0o300], ofItemAtPath: writeOnly)
        var actions = recorder(log)
        actions.moveToTrash = { p in log.add("trash " + p); try FileManager.default.removeItem(atPath: p) }
        let a = DiskItem(category: .archives, target: writeOnly + "/A", label: "A", paths: [writeOnly + "/A.xcarchive"], bytes: 1, ticked: true)
        _ = DiskProbe.remove([a], home: home, actions: actions)
        #expect(log.all == ["trash " + writeOnly + "/A.xcarchive"], "the unlistable date folder stays")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: writeOnly)
        #expect(fm.fileExists(atPath: writeOnly + "/Other.xcarchive"))

        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: pip)
        let p = DiskProbe.scan(.pip, home: home)
        #expect(p.items.isEmpty)
        #expect(p.note == .folderUnread)
        #expect(DiskProbe.scan(.npm, home: home).note == .nothingCached, "a cache folder that is not there is empty")
    }
}
