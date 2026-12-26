import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T329: past its limit Windows' Recycle Bin deletes the oldest things in it for good and says nothing. Measured on a disk of its own on 2026-12-26: a bin of 102 MB, files of 10 MB.
@Suite(.serialized) struct BinRoomTests {
    private static let mb: UInt64 = 1 << 20

    @Test func whatHasNoRoomBesideTheRestStays() {
        #expect(BinRoom.left(need: 10 * Self.mb, held: 90 * Self.mb, limit: 102 * Self.mb) == nil)
        #expect(BinRoom.left(need: 10 * Self.mb, held: 100 * Self.mb, limit: 102 * Self.mb) == 2 * Self.mb, "the eleventh file took the first one's place")
        #expect(BinRoom.left(need: 2 * Self.mb, held: 100 * Self.mb, limit: 102 * Self.mb) == nil, "to the brim")
        #expect(BinRoom.left(need: 1, held: 135 * Self.mb, limit: 102 * Self.mb) == 0, "compressed files may stand over the limit")
        #expect(BinRoom.left(need: 200 * Self.mb, held: 100 * Self.mb, limit: 102 * Self.mb) == nil, "bigger than the whole bin: Windows asks, and takes nothing else along")
    }

    /// 26,418 MB is what Windows wrote down for the laptop's drive of 487,345 MB, 102 for a disk of 1,023.
    @Test func theLimitWindowsTakesByItself() {
        #expect(BinRoom.usualLimit(drive: 511_022_460_928) / Self.mb == 26_415)
        #expect(BinRoom.usualLimit(drive: 1_072_623_616) / Self.mb == 102)
    }

    @Test func theQuestionSaysSoWhenAllThatIsTickedDoesNotFit() {
        #expect(BinRoom.short([60 * Self.mb, 40 * Self.mb], held: 0, limit: 102 * Self.mb) == nil)
        #expect(BinRoom.short([60 * Self.mb, 40 * Self.mb], held: 50 * Self.mb, limit: 102 * Self.mb) == 52 * Self.mb)
        #expect(BinRoom.short([300 * Self.mb, 40 * Self.mb], held: 50 * Self.mb, limit: 102 * Self.mb) == nil, "about the big one Windows asks by itself")
    }

    /// The move itself, with a made-up bin: what fits goes and is counted without asking the bin again, what does not is never handed to Windows.
    @Test func onlyWhatFitsIsHandedToWindows() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ZzBinRoom" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); BinRoom.forget() }
        let paths = try (1...3).map { n -> String in
            let file = folder.appendingPathComponent("\(n).bin")
            try Data(count: 40_000).write(to: file)
            return file.path.replacingOccurrences(of: "/", with: "\\")
        }
        BinRoom.forget()
        var moved: [String] = [], asked = 0
        let now = Date()
        func put(_ path: String, at: Date = now) -> Refusal? {
            BinRoom.put(path, limit: { _ in 100_000 }, held: { _ in asked += 1; return 10_000 }, now: at) { moved.append(path); return nil }
        }
        #expect(put(paths[0]) == nil && put(paths[1]) == nil && put(paths[2]) == .recycleBinFull(room: 10_000))
        #expect(moved == Array(paths[0...1]) && asked == 1)
        #expect(put(paths[2], at: now + BinRoom.keeps + 1) == nil && asked == 2, "he emptied it meanwhile: read again")
        #expect(put(paths[2], at: now - 60) == nil && asked == 3, "the clock was set back: read again")
        #expect(BinRoom.put(paths[0], limit: { _ in 200_000 }, held: { _ in nil }, now: now - 60) { .notPermitted } == .notPermitted && put(paths[0], at: now - 60) == nil && asked == 4, "one that did not go: read again")
        BinRoom.forget()
        #expect(BinRoom.put(paths[0], limit: { _ in 100_000 }, held: { _ in nil }) { .notPermitted } == .notPermitted, "a bin that cannot be asked: Windows' own answer")
    }

    /// This machine's own drive answers, and both ways into the bin go through the check.
    @Test func everyWayIntoTheBinIsChecked() throws {
        let root = try #require(BinRoom.root(of: FileManager.default.temporaryDirectory.path.replacingOccurrences(of: "/", with: "\\")))
        #expect(root.hasSuffix(":\\") && (BinRoom.limit(root: root) ?? 0) > 100 * Self.mb && BinRoom.held(root: root) != nil)
        let sources = GraphiteLookTests.sources.deletingLastPathComponent().appendingPathComponent("PulseWinProbes")
        var ways: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: sources.path) where name.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            ways += text.components(separatedBy: "\n").filter { $0.contains("FOF_ALLOWUNDO") }.map { _ in name }
            for line in text.components(separatedBy: "\n") where line.contains("shellRecycle(") {
                #expect(line.contains("{ BinRoom.put(path) { shellRecycle(path") || line.hasPrefix("    private static func shellRecycle("), "\(name): \(line)")
            }
        }
        #expect(ways.sorted() == ["DiskFolders.swift", "InstalledApps.swift"], "a new way into the bin goes through BinRoom.put too: \(ways)")
        let clean = try String(contentsOf: sources.appendingPathComponent("DiskFolders.swift"), encoding: .utf8)
        let whole = try #require(clean.range(of: "if item.category == .aiModels, let first = item.paths.first, let room = BinRoom.short([(first, there ?? measured(item))], emptied: false) {"))
        #expect(whole.lowerBound < (try #require(clean.range(of: "AIModelFolders.release(item, places"))).lowerBound, "a model goes whole or not at all, and is asked for before Docker's index is changed")
        for (page, emptied) in [("DiskPage.swift", "bin != nil"), ("GonePage.swift", "false"), ("UninstallPage.swift", "false")] {
            let text = try String(contentsOf: GraphiteLookTests.sources.appendingPathComponent(page), encoding: .utf8)
            #expect(text.contains("emptied: \(emptied)) { body += \"\\n\\n\" + Refusal.recycleBinFull(room: room).text }"), "\(page) asks without saying it")
        }
    }

    @Test func theElevatedCopyHandsItOver() {
        let text = WinGoneRules.encode([(id: "a", why: .recycleBinFull(room: 5_000_000))])
        #expect(WinGoneRules.decode(text)["a"] == .some(.recycleBinFull(room: 5_000_000)))
    }
}
