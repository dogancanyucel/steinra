import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T357: the graphics card's own memory as Windows counts it, and each process's part of it.
@Suite struct CardReadsTests {
    static let mb: UInt64 = 1 << 20
    /// The laptop's three adapters, 2026-12-28: the card, the processor's own GPU, and Windows' drawing without one.
    static let adapters: [(luid: String, bytes: UInt64)] = [("luid_0x00000000_0x000101b3", 3_962 << 20), ("luid_0x00000000_0x0000fe19", 128 << 20), ("luid_0x00000000_0x0001017a", 0)]

    @Test func theCardIsTheOneWithMemoryOfItsOwn() {
        #expect(WinCardWatch.card(Self.adapters)?.luid == "luid_0x00000000_0x000101b3")
        #expect(WinCardWatch.card(Array(Self.adapters.dropFirst())) == nil, "GPU Eco takes the card off the bus: 128 MB are no card")
        #expect(WinCardWatch.card(Self.adapters + [("luid_0x00000000_0x00020000", 8_000 << 20)])?.bytes == 8_000 << 20, "of two cards the bigger")
        #expect(WinCardWatch.card([]) == nil)
    }

    /// The counters write the letters large; a process stands there once for each adapter it draws on.
    @Test func onlyWhatLiesOnTheCardCounts() throws {
        let card = try #require(WinCardWatch.card(Self.adapters)), its = "luid_0x00000000_0x000101B3_phys_0", other = "luid_0x00000000_0x0000FE19_phys_0"
        let read = try #require(WinCardWatch.reading(card, used: [(other, 9 << 20), (its, 1_535 << 20)],
                                                     processes: [("pid_8796_" + its, 1_415 << 20), ("pid_14076_" + its, 65 << 20), ("pid_14076_" + other, 30 << 20), ("pid_9_" + its, 0), ("pid_10_" + its, -5)]))
        #expect(read.memory == CardMemory(total: 3_962 * Self.mb, free: 2_427 * Self.mb) && read.held == [8796: 1_415 * Self.mb, 14076: 65 * Self.mb])
        #expect(read.held(by: [8796, 14076, 4]) == 1_480 * Self.mb && read.held(by: []) == 0)
        #expect(WinCardWatch.reading(card, used: [(other, 9 << 20)], processes: []) == nil, "Windows says nothing of the card: nothing is known, and no job is held for it")
        #expect(WinCardWatch.reading(card, used: [(its, 5_000 << 20)], processes: [])?.memory.free == 0, "more in use than there is: none free")
        let huge = WinCardWatch.reading(card, used: [(its, .max), (its, .max)], processes: [("pid_5_" + its, .max), ("pid_5_" + its, .max), ("pid_6_" + its, .max)])
        #expect(huge?.memory.free == 0 && huge?.held(by: [5, 6]) == .max, "a driver's nonsense ends no sum in a trap")
    }

    /// This PC's own answer: a card is read whole, or there is none.
    @Test func thisPCsCardIsRead() {
        let watch = WinCardWatch(), card = WinCardWatch.card(GPUSensors().ownMemory())
        guard let card else { #expect(watch.read() == nil); return }
        #expect(card.luid.wholeMatch(of: /luid_0x[0-9a-f]{8}_0x[0-9a-f]{8}/) != nil)
        for _ in 0..<2 {
            guard let read = watch.read() else { Issue.record("Windows gives no reading of the card"); return }
            #expect(read.memory.total == card.bytes && read.memory.free <= card.bytes && read.held.values.allSatisfy { $0 > 0 && $0 <= card.bytes })
        }
    }
}
