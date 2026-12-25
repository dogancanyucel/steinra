import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T138's walk on a made-up volume: each file counts once toward its row, cloud folders are never opened, and without
/// Full Disk Access the folders macOS asks about stay closed.
@Suite struct SSDProbeTests {
    let root: String
    let home = "/Users/me"

    init() throws {
        root = DiskProbe.realPath(FileManager.default.temporaryDirectory.path) + "/pulse-ssd-\(UUID().uuidString)"
        let fm = FileManager.default
        for (path, size) in [("/Applications/A.app/bin", 100_000), ("/Users/me/Desktop/x", 50_000),
                             ("/Users/me/Desktop/Library/y", 10_000), ("/Users/me/Library/Caches/c", 30_000),
                             ("/Users/me/Library/CloudStorage/cloud", 40_000), ("/Users/me/.hidden", 5_000),
                             ("/private/var/vm/sleepimage", 60_000), ("/private/var/folders/t", 7_000), ("/opt/tool", 3_000),
                             ("/etc/x", 1_000)] {
            try fm.createDirectory(atPath: root + (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            #expect(fm.createFile(atPath: root + path, contents: Data(repeating: 1, count: size)))
        }
        // A second name of the same file: counted once.
        try fm.linkItem(atPath: root + "/Users/me/Desktop/x", toPath: root + "/Users/me/Desktop/x2")
    }

    /// What the walk counts for these entries: their allocated blocks, as `ls -s` reads them.
    private func allocated(_ paths: [String]) -> UInt64 {
        paths.reduce(0) { sum, p in
            var st = stat()
            return lstat(root + p, &st) == 0 ? sum + UInt64(st.st_blocks) * 512 : sum
        }
    }

    @Test func withFullDiskAccessEveryFileCountsOnceTowardItsRow() {
        let m = SSDProbe.measure(home: home, fullDiskAccess: true, width: 3, root: root)
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(m.bytes[.applications] == allocated(["/Applications", "/Applications/A.app", "/Applications/A.app/bin"]))
        #expect(m.bytes[.home("Desktop")] == allocated(["/Users/me/Desktop", "/Users/me/Desktop/x", "/Users/me/Desktop/Library",
                                                        "/Users/me/Desktop/Library/y"]))
        #expect(m.bytes[.library("Caches")] == allocated(["/Users/me/Library/Caches", "/Users/me/Library/Caches/c"]))
        #expect(m.bytes[.home(".hidden")] == allocated(["/Users/me/.hidden"]))
        #expect(m.bytes[.system(.sleepImage)] == allocated(["/private/var/vm", "/private/var/vm/sleepimage"]))
        #expect(m.bytes[.system(.tempFiles)] == allocated(["/private/var/folders", "/private/var/folders/t"]))
        #expect(m.bytes[.system(.devTools)] == allocated(["/opt", "/opt/tool"]))
        // The cloud folder is not opened: its file counts nowhere.
        #expect(m.bytes[.library("CloudStorage")] == nil)
        #expect(m.needsAccess.isEmpty && m.partly.isEmpty)
        // Ten files: the cloud one is not seen, the second name is.
        #expect(m.files == 10)
    }

    /// T301: a copy the Finder or `cp -c` makes takes no room until it is changed. Counted whole each time, they hid 78 GB of what only macOS opens.
    @Test func whatClonesShareCountsOnce() throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let plain = SSDProbe.measure(home: home, fullDiskAccess: true, width: 1, root: root).bytes
        let first = root + "/Users/me/Desktop/big", second = root + "/Applications/big", third = root + "/Users/me/.hidden-copy"
        #expect(FileManager.default.createFile(atPath: first, contents: Data((0..<(8 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 7 >> 3) })))
        try #require(clonefile(first, second, 0) == 0 && clonefile(first, third, 0) == 0, "APFS")
        // The third copy has 1 MB of its own now.
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: third))
        try handle.write(contentsOf: Data(repeating: 9, count: 1 << 20))
        #expect(fsync(handle.fileDescriptor) == 0)
        try handle.close()
        func added(_ width: Int) -> Int64 {
            Int64(SSDProbe.measure(home: home, fullDiskAccess: true, width: width, root: root).bytes.values.reduce(0, +)) - Int64(plain.values.reduce(0, +))
        }
        // The changed one is a family of its own to APFS: its 8 MB count, though it shares 7 of them. Never less than what is there.
        for width in [1, 4] { #expect((Int64(16 << 20)...Int64(16 << 20 + 256 << 10)).contains(added(width)), "\(added(width)), and not three times 8 MB") }
        #expect(SSDProbe.cloneShare(AT_FDCWD, third)?.alone == 1 << 20 && SSDProbe.cloneShare(AT_FDCWD, first)?.alone == 0)
        #expect(SSDProbe.cloneShare(AT_FDCWD, first)?.family == SSDProbe.cloneShare(AT_FDCWD, second)?.family && SSDProbe.cloneShare(AT_FDCWD, root + "/none") == nil)
    }

    @Test func withoutFullDiskAccessTheAskingFoldersStayClosedAndNamed() {
        let m = SSDProbe.measure(home: home, fullDiskAccess: false, width: 2, root: root)
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(m.needsAccess == [.home("Library"), .home("Desktop"), .system(.tempFiles)])
        #expect(m.bytes[.home("Desktop")] == nil)
        #expect(!m.bytes.keys.contains { if case .library = $0 { true } else { false } })
        #expect(m.bytes[.home(".hidden")] == allocated(["/Users/me/.hidden"]))
        #expect(m.bytes[.applications] != nil)
    }

    /// T206: he had said yes to Desktop, and the page went on saying that macOS keeps it closed.
    @Test func aFolderHeSaidYesToIsMeasuredWithoutFullDiskAccess() {
        let m = SSDProbe.measure(home: home, fullDiskAccess: false, granted: ["Desktop"], width: 2, root: root)
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(m.needsAccess == [.home("Library"), .system(.tempFiles)])
        #expect(m.bytes[.home("Desktop")] == allocated(["/Users/me/Desktop", "/Users/me/Desktop/x", "/Users/me/Desktop/Library", "/Users/me/Desktop/Library/y"]))
    }

    @Test func onlyWhatMacOSAllowsNowCountsAsGranted() {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let said: [String: Int32] = ["kTCCServiceSystemPolicyDesktopFolder": 0, "kTCCServiceSystemPolicyDocumentsFolder": 1, "kTCCServiceSystemPolicyDownloadsFolder": 2]
        #expect(SSDProbe.grantedFolders { said[$0] } == ["Desktop"])
        #expect(SSDProbe.grantedFolders { _ in nil }.isEmpty, "a macOS without the call: closed, as before")
    }

    /// The private call this rests on is there and answers one of its three (this process's own rights: which one is not the test's).
    @Test func macOSAnswersWithoutAsking() throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect((0...2).contains(try #require(SSDProbe.askTCC("kTCCServiceSystemPolicyDesktopFolder"))))
    }
}
