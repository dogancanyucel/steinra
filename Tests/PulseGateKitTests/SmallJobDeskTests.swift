import Foundation
import PulseCore
import Testing
import TestSupport
@testable import PulseGateKit

/// T286: which jobs are small, as the gate's desk judges it: by the ask, and by what the earlier runs held.
@Suite struct SmallJobDeskTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let gb: UInt64 = 1 << 30

    /// A test of 6 GB has run for ten minutes in a full memory; then `lint` asks.
    static func granted(need: UInt64, held: UInt64?, takesSmall: Bool = true) throws -> (granted: [String], asked: Int) {
        let folder = TestFolder("small-job"), files = GateFiles(root: folder.url)
        func ask(_ id: String, _ need: UInt64, at: Date) throws {
            try files.ask(GateRequest(id: id, name: id, folder: "C:\\p", command: ["x"], needRAM: need, gpu: false, client: JobKey(pid: 1, started: t0), askedAt: at, via: "cli"))
        }
        try ask("test", 6 * gb, at: t0 - 600)
        try files.write(grant: GateGrant(id: "test", grantedAt: t0 - 600))
        try ask("lint", need, at: t0)
        var asked = 0
        let reading = GateReading(availableRAM: gb, pressure: .normal, gpuBusy: 1, totalRAM: 16 * gb, renderRunning: true, commitFree: 9 * gb, takesSmall: takesSmall)
        let look = GateDesk.look(files: files, reading: reading, now: t0 + 1, paused: [], took: { r in asked += 1; return r.id == "lint" ? held : nil }) { _ in true }
        return (look.granted, asked)
    }

    @Test func aJobIsSmallByItsAskAndByWhatItsEarlierRunsHeld() throws {
        #expect(try Self.granted(need: Gate.smallNeed, held: nil).granted == ["lint"], "its first run")
        #expect(try Self.granted(need: Self.gb, held: Gate.smallNeed).granted == ["lint"])
        #expect(try Self.granted(need: Self.gb, held: Gate.smallNeed + 1).granted.isEmpty, "asked 1.5 GB and held 4.5, as a suite did that day")
        #expect(try Self.granted(need: Gate.smallNeed + 1, held: Self.gb).granted.isEmpty)
        let room = try Self.granted(need: Self.gb, held: nil, takesSmall: false)
        #expect(room.granted.isEmpty && room.asked == 0, "asked only while it counts")
    }
}
