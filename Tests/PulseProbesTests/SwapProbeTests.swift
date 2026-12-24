import Darwin
import Testing
@testable import PulseProbes

/// T293: read of his own processes, without a password; checked against `top`'s CMPRS for a daemon of 4.7 GB (2026-12-24).
@Suite struct SwapProbeTests {
    @Test func itTellsOfHisOwnProcessesAlone() throws {
        let read = SwapProbe.squeezed([getpid(), 1, 99_999_999])
        #expect(Array(read.keys) == [getpid()], "neither root's launchd nor one that is not there")
        #expect(try #require(read[getpid()]) < 1 << 40)
    }
}
