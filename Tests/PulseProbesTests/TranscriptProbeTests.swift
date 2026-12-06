import Foundation
import Testing
@testable import PulseProbes

/// T28: only the transcripts' write times are read, newest first; a missing folder is unknown, not "never written".
@Suite struct TranscriptProbeTests {
    @Test func writesAreTheTranscriptsTimesNewestFirstAndOtherFilesAreIgnored() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("transcripts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("-Users-o-Projects-Macos-Optimization")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let old = Date(timeIntervalSince1970: 1_700_000_000), new = Date(timeIntervalSince1970: 1_700_000_500)
        for (name, date) in [("a.jsonl", old), ("b.jsonl", new), ("notes.txt", Date())] {
            let url = dir.appendingPathComponent(name)
            try Data("{}".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        #expect(TranscriptProbe.writes(folder: "/Users/o/Projects/Macos Optimization", in: root) == [new, old])
        #expect(TranscriptProbe.writes(folder: "/Users/o/Elsewhere", in: root) == nil)
    }
}
