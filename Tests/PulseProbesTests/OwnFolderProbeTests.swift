import Foundation
import Synchronization
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T137 against a real temporary folder tree: Your folders' rows, the list kept in settings, and removal checked
/// against the list as it is at the click.
@Suite struct OwnFolderProbeTests {
    final class Log: Sendable {
        let calls = Mutex<[String]>([])
        func add(_ s: String) { calls.withLock { $0.append(s) } }
        var all: [String] { calls.withLock { $0 } }
    }

    let home: String
    var folder: String { home + "/Downloads" }

    init() throws {
        // Resolved: /var/folders is /private/var/folders, and the rules compare the real path with the home folder.
        home = DiskProbe.realPath(FileManager.default.temporaryDirectory.path) + "/pulse-own-\(UUID().uuidString)"
        let fm = FileManager.default
        try fm.createDirectory(atPath: home + "/Downloads/sub", withIntermediateDirectories: true)
        fm.createFile(atPath: home + "/Downloads/big.zip", contents: Data(count: 100_000))
        fm.createFile(atPath: home + "/Downloads/sub/b.bin", contents: Data(count: 20_000))
    }

    private func actions(_ log: Log, saved: [String], project: Bool = false) -> DiskProbe.Actions {
        DiskProbe.Actions(moveToTrash: { log.add("trash " + $0) }, erase: { log.add("erase " + $0) },
                          run: { _, _ in (0, nil) }, admin: { log.add("admin " + $0) }, hasFinishedFile: { _ in false },
                          ownFolders: { saved }, holdsProject: { _ in project })
    }

    @Test func eachAddedFolderIsOneUntickedRowEvenWhenGone() {
        let g = DiskProbe.ownFolders([folder, home + "/gone"], now: Date())
        #expect(g.items.map(\.target) == [folder, home + "/gone"])
        #expect(g.items[0].paths == [folder + "/big.zip", folder + "/sub"])
        #expect((g.items[0].bytes ?? 0) >= 120_000)
        #expect(g.items[1].paths.isEmpty && g.items[1].bytes == 0)
        #expect(g.items.allSatisfy { !$0.ticked })
        #expect(g.note == nil)
    }

    @Test func removalMovesEachChildToTheTrashOnlyWhileTheFolderIsListedAndAllowed() {
        let item = DiskProbe.ownFolders([folder], now: Date()).items[0]
        let log = Log()
        let out = DiskProbe.remove([item], home: home, actions: actions(log, saved: [folder]))
        #expect(out.done == [item.id])
        #expect(log.all == ["trash " + folder + "/big.zip", "trash " + folder + "/sub"])

        // Taken off the list between the scan and the click: nothing goes.
        let off = Log()
        let refused = DiskProbe.remove([item], home: home, actions: actions(off, saved: []))
        #expect(off.all.isEmpty)
        #expect(refused.failed.first?.problems == [.outsideTheSafeFolders(folder + "/big.zip"), .outsideTheSafeFolders(folder + "/sub")])

        // A project appeared in it since it was added: nothing goes.
        let proj = Log()
        _ = DiskProbe.remove([item], home: home, actions: actions(proj, saved: [folder], project: true))
        #expect(proj.all.isEmpty)
    }

    @Test func theListIsKeptInSettingsAndRefusesWhatTheRulesRefuse() throws {
        let suite = "steinra-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(OwnFolderList.add(folder, home: home, defaults: defaults) == nil)
        #expect(OwnFolderList.add(folder, home: home, defaults: defaults)?.why == .alreadyAdded)
        #expect(OwnFolderList.add(home + "/Library/Caches/x", home: home, defaults: defaults)?.why == .library)
        #expect(OwnFolderList.load(defaults) == [folder])
        OwnFolderList.remove(folder, defaults: defaults)
        #expect(OwnFolderList.load(defaults).isEmpty)
    }

    @Test func aFolderHoldingAGitRepositoryIsAProject() throws {
        #expect(!OwnFolderList.holdsProject(folder))
        try FileManager.default.createDirectory(atPath: folder + "/sub/.git", withIntermediateDirectories: true)
        #expect(OwnFolderList.holdsProject(folder))          // a child is a repository
        #expect(OwnFolderList.holdsProject(folder + "/sub/x")) // inside one
    }
}
