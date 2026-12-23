import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T202 (G2-1): Clean up emptied the Recycle Bin after moving the ticked rows into it, so a ticked bin took that
/// clean-up's own moves with it for good, though the first question said they stay in the bin until it is emptied. The
/// order is now bin first, moves after; and a bin that grew since the confirmation is not emptied.
@Suite struct CleanUpOrderTests {
    let bin = WinDiskItem(category: .recycleBin, label: .trashEntries(12), paths: [], bytes: 3_000, ticked: true)

    @Test func theBinIsEmptiedBeforeTheMoves() {
        var steps: [String] = []
        let done = DiskFolders.cleanUp(bin: bin, binName: "Recycle Bin", readBin: { .init(entries: 12, bytes: 3_000, names: nil) },
                                       emptyBin: { steps.append("empty"); return nil }) {
            steps.append("move"); return []
        }
        #expect(steps == ["empty", "move"])
        #expect(done.failures.isEmpty && done.bin == nil)
    }

    @Test func aBinThatGrewSinceTheQuestionIsLeftAsItIs() {
        for now in [(13, 3_000), (12, 3_001)] as [(Int, UInt64)] {
            var emptied = false, moved = false
            let done = DiskFolders.cleanUp(bin: bin, binName: "Recycle Bin", readBin: { .init(entries: now.0, bytes: now.1, names: nil) },
                                           emptyBin: { emptied = true; return nil }) { moved = true; return [] }
            #expect(!emptied && moved, "the rows still go to the bin")
            #expect(done.failures == [DiskFailure(label: .trashEntries(12), problems: [.touchedSinceTheScan("Recycle Bin")], key: "recycleBin:bin")])
        }
        var emptied = false
        _ = DiskFolders.cleanUp(bin: bin, binName: "Recycle Bin", readBin: { nil }, emptyBin: { emptied = true; return nil }) { [] }
        #expect(!emptied, "a bin Windows does not describe is not emptied")
    }

    /// T223: he emptied the bin himself after the scan and then deleted one file by mistake. "No more than was asked" emptied it, file and all.
    @Test func aBinThatHoldsSomethingElseIsNotEmptied() {
        var seen = bin
        seen.inBin = ["C:$IA", "C:$IB", "D:$IC"]
        func empties(_ bin: WinDiskItem, _ entries: Int, _ bytes: UInt64, _ names: Set<String>?) -> Bool {
            var emptied = false
            _ = DiskFolders.cleanUp(bin: bin, binName: "Recycle Bin", readBin: { .init(entries: entries, bytes: bytes, names: names) }, emptyBin: { emptied = true; return nil }) { [] }
            return emptied
        }
        #expect(!empties(seen, 1, 500, ["C:$ITHESIS"]) && !empties(seen, 3, 3_000, ["C:$IA", "C:$IB", "C:$ITHESIS"]))
        #expect(empties(seen, 12, 3_000, ["C:$IA", "C:$IB", "D:$IC"]) && empties(seen, 1, 500, ["C:$IA"]), "what he took out himself is no reason")
        // Without the names nobody knows what a smaller bin holds.
        #expect(!empties(bin, 1, 500, nil) && !empties(seen, 1, 500, nil) && !empties(bin, 1, 500, ["C:$IA"]) && empties(bin, 12, 3_000, nil))
    }

    /// Windows' own names, on the real bin: a throwaway file put there is one more entry, and is taken out again.
    @Test func anEntryOfTheBinIsSeenByItsName() throws {
        let mark = "steinra-bin-" + UUID().uuidString, path = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + mark + ".txt"
        func entries() -> Set<String> {
            Set(LargeFiles.fixedDrives().flatMap { d in (DiskFolders.children(of: String(d.prefix(2)) + "\\$Recycle.Bin") ?? []).flatMap { DiskFolders.children(of: $0.path) ?? [] } }
                .filter { $0.name.uppercased().hasPrefix("$I") }.map(\.path))
        }
        let before = entries()
        try Data("x".utf8).write(to: URL(fileURLWithPath: path))
        defer { TestRecycleBin.purge(containing: mark) }
        #expect(InstalledApps.recycle(path, owner: nil) == nil && !entries().subtracting(before).isEmpty)
        #expect(DiskFolders.binNames(count: -1) == nil, "not as many as Windows counts: not known")
    }

    @Test func withNoBinTickedOnlyTheMovesRun() {
        var emptied = false
        let failure = DiskFailure(label: "Temp", problems: [.refused(.notPermitted)])
        let done = DiskFolders.cleanUp(bin: nil, binName: "Recycle Bin", readBin: { .init(entries: 1, bytes: 1, names: nil) },
                                       emptyBin: { emptied = true; return nil }) { [failure] }
        #expect(!emptied && done.failures == [failure])
    }
}
