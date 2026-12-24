import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T181: the Disk pane's walk on a made-up drive in a throwaway folder: each entry in its row, a hard-linked file
/// counted once, every byte measured. Read-only; the folder is deleted after.
@Suite struct WholeDriveWalkTests {
    let fm = FileManager.default

    func file(_ path: String, bytes: Int) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: URL(fileURLWithPath: path))
    }

    @Test func eachEntryLandsInItsRowAndAHardLinkCountsOnce() throws {
        var root = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-drive-" + UUID().uuidString
        if root.hasSuffix("\\") { root.removeLast() }
        defer { try? fm.removeItem(atPath: root) }
        let profile = root + "\\Users\\me"
        try file(root + "\\Windows\\System32\\a.dll", bytes: 100)
        try fm.createDirectory(atPath: root + "\\Windows\\WinSxS", withIntermediateDirectories: true)
        // WinSxS's second name for System32's file: one file on the disk, two in a listing.
        #expect(withWide(root + "\\Windows\\WinSxS\\a.dll") { link in
            withWide(root + "\\Windows\\System32\\a.dll") { CreateHardLinkW(link, $0, nil) }
        })
        try file(profile + "\\Desktop\\d.bin", bytes: 50)
        try file(profile + "\\NTUSER.DAT", bytes: 5)
        try file(profile + "\\AppData\\Local\\App\\cache\\c.bin", bytes: 30)
        try file(root + "\\Users\\Public\\o.bin", bytes: 10)
        try file(root + "\\Projects\\p.bin", bytes: 20)
        try file(root + "\\pagefile.sys", bytes: 40)

        let m = WholeDriveWalk.measure(drive: root, profile: profile)
        #expect(m.bytes == [.windows: 100, .home("Desktop"): 50, .otherHome: 5, .appData("Local\\App"): 30, .otherAccounts: 10,
                            .root("Projects"): 20, .system(.pagefile): 40])
        #expect(m.files == 8, "both names are listed; only the bytes count once")
        #expect(m.partly.isEmpty)
    }

    @Test func aFolderThatCannotBeListedMakesItsRowAFloor() throws {
        var root = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-drive-" + UUID().uuidString
        if root.hasSuffix("\\") { root.removeLast() }
        defer { try? fm.removeItem(atPath: root) }
        try file(root + "\\Projects\\p.bin", bytes: 20)
        try file(root + "\\Projects\\Closed\\hidden.bin", bytes: 7)
        // Closed as ProgramData's folders are to a non-administrator: this account may not list it.
        let closed = root + "\\Projects\\Closed"
        let user = environmentValue("USERNAME") ?? ""
        #expect(try icacls([closed, "/deny", user + ":(RD)"]) == 0)
        defer { _ = try? icacls([closed, "/remove:d", user]) }
        let m = WholeDriveWalk.measure(drive: root, profile: root + "\\Users\\me")
        #expect(m.bytes == [.root("Projects"): 20], "what could be listed is counted, the closed file is not")
        #expect(m.partly == [.root("Projects")])
    }

    /// Only a name for something elsewhere is left out: a cloud, compressed or deduplicated file holds its own bytes and
    /// was left out with the links (T202, G2-7). The record as Windows lays it out, its tag in the EA size.
    @Test func onlyNamesForSomethingElsewhereAreLinks() {
        func isLink(attributes: DWORD, tag: UInt32) -> Bool {
            let size = MemoryLayout<FILE_ID_BOTH_DIR_INFO>.size
            let entry = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
            defer { entry.deallocate() }
            entry.initializeMemory(as: UInt8.self, repeating: 0, count: size)
            entry.storeBytes(of: attributes, toByteOffset: WholeDriveWalk.Fields.attributesAt, as: DWORD.self)
            entry.storeBytes(of: tag, toByteOffset: WholeDriveWalk.Fields.tagAt, as: UInt32.self)
            return WholeDriveWalk.Fields(entry).isLink
        }
        let reparse = DWORD(FILE_ATTRIBUTE_REPARSE_POINT)
        #expect(isLink(attributes: reparse, tag: 0xA000_000C) && isLink(attributes: reparse, tag: 0xA000_0003))  // symlink, junction
        #expect(!isLink(attributes: reparse, tag: 0x9000_001A) && !isLink(attributes: reparse, tag: 0x8000_0017)
                && !isLink(attributes: reparse, tag: 0x8000_0013))  // cloud, compressed (WOF), deduplicated
        #expect(!isLink(attributes: 0, tag: 0xA000_000C), "without the attribute the field is a size, not a tag")
    }

    /// A junction inside the drive: its target's bytes count in their own row only.
    @Test func aJunctionIsNotWalked() throws {
        let root = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-drive-" + UUID().uuidString
        defer { try? fm.removeItem(atPath: root) }
        try file(root + "\\Projects\\p.bin", bytes: 20)
        try fm.createDirectory(atPath: root + "\\Other", withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: (environmentValue("SystemRoot") ?? "C:\\Windows") + "\\System32\\cmd.exe")
        p.arguments = ["/c", "mklink", "/J", root + "\\Other\\link", root + "\\Projects"]
        p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        try #require(p.terminationStatus == 0)
        let m = WholeDriveWalk.measure(drive: root, profile: root + "\\Users\\me")
        #expect(m.bytes == [.root("Projects"): 20] && m.files == 1 && m.partly.isEmpty)
    }

    /// A listing that stops for any reason but its end leaves entries unseen: the size is then a floor, never the whole
    /// (T202, G2-8). No folder here fails halfway, so the walks' sources are read.
    @Test func aListingCutShortIsNotWhole() throws {
        let probes = MainWindowTimerTests.sources.deletingLastPathComponent().appendingPathComponent("PulseWinProbes")
        let walk = try String(contentsOf: probes.appendingPathComponent("WholeDriveWalk.swift"), encoding: .utf8)
        #expect(walk.contains("if GetLastError() != DWORD(ERROR_NO_MORE_FILES) { partly.insert(folder.row) }"))
        let folders = try String(contentsOf: probes.appendingPathComponent("DiskFolders.swift"), encoding: .utf8)
        #expect(folders.contains("} while FindNextFileW(handle, &data)\n            if !listedToTheEnd() { walk.unread = true }"))
        let large = try String(contentsOf: probes.appendingPathComponent("LargeFiles.swift"), encoding: .utf8)
        #expect(large.contains("} while FindNextFileW(handle, &data)\n            if !DiskFolders.listedToTheEnd() { unread = true }"), "T223, B16")
        #expect(large.contains("let left = DiskFolders.everyName(of: own + offered, home: places.home)") && large.contains("places: places, own: left, noEmulators: noEmulators)"), "T223, B3 and B15")
        // Every failure names its row (G2-11): one without it read as moved.
        #expect(folders.components(separatedBy: "DiskFailure(label:").dropFirst().allSatisfy { $0.prefix { $0 != "\n" }.contains("key: ") })
        #expect(folders.contains("} while FindNextFileW(handle, &data)\n        guard listedToTheEnd() else { return nil }"))
    }

    func icacls(_ arguments: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: (environmentValue("SystemRoot") ?? "C:\\Windows") + "\\System32\\icacls.exe")
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }
}
