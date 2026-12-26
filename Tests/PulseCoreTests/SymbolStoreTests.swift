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
    }

    /// Full is every entry taken: one short of it is 99 %, never rounded up.
    @Test func fullIsEveryEntryTaken() throws {
        #expect(try #require(SymbolStore(status: Self.status(used: "16384", bytes: "45.45 GB"))).percentFull == 100)
        #expect(try #require(SymbolStore(status: Self.status(used: "16383"))).percentFull == 99)
        #expect(SymbolStore.percentFull(used: 5420, max: 16384) == 33 && SymbolStore.percentFull(used: 1, max: 0) == 0)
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

    /// T308: `symbolscache list --tag system`, as the tool wrote it on 2026-12-26: 2,136 entries of 1.84 GB in a store of 6.30.
    static func list(_ sizes: [String], count: Int? = nil) -> String {
        "                                  UUID   UID      TAG  FILE-OFFSET       SIZE      GEN  VERS     ARCH D REG  #SYMS  #SRCS    FLAGS       TEXT\n"
            + sizes.map { "  003D6A78-DE13-376D-9E7F-3F762975C305   501   system  55738007552   \($0)    23668   7.0    arm64    50 165085      0        2     0.00 B  /usr/lib/a b.dylib\n" }.joined()
            + "  \(count ?? sizes.count) matching entries\n\n"
    }
    @Test func whatCanBeDeletedIsTheSumOfTheListedEntries() {
        #expect(SymbolStore.deletable(list: Self.list(["14.41 MB", "144.00 KB", "16.00 KB"])) == UInt64(14.41 * 1_048_576) + 160 * 1024)
        #expect(SymbolStore.deletable(list: "  No matching entries\n\n") == 0)
        for text in ["", "\n", "Unable to communicate with target", Self.list(["1.00 MB"], count: 2), Self.list(["1.00 MB", "? MB"]), String(Self.list(["1.00 MB", "2.00 MB"]).dropLast(24))] {
            #expect(SymbolStore.deletable(list: text) == nil, "cut off or not read: unknown, never less. \(text)")
        }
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
