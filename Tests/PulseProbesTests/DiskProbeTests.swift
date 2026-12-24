import Foundation
import Synchronization
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// The remover against a real temporary folder tree: what reaches the mover is exactly what the guard allows.
@Suite struct DiskProbeTests {
    final class Log: Sendable {
        let calls = Mutex<[String]>([])
        func add(_ s: String) { calls.withLock { $0.append(s) } }
        var all: [String] { calls.withLock { $0 } }
    }

    let made = TestFolder("pulse-disk")
    let home: String
    init() throws {
        home = made.path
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
        #expect(out.partly.first?.problems == [.outsideTheSafeFolders(unreal + "/5.8/Saved/Config/MacEditor")])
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
        // T206: a model downloaded since the scan links to the same weights: they stay, for it and for the files' own row.
        let unused = DiskItem(category: .huggingFace, target: hub + "/blobs", label: .huggingFaceUnused(1), paths: [weights], bytes: 1, ticked: true, use: DiskUse(.noModelUsesThem, now: Date()))
        #expect(DiskProbe.remove([unused], home: home, actions: recorder(Log())).failed.first?.problems == [.touchedSinceTheScan(unused.target)])
        try fm.createDirectory(atPath: hub + "/models--c--d/blobs", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: hub + "/models--c--d/blobs/w", withDestinationPath: "../../blobs/bb/bb5f")
        let later = Log()
        #expect(DiskProbe.remove([qwen], home: home, actions: recorder(later)).failed.first?.problems == [.touchedSinceTheScan(qwen.target)] && later.all.isEmpty)
        #expect(DiskProbe.remove([gpt2], home: home, actions: recorder(later)).done == [gpt2.id], "it takes nothing that is shared")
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

    @Test func anOldFileGoesOnlyThroughItsOwnGuardAndOnlyIfStillUntouched() throws {
        let log = Log()
        try write("/Downloads/old.iso")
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

    /// T284: the list may be days old. "Built 40 days ago" was no yes to moving the folder from under the build that runs in it now.
    @Test func aProjectBuiltSinceTheScanStays() throws {
        let fm = FileManager.default, folder = home + "/Library/Developer/Xcode/DerivedData/Pulse-abcdefghijklmnopqrstuvwxyzab", said = Date(timeIntervalSince1970: 1_800_000_000)
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func removed(built: Date, open: Bool? = false, use: DiskUseFact? = nil) throws -> (went: Bool, why: [DiskProblem]) {
            #expect((["WorkspacePath": "/x", "LastAccessedDate": built] as NSDictionary).write(toFile: folder + "/info.plist", atomically: true))
            let log = Log()
            var actions = recorder(log)
            actions.openFile = { #expect($0 == [folder]); return open }
            let out = DiskProbe.remove([DiskItem(category: .derivedData, target: folder, label: "Pulse", paths: [folder], bytes: 5, ticked: true, use: DiskUse(use ?? .built(said), now: said + 40 * 86_400))], home: home, actions: actions)
            return (log.all == ["trash " + folder], out.failed.flatMap(\.problems))
        }
        #expect(try removed(built: said).went && removed(built: said, open: nil).went)
        for stays in [try removed(built: said + 41 * 86_400), try removed(built: said, open: true), try removed(built: said, open: true, use: .used(said))] {
            #expect(!stays.went && stays.why == [.touchedSinceTheScan(folder)])
        }
        #expect(try removed(built: said + 41 * 86_400, use: .used(said)).went, "a folder dated by its changes is judged by who works in it")
    }

    /// A row that says what it can: what went is counted, and the row reads as partly done, although a path was refused.
    @Test func emptyingTheTrashErasesOnlyItsChildren() {
        let log = Log()
        let item = DiskItem(category: .trash, target: home + "/.Trash", label: "Trash",
                            paths: [home + "/.Trash/old", home + "/.Trash", home + "/Documents/thesis"], bytes: 9, ticked: true)
        let out = DiskProbe.remove([item], home: home, actions: recorder(log))
        #expect(log.all == ["erase " + home + "/.Trash/old"])
        #expect(out.done.isEmpty && out.failed.isEmpty && out.partly.count == 1)
    }

    private func write(_ rel: String, _ bytes: Int = 100_000) throws {
        try FileManager.default.createDirectory(atPath: ((home + rel) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        #expect(FileManager.default.createFile(atPath: home + rel, contents: Data(count: bytes)))
    }
    /// The recorder, with a Trash that really takes and an eraser that really erases.
    private func real(_ log: Log) -> DiskProbe.Actions {
        var a = recorder(log)
        let trash = home + "/.Trash/"
        a.moveToTrash = { log.add("trash " + $0); try FileManager.default.moveItem(atPath: $0, toPath: trash + ($0 as NSString).lastPathComponent) }
        a.erase = { log.add("erase " + $0); try FileManager.default.removeItem(atPath: $0) }
        return a
    }

    /// T206: the Trash was erased by the names of the scan, after the other rows had moved into it: he had emptied it in Finder,
    /// pip's "http" took the free name, and the same press erased it for good.
    @Test func whatTheCleanUpMovesToTheTrashIsNeverErasedWithIt() throws {
        let fm = FileManager.default, log = Log()
        try write("/.Trash/http/last month")
        let trash = try #require(DiskProbe.scan(.trash, home: home).items.first), pip = try #require(DiskProbe.scan(.pip, home: home).items.first)
        #expect(trash.paths.count == 2 && trash.numbers?.count == 2)
        for p in trash.paths { try fm.removeItem(atPath: p) }
        let out = DiskProbe.remove([pip, trash], home: home, actions: real(log))
        #expect(fm.fileExists(atPath: home + "/.Trash/http/blob") && fm.fileExists(atPath: home + "/.Trash/wheels"))
        #expect(out.done.count == 2 && out.erased == 0 && !log.all.contains { $0.hasPrefix("erase") })
        // Later: another file under a name the list has. Only the listed one goes.
        let next = try #require(DiskProbe.scan(.trash, home: home).items.first)
        try fm.removeItem(atPath: home + "/.Trash/http")
        try write("/.Trash/http")
        _ = DiskProbe.remove([next], home: home, actions: real(log))
        #expect(fm.fileExists(atPath: home + "/.Trash/http") && !fm.fileExists(atPath: home + "/.Trash/wheels"))
    }

    /// T206: one thing that would not go made the whole row read "Not removed", with nothing freed, though the rest was gone.
    @Test func whatWentIsCountedWhenARestStays() throws {
        let fm = FileManager.default, log = Log()
        for f in ["/.Trash/a", "/.Trash/b", "/.Trash/locked/in/file", "/.Trash/locked/free/file"] { try write(f) }
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: home + "/.Trash/locked/in")
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/.Trash/locked/in") }
        let trash = try #require(DiskProbe.scan(.trash, home: home).items.first), before = try #require(trash.bytes)
        let out = DiskProbe.remove([trash], home: home, actions: real(log))
        #expect(out.partly.count == 1 && out.failed.isEmpty && out.done.isEmpty)
        let left = Uninstaller.size(of: home + "/.Trash/locked")
        #expect(left >= 100_000 && out.erased == before - left && out.erased >= 200_000)
    }

    /// T206: the list may be days old. An app opened since, a simulator started since and an archive made since stay.
    @Test func whatIsUsedSinceTheScanStays() throws {
        let log = Log(), old = DiskUse(.used(Date().addingTimeInterval(-40 * 86_400)), now: Date())
        var a = recorder(log)
        a.processes = { [AIModels.RunningCommand(path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", args: [])] }
        let udid = "11111111-1111-1111-1111-111111111111"
        a.bootedSimulators = { [udid] }
        try write("/Library/Caches/Google/Chrome/blob")
        let google = DiskItem(category: .libraryCaches, target: home + "/Library/Caches/Google", label: "Google", paths: [home + "/Library/Caches/Google/Chrome"], bytes: 1, ticked: true, use: old)
        let phone = DiskItem(category: .simulators, target: udid, label: .simulator(name: "iPhone 18", runtime: "iOS 27.2", runtimeMissing: false), paths: [], bytes: 3, ticked: true, use: old)
        let day = home + "/Library/Developer/Xcode/Archives/2026-12-22"
        try write("/Library/Developer/Xcode/Archives/2026-12-22/New.xcarchive/Info.plist")
        let empty = DiskItem(category: .archives, target: day, label: .emptyArchiveDay("2026-12-22"), paths: [day], bytes: 0, ticked: true)
        let out = DiskProbe.remove([google, phone, empty], home: home, actions: a)
        #expect(log.all.isEmpty && out.done.isEmpty)
        #expect(out.failed.map(\.problems) == [[.refused(.appRunning("Google Chrome"))], [.refused(.appRunning("iPhone 18"))], [.touchedSinceTheScan(day)]])
        // The scan had said so and he answered the question about it: it goes.
        var asked = google
        asked.use = DiskUse(.running("Google Chrome"), now: Date())
        #expect(DiskProbe.remove([asked], home: home, actions: a).done == [asked.id])
        // Used three days ago is in use as well, but nobody told him that it runs now: a simulator goes for good.
        for used in [DiskUseFact.used(Date().addingTimeInterval(-3 * 86_400)), .started(Date().addingTimeInterval(-3 * 86_400))] {
            var (cache, device) = (google, phone)
            (cache.use, device.use) = (DiskUse(used, now: Date()), DiskUse(used, now: Date()))
            #expect(cache.use.state == .inUse)
            #expect(DiskProbe.remove([cache, device], home: home, actions: a).failed.map(\.problems) == [[.refused(.appRunning("Google Chrome"))], [.refused(.appRunning("iPhone 18"))]])
        }
        a.processes = { nil }
        #expect(DiskProbe.remove([google], home: home, actions: a).failed.first?.problems == [.refused(.processesUnread)])
    }

    /// A model's folder that would not move kept its place while its weights went to the Trash.
    @Test func aModelWhoseFolderStaysKeepsItsWeights() {
        let hub = home + "/.cache/huggingface/hub", log = Log()
        var a = recorder(log)
        a.moveToTrash = { if $0.hasSuffix("models--a--b") { throw CocoaError(.fileWriteNoPermission) }; log.add("trash " + $0) }
        let model = DiskItem(category: .huggingFace, target: hub + "/models--a--b", label: "a/b", paths: [hub + "/models--a--b", hub + "/blobs/aa/weights"], bytes: 9, ticked: true)
        let out = DiskProbe.remove([model], home: home, actions: a)
        #expect(log.all.isEmpty && out.failed.count == 1)
    }

    /// Nested FINISHED folders were two rows, counted twice, and the inner one was "refused"; a project with one was offered whole.
    @Test func aRenderInsideAnotherIsOneRowAndAProjectIsNone() throws {
        let film = "/Desktop/Projects/Film/renders", log = Log()
        try write(film + "/FINISHED")
        try write("/Desktop/Projects/Group/site/.git/HEAD")
        try write("/Desktop/Projects/Group/site/FINISHED")
        #expect(DiskProbe.scan(.renders, home: home).items.map(\.target) == [home + film])
        #expect(!DiskProbe.Actions.mac.hasFinishedFile(home + "/Desktop/Projects/Group/site") && DiskProbe.Actions.mac.hasFinishedFile(home + film))
        let rows = [film, film + "/shot1"].map { DiskItem(category: .renders, target: home + $0, label: .plain($0), paths: [home + $0], bytes: 1, ticked: true) }
        let out = DiskProbe.remove(rows, home: home, actions: real(log))
        #expect(out.done.count == 2 && out.failed.isEmpty, "the inner one went with the outer")
    }

    @Test func aFolderOfHisThatIsGoneIsNotSaidToBeRemoved() throws {
        let log = Log(), here = home + "/Downloads"
        func row(_ p: String) -> DiskItem { DiskItem(category: .ownFolders, target: p, label: .plain(p), paths: [], bytes: nil, ticked: true) }
        #expect(DiskProbe.remove([row(home + "/Gone")], home: home, actions: recorder(log)).failed.first?.problems == [.refused(.gone)])
        try FileManager.default.createDirectory(atPath: here, withIntermediateDirectories: true)
        #expect(DiskProbe.remove([row(here)], home: home, actions: recorder(log)).done.count == 1, "an empty one is done with")
        try write("/Downloads/new")
        #expect(DiskProbe.remove([row(here)], home: home, actions: recorder(log)).failed.count == 1)
    }

    /// A file of one of Your folders is that section's: listed in both, it was counted twice.
    @Test func anOldFileInAFolderOfHisIsCountedOnce() throws {
        for f in ["/Downloads/big", "/Movies/big"] { try write(f) }
        func listed(_ own: [String]) -> [String] {
            DiskProbe.oldFiles(.quick, home: home, own: own, minimum: 50_000, touched: { _ in .distantPast }).items.map { String($0.target.dropFirst(home.count)) }.sorted()
        }
        #expect(listed([]) == ["/Downloads/big", "/Movies/big"] && listed([home + "/Downloads"]) == ["/Movies/big"])
    }

    /// macOS had dropped the snapshot by itself, and the page asked for his password for it; closed once, the question came again for
    /// the next one.
    @Test func aSnapshotAlreadyGoneAsksNoPasswordAndARefusedOneIsNotAskedAgain() {
        let log = Log(), dates = ["2026-11-12-010203", "2026-11-13-010203"]
        let rows = dates.map { DiskItem(category: .snapshots, target: $0, label: .snapshot($0), paths: [], bytes: nil, ticked: true) }
        var a = recorder(log, tmutilExit: 1)
        a.snapshots = { [] }
        #expect(DiskProbe.remove(rows, home: home, actions: a).done.count == 2 && !log.all.contains { $0.hasPrefix("admin") })
        a.snapshots = { dates }
        a.admin = { log.add("admin " + $0); throw Refusal.cancelled }
        #expect(DiskProbe.remove(rows, home: home, actions: a).failed.count == 2 && log.all.count { $0.hasPrefix("admin") } == 1)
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
    /// failure; what was gone adds no bytes (T242: a part of a row neither). Any other error still fails.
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
        #expect(out.done == ["trash:" + home + "/.Trash", "pip:a", "pip:b"], "the Trash first")
        #expect(out.failed.map(\.label) == ["locked"])
        #expect(out.movedToTrash == Uninstaller.size(of: pip + "/http"), "not the ten the row had said with both")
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
