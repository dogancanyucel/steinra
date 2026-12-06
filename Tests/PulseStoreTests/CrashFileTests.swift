import Foundation
import Testing
@testable import PulseCore
@testable import PulseStore

/// T113 part 9: Windows' crashes.json, kept by the start's read and the page's read on two threads.
@Suite struct CrashFileTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-crashfile-\(UUID().uuidString)")
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let crash = Crashes.Record(id: "eecc", date: now - 3600, part: .app, version: nil, kind: "0xc000001d", file: "")

    func file(_ name: String = "crashes.json") -> CrashFile {
        CrashFile(store: StoredJSON(url: dir.appendingPathComponent(name), fresh: Crashes.Log.empty))
    }

    /// The page shows what the event log just gave, seen, even when crashes.json cannot be written.
    @Test func aCrashJustFoundIsListedAndSeenWhenTheSaveFails() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A file where the folder should be: the read finds nothing saved, every save fails.
        let blocker = dir.appendingPathComponent("blocked")
        try Data("x".utf8).write(to: blocker)
        let f = CrashFile(store: StoredJSON(url: blocker.appendingPathComponent("crashes.json"), fresh: Crashes.Log.empty))
        let r = f.update(found: [Self.crash], thenSeen: true, now: Self.now)
        #expect(r.readable)
        #expect(r.log.records.map(\.id) == ["eecc"])
        #expect(Crashes.unseen(r.log) == 0)
    }

    /// Reads without the page's (the start's, a second window message) racing one page read, many times: the page's
    /// seen list is never lost. The page's read starts first, as `--page crashes` does after the start's: the old
    /// two-step code (save, then read again for the seen list, no lock) lost it in 3-6 of 200 rounds, 3 runs of 3 (red
    /// check 2026-12-06); with the page's read in the middle it lost 1 in 600.
    @Test func theStartsReadNeverUndoesThePagesSeen() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        for round in 0..<200 {
            let f = file("crashes-\(round).json")
            let group = DispatchGroup()
            for thenSeen in [true, false, false, false, false, false, false] {
                group.enter()
                Thread {
                    _ = f.update(found: [Self.crash], thenSeen: thenSeen, now: Self.now)
                    group.leave()
                }.start()
            }
            group.wait()
            // The page's update ran first or last; either way its seen list must be in the file.
            guard case .ok(let stored) = f.store.load() else { Issue.record("round \(round): file not readable"); return }
            #expect(Crashes.unseen(stored) == 0, "round \(round): the dot came back")
        }
    }

    @Test func anUnreadableEventLogKeepsTheStoredListAndSaysSo() {
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = file()
        _ = f.update(found: [Self.crash], thenSeen: false, now: Self.now)
        let r = f.update(found: nil, thenSeen: false, now: Self.now)
        #expect(!r.readable)
        #expect(r.log.records.map(\.id) == ["eecc"] && Crashes.unseen(r.log) == 1)
    }

    @Test func theStartsReadLeavesTheDotAndThePageClearsIt() {
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = file()
        #expect(Crashes.unseen(f.update(found: [Self.crash], thenSeen: false, now: Self.now).log) == 1)
        #expect(Crashes.unseen(f.update(found: [Self.crash], thenSeen: true, now: Self.now).log) == 0)
        #expect(Crashes.unseen(f.update(found: [Self.crash], thenSeen: false, now: Self.now).log) == 0)
    }
}
