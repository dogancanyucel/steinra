import Foundation
import Testing
@testable import PulseCore
@testable import PulseStore
#if os(Windows)
import WinSDK

/// T223: a copy of Steinra that only looks writes none of his files.
@Suite struct ReadOnlyFilesTests {
    @Test func aReadOnlySteinraLeavesAFileAsItIs() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("steinra-read-only-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try AtomicFile.replace(url, with: Data("his".utf8), readOnly: false)
        #expect(throws: CocoaError.self) { try AtomicFile.replace(url, with: Data("ours".utf8), readOnly: true) }
        // One it cannot read, of another build, was moved to `.bad`.
        let list = StoredJSON<[Int]>(url: url, fresh: [])
        #expect(list.load() == .unreadable && !list.setAside(readOnly: true))
        #expect(throws: CocoaError.self) { try list.remove(readOnly: true) }
        #expect(try Data(contentsOf: url) == Data("his".utf8) && !AtomicFile.isReadOnly)
    }
}

/// T202 (G3-4): Steinra's own lists (held.json, slowed.json, kept, game mode's) wrote once; held for a moment by a virus
/// scanner, the write failed and only a debug line said so - a pause then a crash left the process paused for good. The
/// write is tried again for a quarter of a second, as the gate's files are (`AtomicFile`).
@Suite struct HeldWriteTests {
    @Test func aListHeldForAMomentIsWrittenOnceItIsLetGo() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("held-write-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = StoredJSON<[Int]>(url: dir.appendingPathComponent("held.json"), fresh: [])
        try file.save([1])
        let path = file.url.path.replacingOccurrences(of: "/", with: "\\")
        let held = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        let handle = try #require(held == INVALID_HANDLE_VALUE ? nil : held, "the list opened with no sharing")
        let bits = UInt(bitPattern: handle)
        let letGo = Thread { Sleep(60); CloseHandle(HANDLE(bitPattern: bits)) }
        letGo.start()
        // Ten seconds: under the full suite the releasing thread itself ran 0.3 s late (2026-12-22).
        try file.save([1, 2], wait: 10)
        #expect(file.load() == .ok([1, 2]))
    }
}
#endif
