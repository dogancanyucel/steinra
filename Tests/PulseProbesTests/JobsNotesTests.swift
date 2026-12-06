import Foundation
import Testing
@testable import PulseProbes

/// T57 (2026-11-21): My jobs keeps each project's "Running now" lines until its contextwindows.md changes, instead of
/// reading and parsing every file every 5 s. A change must still show at the next read — also one that keeps the size.
@Suite struct JobsNotesTests {
    @Test func aChangedFileIsReadAgainAndAGoneProjectLeaves() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)")
        let a = root.appendingPathComponent("alpha"), b = root.appendingPathComponent("beta")
        for d in [a, b] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ dir: URL, _ line: String, at date: Date) throws {
            let f = dir.appendingPathComponent("contextwindows.md")
            try "# x\n## Running now\n- \(line)\n## Next\n".write(to: f, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: f.path)
        }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        try write(a, "render one · pid 11", at: t0)
        try write(b, "render two · pid 22", at: t0)
        #expect(JobsProbe.notes(root: root.path).map(\.text) == ["render one · pid 11", "render two · pid 22"])
        // Same size, a later date: read again.
        try write(a, "render uno · pid 11", at: t0.addingTimeInterval(1))
        #expect(JobsProbe.notes(root: root.path).map(\.text) == ["render uno · pid 11", "render two · pid 22"])
        try FileManager.default.removeItem(at: b)
        #expect(JobsProbe.notes(root: root.path).map(\.project) == ["alpha"])
    }
}
