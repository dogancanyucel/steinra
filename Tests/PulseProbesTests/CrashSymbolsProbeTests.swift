import Foundation
import Synchronization
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T306: macOS's crash-symbol store on Clean up disk. No test runs the tool that empties it.
@Suite struct CrashSymbolsProbeTests {
    private static func status(_ used: Int, _ bytes: String) -> String {
        "Target Status\n    version:           1\n    max entries:       16384\n    used entries:      \(used)\n    bytes total:       \(bytes)\n\n"
    }
    /// What the tool lists as deletable: one entry of this size.
    private static func list(_ size: String) -> String {
        "    UUID   UID      TAG  FILE-OFFSET       SIZE\n  0057BC75-7C77-3752-AE22-28A8143DDA03   501   system  49295294464   \(size)\n  1 matching entries\n"
    }
    private static let some = list("40.00 GB")
    private static func gb(_ n: Double) -> UInt64 { UInt64(n * 1_073_741_824) }

    @Test func theStoreIsOneRowNeverTicked() throws {
        let g = DiskProbe.crashSymbols(list: Self.some, status: Self.status(16384, "45.45 GB"))
        let row = try #require(g.items.first)
        #expect(g.items.count == 1 && g.note == nil && g.category == .crashSymbols)
        #expect(row.label == .symbolStore(used: 16384, max: 16384) && row.bytes == Self.gb(40), "what can go, not the whole store")
        #expect(!row.ticked && row.use.state == .unknown && row.paths.isEmpty)
    }

    @Test func aSmallStoreIsNoRowAndAnUnreadOneIsNotEmpty() {
        // 4.51 GB stood on the row while 234 MB of them could go (T308).
        let small = DiskProbe.crashSymbols(list: Self.list("95.00 MB"), status: Self.status(3211, "4.51 GB"))
        #expect(small.items.isEmpty && small.note == .nothingCached && small.bytes == 0)
        #expect(DiskProbe.crashSymbols(list: Self.list("96.00 MB"), status: Self.status(3211, "4.51 GB")).items.count == 1, "100 MB and more")
        for status in [nil, "", "Unable to communicate with target"] as [String?] {
            let unread = DiskProbe.crashSymbols(list: Self.some, status: status)
            #expect(unread.items.isEmpty && unread.note == .folderUnread && unread.bytes == nil, "unknown, never nothing")
        }
    }

    /// T307: just emptied, the store still held 6.38 GB nothing of which could be deleted.
    @Test func aStoreWithNothingToDeleteIsNoRow() {
        for status in [Self.status(4964, "6.38 GB"), nil] as [String?] {
            let none = DiskProbe.crashSymbols(list: "  No matching entries\n\n", status: status)
            #expect(none.items.isEmpty && none.note == .nothingCached && none.bytes == 0)
        }
        for list in [nil, "Unable to communicate with target"] as [String?] {
            let unread = DiskProbe.crashSymbols(list: list, status: Self.status(4964, "6.38 GB"))
            #expect(unread.items.isEmpty && unread.note == .folderUnread && unread.bytes == nil, "nobody says that it is empty")
        }
    }

    /// Removes the row of a 45.45 GB store. - answers: what the tool's status says, one after the other. - free: the disk's room.
    private func removed(_ answers: [String?], free: UInt64? = nil, code: Int32 = 0, compact: Int32 = 0) throws -> (out: DiskProbe.Outcome, id: String, calls: [String]) {
        let row = try #require(DiskProbe.crashSymbols(list: Self.some, status: Self.status(16384, "45.45 GB")).items.first)
        let calls = Mutex<[String]>([]), left = Mutex(answers)
        let actions = DiskProbe.Actions(moveToTrash: { p in calls.withLock { $0.append("trash " + p) } }, erase: { p in calls.withLock { $0.append("erase " + p) } },
                                        run: { tool, args in
                                            calls.withLock { $0.append(([tool] + args).joined(separator: " ")) }
                                            return (args == ["compact"] ? compact : code, nil)
                                        },
                                        admin: { c in calls.withLock { $0.append("admin " + c) } }, hasFinishedFile: { _ in false },
                                        symbolStatus: {
                                            calls.withLock { $0.append("status") }
                                            return left.withLock { $0.isEmpty ? nil : $0.removeFirst() }
                                        }, diskFree: { free })
        let out = DiskProbe.remove([row], home: NSTemporaryDirectory() + "no-home", actions: actions)
        return (out, row.id, calls.withLock { $0 })
    }
    private static let delete = "/usr/bin/symbolscache delete --tag system", compact = "/usr/bin/symbolscache compact"

    @Test func itIsEmptiedThenCompactedAndWhatWentIsWhatTheToolSays() throws {
        let r = try removed([Self.status(16384, "45.00 GB"), Self.status(4964, "6.00 GB"), Self.status(3211, "4.00 GB")], free: Self.gb(12))
        #expect(r.calls == ["status", Self.delete, "status", Self.compact, "status"], "these two commands in this order, nothing else, no password")
        #expect(r.out.done == [r.id] && r.out.failed.isEmpty)
        #expect(r.out.erased == Self.gb(41) && r.out.movedToTrash == 0, "what macOS keeps is not said to be freed")
    }

    @Test func aShortDiskIsNotCompacted() throws {
        for free in [Self.gb(12) - 1, nil] {
            let r = try removed([Self.status(16384, "45.00 GB"), Self.status(4964, "6.00 GB")], free: free)
            #expect(r.calls == ["status", Self.delete, "status"] && r.out.erased == Self.gb(39))
        }
    }

    @Test func aFailedCompactStillCountsTheDelete() throws {
        let r = try removed([Self.status(16384, "45.00 GB"), Self.status(4964, "6.00 GB"), Self.status(4964, "6.00 GB")], free: Self.gb(100), compact: 1)
        #expect(r.out.done == [r.id] && r.out.failed.isEmpty && r.out.partly.isEmpty && r.out.erased == Self.gb(39))
        #expect(try removed([Self.status(16384, "45.00 GB"), Self.status(4964, "6.00 GB"), nil], free: Self.gb(100)).out.erased == Self.gb(39), "nor does a missing last answer take it away")
    }

    @Test func withoutTheSecondAnswerTheRowsSizeIsSaid() throws {
        let unknown = try removed([Self.status(16384, "45.00 GB"), nil], free: Self.gb(500))
        #expect(unknown.out.erased == Self.gb(40) && !unknown.calls.contains(Self.compact), "nobody says how much a compact would write")
        #expect(try removed([nil, Self.status(4964, "6.45 GB")]).out.erased == Self.gb(40), "nor is the rest taken off what could go when nobody said what stood before")
        #expect(try removed([Self.status(1, "1.00 GB"), Self.status(2, "2.00 GB")]).out.erased == 0, "a store that grew meanwhile freed nothing")
    }

    @Test func aRefusalIsSaidAndNothingIsCounted() throws {
        let r = try removed([Self.status(16384, "45.45 GB"), Self.status(4964, "6.38 GB")], free: Self.gb(500), code: 1)
        #expect(r.out.failed.map(\.problems) == [[.refused(.exitedSilently(tool: "symbolscache", code: 1))]])
        #expect(r.out.done.isEmpty && r.out.erased == 0 && r.out.movedToTrash == 0 && !r.calls.contains(Self.compact))
    }
}
