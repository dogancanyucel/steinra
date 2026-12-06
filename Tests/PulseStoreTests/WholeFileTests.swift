import Foundation
import Testing
@testable import PulseStore
#if os(Windows)
import WinSDK
#endif

/// "Not there" and "there but not readable" are told apart by the read itself: on Windows `fileExists` said false for a
/// file held open by another program (2026-11-28), so a held minute log read as an empty day and a held held.json as
/// "nothing saved", which the next save would have overwritten.
@Suite struct WholeFileTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-wholefile-\(UUID().uuidString)")

    @Test func aMissingFileAndAMissingFolderAreMissing() {
        #expect(WholeFile.read(dir.appendingPathComponent("none.json")) == .missing)
        #expect(WholeFile.read(dir.appendingPathComponent("no-folder/none.json")) == .missing)
    }

    @Test func aFileIsReadWhole() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("a.json")
        try Data("[1]".utf8).write(to: url)
        #expect(WholeFile.read(url) == .data(Data("[1]".utf8)))
    }

    @Test func aFileNobodyElseMayReadIsUnreadableNotMissing() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("held.json")
        try Data("[]".utf8).write(to: url)
        #if os(Windows)
        let held = holdExclusively(url)
        defer { CloseHandle(held); try? FileManager.default.removeItem(at: dir) }
        #else
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: dir)
        }
        #endif
        #expect(WholeFile.read(url) == .unreadable)
        #expect(StoredJSON<[Int]>(url: url, fresh: []).load() == .unreadable, "a held file is not \"never saved\"")
    }
}

#if os(Windows)
/// Opens an existing file with no sharing at all, as a backup or a virus scanner may; the handle is checked, so a test
/// cannot pass on a file it never held.
func holdExclusively(_ url: URL) -> HANDLE? {
    let path = url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? ""
    let handle = path.withCString(encodedAs: UTF16.self) {
        CreateFileW($0, GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
    }
    #expect(handle != INVALID_HANDLE_VALUE, "the file to hold must exist")
    return handle
}
#endif
