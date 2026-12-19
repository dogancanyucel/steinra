import Foundation
import Testing
@testable import PulseProbes

/// T145 (2026-12-18): heavy-run's ledger (1,940 rows on the owner's Mac) was parsed on every My jobs read; now again only
/// when the file changes.
@Suite struct LedgerFileTests {
    @Test func theRowsAreReadAgainOnlyWhenTheFileChanges() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).csv").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        try "name,peak_gb,seconds,exit\na,1,10,0\n".write(toFile: path, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: fixed], ofItemAtPath: path)
        let file = LedgerFile()
        #expect(file.rows(path).map(\.name) == ["a"])
        // Same size and date: the parsed rows stand, the text is not read again.
        try "name,peak_gb,seconds,exit\nb,1,10,0\n".write(toFile: path, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: fixed], ofItemAtPath: path)
        #expect(file.rows(path).map(\.name) == ["a"])
        try "name,peak_gb,seconds,exit\nb,1,10,0\nc,2,20,0\n".write(toFile: path, atomically: false, encoding: .utf8)
        #expect(file.rows(path).map(\.name) == ["b", "c"], "a heavy-run that appended a row is read")
        #expect(file.rows(path + ".gone").isEmpty)
    }
}
