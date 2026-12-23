import Foundation
import Testing
import PulseCore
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

    #if os(Windows)
    /// W9 (2026-12-20): Windows' held.json read every failure as "nothing paused". A file a scanner holds for a moment is
    /// read once it lets go, within the tries; with one try the same file is unreadable.
    @Test func aFileHeldForAMomentIsReadOnceItIsLetGo() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("held.json")
        try Data("[4,5]".utf8).write(to: url)
        let file = StoredJSON<[Int]>(url: url, fresh: [])
        let held = UInt(bitPattern: holdExclusively(url))
        #expect(file.load() == .unreadable, "the setup holds the file")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { CloseHandle(HANDLE(bitPattern: held)) }
        // Up to 30 s: with every core taken the 0.3 s release came after a whole second (a render beside the suite, 2026-12-22).
        #expect(file.current(tries: 300, wait: 0.1) == [4, 5])
        #expect(!FileManager.default.fileExists(atPath: url.path + ".bad"), "a list read late is not set aside")
    }

    /// W9: a held.json the start could not read is never replaced: while it is held a save writes nothing; once let go,
    /// the save hands its list to `late` (to be woken) before writing the new one. Nothing is set aside.
    @Test func aSaveNeverOverwritesAListTheStartCouldNotRead() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("held.json")
        try Data("[7]".utf8).write(to: url)
        let file = StoredJSON<[Int]>(url: url, fresh: []), lists = UnreadLists()
        var woken: [[Int]] = []
        let held = holdExclusively(url)
        #expect(lists.current(file, tries: 2, wait: 0.01) == [], "unread: nothing known to wake")
        #expect(throws: (any Error).self, "a held list is not replaced") { try lists.save([9], to: file, late: { woken.append($0) }) }
        CloseHandle(held)
        #expect(WholeFile.read(url) == .data(Data("[7]".utf8)), "the unread list is as it was")
        try lists.save([9], to: file, late: { woken.append($0) })
        #expect(woken == [[7]], "the dead Steinra's list is handed over once")
        #expect(file.load() == .ok([9]))
        try lists.save([10], to: file, late: { woken.append($0) })
        #expect(woken == [[7]], "a list this Steinra wrote is not handed over")
        #expect(!FileManager.default.fileExists(atPath: url.path + ".bad"))
    }

    /// T223: a list the start could not read, asked again later: the one who asked has it, so a save does not hand it over a second time.
    @Test func aListReadLaterIsUnreadNoMore() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("game.json"), gone = dir.appendingPathComponent("gone.json")
        try Data("[7]".utf8).write(to: url)
        try Data("[8]".utf8).write(to: gone)
        let file = StoredJSON<[Int]>(url: url, fresh: []), other = StoredJSON<[Int]>(url: gone, fresh: []), lists = UnreadLists()
        let held = holdExclusively(url), too = holdExclusively(gone)
        #expect(lists.current(file, tries: 1, wait: 0) == [] && lists.current(other, tries: 1, wait: 0) == [])
        #expect(lists.holds(url) && lists.holds(gone))
        CloseHandle(held)
        CloseHandle(too)
        try FileManager.default.removeItem(at: gone)
        #expect(lists.current(file, tries: 1, wait: 0) == [7] && !lists.holds(url))
        #expect(lists.current(other, tries: 1, wait: 0) == [] && !lists.holds(gone), "taken away meanwhile: nothing is left to undo")
        var late: [[Int]] = []
        try lists.save([9], to: file, late: { late.append($0) })
        #expect(late.isEmpty && file.load() == .ok([9]))
    }

    /// W9's twin: services-disabled.json held while Disable or Enable is done gives nothing to update, so the start
    /// types it remembers are never written over; once let go it reads as written before.
    @Test func aHeldFileGivesNothingToUpdate() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("services-disabled.json")
        try Data(#"{"WSLService":"automatic"}"#.utf8).write(to: url)
        let file = StoredJSON<[String: WinServiceStart]>(url: url, fresh: [:])
        let held = holdExclusively(url)
        #expect(file.forUpdate(tries: 2, wait: 0.01) == nil)
        CloseHandle(held)
        #expect(file.forUpdate() == ["WSLService": .automatic])
        #expect(!FileManager.default.fileExists(atPath: url.path + ".bad"))
    }
    #endif

    /// services-disabled.json as Steinra wrote it before it went through StoredJSON (sorted, one line) still reads;
    /// missing is fresh, broken is set aside and fresh.
    @Test func startTypesBeforeDisableSurviveTheFile() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("services-disabled.json")
        let file = StoredJSON<[String: WinServiceStart]>(url: url, fresh: [:])
        #expect(file.forUpdate() == [:])
        try Data(#"{"Steam Client Service":"manual","WSLService":"automatic"}"#.utf8).write(to: url)
        #expect(file.current() == ["Steam Client Service": .manual, "WSLService": .automatic])
        try file.save(["WSLService": .automatic])
        #expect(file.forUpdate() == ["WSLService": .automatic])
        try Data("not json".utf8).write(to: url)
        #expect(file.forUpdate() == [:])
        #expect(WholeFile.read(url.appendingPathExtension("bad")) == .data(Data("not json".utf8)))
    }

    /// A list that reads but does not decode is moved to `<name>.bad` at once, as on the Mac; nothing is handed over.
    @Test func aBrokenListIsSetAsideNotWaitedFor() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("held.json")
        try Data("not json".utf8).write(to: url)
        let file = StoredJSON<[Int]>(url: url, fresh: []), lists = UnreadLists()
        var woken: [[Int]] = []
        let start = Date()
        #expect(lists.current(file, tries: 10, wait: 0.2) == [])
        #expect(Date().timeIntervalSince(start) < 1, "a broken file is not asked again")
        #expect(WholeFile.read(url.appendingPathExtension("bad")) == .data(Data("not json".utf8)))
        try lists.save([3], to: file, late: { woken.append($0) })
        #expect(woken.isEmpty)
        #expect(file.load() == .ok([3]))
    }

    /// A removal of a file already gone is no failure, and a file there is removed (game.json at game mode's end).
    @Test func removeTakesAFileAwayAndMissingIsNoFailure() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = StoredJSON<[Int]>(url: dir.appendingPathComponent("game.json"), fresh: [])
        try file.save([1])
        try file.remove()
        #expect(file.load() == .missing)
        try file.remove()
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
