import Foundation
import Testing
@testable import PulseCore

/// T306: what `symbolscache status` says of macOS's crash-symbol store.
@Suite struct SymbolStoreTests {
    /// As the tool wrote it on the owner's Mac, 2026-12-25.
    static func status(used: String = "4964", bytes: String = "6.38 GB") -> String {
        """
        Target Status
            version:           1
            uptime:            1087 secs
            max entries:       16384
            used entries:      \(used)
            bytes total:       \(bytes)

        """
    }

    @Test func theToolsOwnTextIsRead() throws {
        let store = try #require(SymbolStore(status: Self.status()))
        #expect(store.used == 4964 && store.max == 16384)
        #expect(store.bytes == UInt64(6.38 * 1_073_741_824), "GB as the tool counts it, a power of 1024")
        #expect(!store.isFull)
    }

    @Test func fullIsEveryEntryTaken() throws {
        #expect(try #require(SymbolStore(status: Self.status(used: "16384", bytes: "45.45 GB"))).isFull)
        #expect(!(try #require(SymbolStore(status: Self.status(used: "16383")))).isFull)
    }

    @Test func everyUnitIsAPowerOf1024() {
        for (text, bytes) in [("0 B", 0), ("512 B", 512), ("1.50 KB", 1536), ("2.00 MB", 2_097_152), ("1.00 TB", 1_099_511_627_776)] as [(String, UInt64)] {
            #expect(SymbolStore(status: Self.status(bytes: text))?.bytes == bytes, "\(text)")
        }
    }

    @Test func aMissingLineOrAnUnreadableNumberIsUnknownNeverEmpty() {
        for line in ["max entries", "used entries", "bytes total"] {
            let cut = Self.status().split(separator: "\n").filter { !$0.contains(line) }.joined(separator: "\n")
            #expect(SymbolStore(status: cut) == nil, "\(line)")
        }
        #expect(SymbolStore(status: "") == nil && SymbolStore(status: "Unable to communicate with target") == nil)
        for bytes in ["6,38 GB", "6.38 XB", "6.38", "-1 GB", "nan GB"] { #expect(SymbolStore(status: Self.status(bytes: bytes)) == nil, "\(bytes)") }
        #expect(SymbolStore(status: Self.status(used: "many")) == nil)
    }

    /// T307: the first lines of `symbolscache list --tag system`, as the tool wrote them on 2026-12-25.
    @Test func theListSaysWhetherAnythingCanBeDeleted() {
        let head = "                                  UUID   UID      TAG  FILE-OFFSET       SIZE      GEN  VERS     ARCH\n"
        #expect(SymbolStore.holdsEntries(list: head + "  0057BC75-7C77-3752-AE22-28A8143DDA03   501   system  49295294464   16.00 KB\n") == true)
        #expect(SymbolStore.holdsEntries(list: "  No matching entries\n\n") == false)
        for text in ["", "\n", "Unable to communicate with target"] { #expect(SymbolStore.holdsEntries(list: text) == nil, "\(text)") }
    }

    /// Compacting writes what is left anew: with less than twice its size free it does not start.
    @Test func compactingNeedsTwiceWhatIsLeft() {
        #expect(SymbolStore.mayCompact(left: 100, free: 200) && !SymbolStore.mayCompact(left: 100, free: 199))
        #expect(!SymbolStore.mayCompact(left: 100, free: nil), "nobody says how much is free")
    }

    /// macOS's own store, deleted for good: never ticked by a scan, and the page asks a second time.
    @Test func itIsNeverTickedAndAsksASecondTime() {
        let now = Date()
        for fact in [nil, .used(now.addingTimeInterval(-200 * 86_400)), .emptyFolder] as [DiskUseFact?] { #expect(!DiskUseRules.ticked(.crashSymbols, DiskUse(fact, now: now))) }
        #expect(DiskCategory.crashSymbols.permanent && !DiskCategory.crashSymbols.isRebuiltCache)
        let row = DiskItem(category: .crashSymbols, target: SymbolStore.service, label: .symbolStore(used: 1, max: 2), paths: [], bytes: 1, ticked: false)
        #expect(DiskUseRules.asksAfterFirst([row]) == [.permanent])
    }

    @Test func itStandsAfterTheCrashReports() throws {
        let all = DiskCategory.allCases
        #expect(all.firstIndex(of: .crashSymbols) == all.firstIndex(of: .crashReports).map { $0 + 1 })
    }
}
