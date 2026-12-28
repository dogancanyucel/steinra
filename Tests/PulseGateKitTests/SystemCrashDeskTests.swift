import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit

/// T361: for an hour after a crash of the whole PC every agent that asks finds why its job is gone.
@Suite struct SystemCrashDeskTests {
    static let back = Date(timeIntervalSince1970: 1_798_431_266)
    let folder = TestFolder("gate-crash")

    @Test func theAgentsAreToldForAnHour() {
        let files = GateFiles(root: folder.url), crash = SystemCrash(back: Self.back, last: Self.back - 78, stop: "0x116", driver: "nvlddmkm.sys", jobs: ["gnomando-first", "cvar\nab"])
        func status(_ after: TimeInterval, _ crash: SystemCrash?) -> String {
            let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 8 << 30, pressure: .normal, gpuBusy: 1), now: Self.back + after, paused: [], crash: crash) { _ in true }
            return GateText.status(look.state, running: true, now: Self.back + after)
        }
        let said = "\n\(GateText.system) crashed at about \(GateClock.local(Self.back - 78)) and was up again at \(GateClock.local(Self.back)) (stop 0x116, driver nvlddmkm.sys): what ran then is gone, of the line gnomando-first, cvar ab — start again what is still needed\nmemory:"
        #expect(status(30, crash).contains(said), "\(status(30, crash))")
        #expect(files.state()?.crash == crash)
        #expect(!status(3_700, crash).contains("crashed") && files.state()?.crash == nil && !status(30, nil).contains("crashed"))
        // A state nobody has written anew since: the hour is counted by whoever reads it.
        let left = GateDesk.look(files: files, reading: GateReading(availableRAM: 8 << 30, pressure: .normal, gpuBusy: 1), now: Self.back + 30, paused: [], crash: crash) { _ in true }.state
        #expect(GateText.status(left, running: false, now: Self.back + 3_500).contains("crashed at about") && !GateText.status(left, running: false, now: Self.back + 3_700).contains("crashed"))
        #expect(status(30, SystemCrash(back: Self.back)).contains("\n\(GateText.system) crashed and was up again at \(GateClock.local(Self.back)): what ran then is gone — start again what is still needed\n"))
    }
}
