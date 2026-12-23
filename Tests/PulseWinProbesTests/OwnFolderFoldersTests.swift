import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T178 on a made-up home in a throwaway folder: Your folders' rows read from the disk, the refusals that need the
/// disk (a project, a file), and a folder's children moved to the Recycle Bin with the folder kept.
@Suite struct OwnFolderFoldersTests {
    let base: String
    let places: DiskFolders.Places
    let fm = FileManager.default

    init() {
        let b = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-own-" + UUID().uuidString
        base = b.hasSuffix("\\") ? String(b.dropLast()) : b
        places = DiskFolders.Places(local: base + "\\Local", home: base + "\\Home", programData: base + "\\ProgramData")
    }

    func file(_ path: String, bytes: Int = 10) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: URL(fileURLWithPath: path))
    }

    func clean() { try? fm.removeItem(atPath: base) }

    @Test func eachListedFolderIsOneUntickedRowOfItsChildrenAndAMissingOneStays() throws {
        defer { clean() }
        let junk = places.home + "\\Junk", gone = places.home + "\\Gone"
        try file(junk + "\\a.bin", bytes: 10)
        try file(junk + "\\b.bin", bytes: 20)
        try file(junk + "\\Old\\c.bin", bytes: 30)
        let group = try #require(DiskFolders.scan(places, running: [], categories: [.ownFolders], ownFolders: [junk, gone]).first)
        #expect(group.category == .ownFolders)
        #expect(group.items.map(\.folder) == [junk, gone], "one row per folder, in the list's order")
        let row = group.items[0]
        #expect(Set(row.paths) == [junk + "\\a.bin", junk + "\\b.bin", junk + "\\Old"])
        #expect(row.bytes == 60 && !row.ticked)
        #expect(row.label == .plain("%USERPROFILE%\\Junk"))
        #expect(group.items[1].paths.isEmpty && group.items[1].bytes == nil, "a folder gone stays, so it can come off the list")
        #expect(group.note == .folderUnread)
    }

    @Test func theRulesThatReadTheDiskRefuseAProjectAndAFile() throws {
        defer { clean() }
        let junk = places.home + "\\Junk", repo = places.home + "\\Work"
        try file(junk + "\\a.bin")
        try file(repo + "\\app\\.git\\HEAD")
        try file(places.home + "\\notes.txt")
        #expect(DiskFolders.ownFolderRefusal(junk, saved: [], places) == nil)
        #expect(DiskFolders.ownFolderRefusal(repo, saved: [], places) == .project, "holds a repository")
        #expect(DiskFolders.ownFolderRefusal(repo + "\\app\\src", saved: [], places) == .notAFolder, "not there")
        try fm.createDirectory(atPath: repo + "\\app\\src", withIntermediateDirectories: true)
        #expect(DiskFolders.ownFolderRefusal(repo + "\\app\\src", saved: [], places) == .project, "inside one")
        #expect(DiskFolders.ownFolderRefusal(places.home + "\\notes.txt", saved: [], places) == .notAFolder)
        #expect(DiskFolders.ownFolderRefusal(places.home, saved: [], places) == .tooWide)
        try fm.createDirectory(atPath: places.home + "\\.cache\\huggingface\\hub", withIntermediateDirectories: true)
        #expect(DiskFolders.ownFolderRefusal(places.home + "\\.cache", saved: [], places) == .alreadyOffered, "holds Hugging Face's")
    }

    @Test func aFoldersChildrenGoToTheRecycleBinAndTheFolderStays() throws {
        let id = "ZzBinProbe" + String(UUID().uuidString.prefix(8))
        let junk = places.home + "\\" + id
        defer { clean(); TestRecycleBin.purge(containing: id) }
        try file(junk + "\\a.bin")
        try file(junk + "\\Old\\c.bin")
        let row = try #require(DiskFolders.scan(places, running: [], categories: [.ownFolders], ownFolders: [junk]).first?.items.first)
        // Taken off the list since the scan: nothing moves.
        #expect(DiskFolders.moveOwnFolder(row, saved: [], places).problems == row.paths.map(DiskProblem.outsideTheSafeFolders))
        #expect(fm.fileExists(atPath: junk + "\\a.bin"))
        #expect(DiskFolders.moveToRecycleBin([row], places, ownFolders: { [junk] }).isEmpty)
        #expect(fm.fileExists(atPath: junk), "the folder itself stays")
        #expect(try fm.contentsOfDirectory(atPath: junk).isEmpty)
        #expect(TestRecycleBin.items().contains { $0.original.lowercased() == (junk + "\\a.bin").lowercased() })
    }
}
