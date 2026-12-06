import Foundation
import Testing
@testable import PulseProbes

/// The one-time move from the working name's bundle ID (owner, 2026-11-14: "Steinra", id `com.dogancanyucel.steinra`).
/// The owner's history lives in that folder, so every path that is not a clean move must leave it untouched.
@Suite struct LegacyDataTests {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @Test func theOldFolderMovesWholeToTheNewID() throws {
        let old = root.appendingPathComponent("old"), new = root.appendingPathComponent("support/new")
        try write("minute", old.appendingPathComponent("minutes/2026-11-14.jsonl"))
        try write("alert", old.appendingPathComponent("alerts.jsonl"))
        #expect(LegacyData.moveFolder(from: old, to: new) == .moved)
        #expect(read(new.appendingPathComponent("minutes/2026-11-14.jsonl")) == "minute")
        #expect(read(new.appendingPathComponent("alerts.jsonl")) == "alert")
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func noOldFolderMeansNothingToMove() {
        #expect(LegacyData.moveFolder(from: root.appendingPathComponent("absent"), to: root.appendingPathComponent("new"))
                == .nothingToMove)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("new").path))
    }

    @Test func whenBothExistNeitherIsTouched() throws {
        let old = root.appendingPathComponent("old"), new = root.appendingPathComponent("new")
        try write("old history", old.appendingPathComponent("alerts.jsonl"))
        try write("new history", new.appendingPathComponent("alerts.jsonl"))
        #expect(LegacyData.moveFolder(from: old, to: new) == .keptBoth)
        #expect(read(old.appendingPathComponent("alerts.jsonl")) == "old history")
        #expect(read(new.appendingPathComponent("alerts.jsonl")) == "new history")
    }

    @Test func aFailedMoveLeavesTheOldFolderWhole() throws {
        let old = root.appendingPathComponent("old")
        try write("old history", old.appendingPathComponent("alerts.jsonl"))
        let blocker = root.appendingPathComponent("blocker")   // a file where the new folder's parent must go
        try write("x", blocker)
        guard case .failed(let why) = LegacyData.moveFolder(from: old, to: blocker.appendingPathComponent("new")) else {
            Issue.record("expected .failed"); return
        }
        #expect(why != .gone, "the old folder is there: the failure is the blocked new folder")
        #expect(read(old.appendingPathComponent("alerts.jsonl")) == "old history")
    }

    @Test func onlyMissingSettingsAreCopied() throws {
        let suite = "legacy-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("graphite", forKey: "set-under-new-name")
        let copied = LegacyData.copyDefaults(["theme", "set-under-new-name", "never-set"],
                                             from: ["theme": "glass", "set-under-new-name": "glass", "other": 1],
                                             into: defaults)
        #expect(copied == ["theme"])
        #expect(defaults.string(forKey: "theme") == "glass")
        #expect(defaults.string(forKey: "set-under-new-name") == "graphite")
        #expect(defaults.object(forKey: "other") == nil)
    }
}
