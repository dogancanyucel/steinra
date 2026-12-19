import Foundation
import Testing
@testable import PulseProbes

/// T28: only the transcripts' write times are read, newest first; a missing folder is unknown, not "never written".
/// T145: a folder is listed again only when it changes or a minute has passed; in between its newest files are dated.
@Suite struct TranscriptProbeTests {
    static let folder = "/Users/o/Projects/Macos Optimization"

    func make() throws -> (root: URL, dir: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("transcripts-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("-Users-o-Projects-Macos-Optimization")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (root, dir)
    }

    func write(_ dir: URL, _ name: String, _ date: Date) throws {
        let url = dir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) { try Data("{}".utf8).write(to: url) }
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test func writesAreTheTranscriptsTimesNewestFirstAndOtherFilesAreIgnored() throws {
        let (root, dir) = try make()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = Date(timeIntervalSince1970: 1_700_000_000), new = Date(timeIntervalSince1970: 1_700_000_500)
        try write(dir, "a.jsonl", old); try write(dir, "b.jsonl", new); try write(dir, "notes.txt", Date())
        let watch = TranscriptWatch(projects: root)
        #expect(watch.writes(folder: Self.folder) == [new, old])
        #expect(watch.writes(folder: "/Users/o/Elsewhere") == nil)
    }

    @Test func betweenListingsTheNewestFilesAreDatedAgainAndAnOldOneWaitsForTheNextListing() throws {
        let (root, dir) = try make()
        defer { try? FileManager.default.removeItem(at: root) }
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<(TranscriptWatch.head + 4) { try write(dir, "s\(i).jsonl", t0.addingTimeInterval(Double(i))) }
        // The folder's own date stays put while files inside are only written to, as when a session appends. Set to a
        // whole second: a date read back carries nanoseconds that a set drops, which would read as a change.
        let folderDate = Date(timeIntervalSince1970: 1_700_100_000)
        try FileManager.default.setAttributes([.modificationDate: folderDate], ofItemAtPath: dir.path)
        let watch = TranscriptWatch(projects: root)
        let now = Date()
        _ = watch.writes(folder: Self.folder, now: now)
        let written = t0.addingTimeInterval(1_000)
        try write(dir, "s\(TranscriptWatch.head + 3).jsonl", written)  // the newest file, a live session's
        try FileManager.default.setAttributes([.modificationDate: folderDate], ofItemAtPath: dir.path)
        #expect(watch.writes(folder: Self.folder, now: now.addingTimeInterval(5))?.first == written)
        let resumed = t0.addingTimeInterval(2_000)
        try write(dir, "s0.jsonl", resumed)  // the oldest, outside the newest few
        try FileManager.default.setAttributes([.modificationDate: folderDate], ofItemAtPath: dir.path)
        #expect(watch.writes(folder: Self.folder, now: now.addingTimeInterval(10))?.first == written, "not listed again yet")
        #expect(watch.writes(folder: Self.folder, now: now.addingTimeInterval(TranscriptWatch.fullEvery))?.first == resumed)
    }

    @Test func aNewTranscriptIsSeenAtOnceBecauseTheFolderChanged() throws {
        let (root, dir) = try make()
        defer { try? FileManager.default.removeItem(at: root) }
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        try write(dir, "a.jsonl", t0)
        let watch = TranscriptWatch(projects: root)
        let now = Date()
        #expect(watch.writes(folder: Self.folder, now: now)?.count == 1)
        try write(dir, "b.jsonl", t0.addingTimeInterval(9))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: dir.path)
        #expect(watch.writes(folder: Self.folder, now: now.addingTimeInterval(1))?.count == 2)
    }
}
