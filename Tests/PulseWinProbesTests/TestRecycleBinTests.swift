import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// The test helper that takes a test's own items out of the owner's Recycle Bin again (T113 part 14).
@Suite struct TestRecycleBinTests {
    /// A folder Steinra's own call moved to the bin is found there by its original path, taken out by its fixture id, and
    /// nothing of that id is left.
    @Test func aRecycledFolderIsFoundByItsPathAndTakenOut() throws {
        let id = "ZzBinProbe" + String(UUID().uuidString.prefix(8))
        let places = try #require(InstalledApps.places())
        let folder = places.programData + "\\" + id
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: URL(fileURLWithPath: folder + "\\x.txt"))
        defer {
            try? FileManager.default.removeItem(atPath: folder)
            TestRecycleBin.purge(containing: id)
        }
        #expect(DiskFolders.recycle(folder) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder))
        #expect(TestRecycleBin.items().filter { $0.original.lowercased() == folder.lowercased() }.count == 1)
        #expect(TestRecycleBin.purge(containing: id) == 1)
        #expect(!TestRecycleBin.items().contains { $0.original.lowercased().contains(id.lowercased()) })
    }

    /// A word shorter than a fixture id never reaches the owner's own items, whatever they are called.
    @Test func aShortWordTakesNothingOut() {
        #expect(TestRecycleBin.purge(containing: "Screenshot") == 0)
    }

    /// Both `$I` layouts: version 2 with its length field, version 1 with its fixed field.
    @Test func bothInfoLayoutsGiveTheOriginalPath() {
        let path = "C:\\ProgramData\\ZzBinProbe1234"
        let units = Array(path.utf16) + [0]
        func le(_ n: UInt64, _ size: Int) -> [UInt8] { (0..<size).map { UInt8((n >> (8 * UInt64($0))) & 0xFF) } }
        let text = units.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        let v2 = le(2, 8) + le(1, 8) + le(0, 8) + le(UInt64(units.count), 4) + text
        let v1 = le(1, 8) + le(1, 8) + le(0, 8) + text + [UInt8](repeating: 0, count: 520 - text.count)
        #expect(TestRecycleBin.originalPath(Data(v2)) == path)
        #expect(TestRecycleBin.originalPath(Data(v1)) == path)
        #expect(TestRecycleBin.originalPath(Data(le(3, 8) + le(0, 24))) == nil)
    }
}
