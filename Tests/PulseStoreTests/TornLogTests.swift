import Foundation
import Testing
@testable import PulseCore
@testable import PulseStore
#if os(Windows)
import WinSDK
#endif

/// T202 (G8-2, G8-8): what a crash, a full disk or another program holding a log does to it costs at most one line or
/// one minute, never the whole log.
@Suite struct TornLogTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("torn-\(UUID().uuidString)")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    /// A line cut in the middle of a letter (a name with "é", torn by a crash) is one bad line; the good lines before and
    /// after still read. Before, the file failed to decode as UTF-8 and every alert, past and future, was hidden.
    @Test func aLineTornMidLetterCostsOnlyItself() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = ActivityStore(base: dir, calendar: Self.utc)
        let first = Alert(kind: .disk, key: "disk", facts: nil, time: now)
        await s.append(first)
        let handle = try FileHandle(forWritingTo: dir.appendingPathComponent("alerts.jsonl"))
        try handle.seekToEnd(); try handle.write(contentsOf: Data([0x7B, 0x22, 0x6B, 0xC3])); try handle.close()  // {"k + half of "é"
        let second = Alert(kind: .disk, key: "disk", facts: nil, time: now.addingTimeInterval(60))
        await s.append(second)
        let w = await s.week(ending: now.addingTimeInterval(120))
        #expect(w.alerts == [first, second] && w.badLines == 1, "\(w.alerts.count) alerts, \(w.badLines) bad")
    }

    #if os(Windows)
    /// Held by another program that lets it be deleted but not read or written (an indexer, a backup), today's minute
    /// file must not be replaced by an empty one: the minute is a gap, the file keeps its lines.
    @Test func aHeldDayFileIsNeverReplaced() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = ActivityStore(base: dir, calendar: Self.utc)
        await s.append(MinuteRecord(t: now.timeIntervalSince1970))
        let file = dir.appendingPathComponent("minutes/" + MinuteLog.fileName(for: now, calendar: Self.utc))
        let before = try Data(contentsOf: file)
        let held = file.path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, DWORD(FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        try #require(held != INVALID_HANDLE_VALUE)
        await s.append(MinuteRecord(t: now.timeIntervalSince1970 + 60))
        CloseHandle(held)
        #expect(try Data(contentsOf: file) == before, "the held day file was replaced")
    }
    #endif
}
