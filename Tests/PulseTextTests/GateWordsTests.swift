import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T27: what My jobs says about an agent's job waiting at the gate.
@Suite struct GateWordsTests {
    init() { English.use() }

    @Test func eachReasonReadsAsItsCause() {
        #expect(GateWords.reason(nil) == "next in line")
        // What it waits for is its start line (its ask plus the headroom), not its ask (T39: a 12 GB job waiting at 15 GB
        // free read "needs 12.0 GB, 15.0 GB free").
        #expect(GateWords.reason(.memory(need: 12 << 30, available: 15 << 30, startsAt: 16 << 30)) == "needs 16.0 GB, 15.0 GB free")
        #expect(GateWords.reason(.memory(need: 12 << 30, available: 9 << 30)) == "needs 12.0 GB, 9.0 GB free", "an old state")
        #expect(GateWords.reason(.memory(need: 12 << 30, available: 5 << 30, startsAt: 14 << 30, promised: true)) == "needs 14.0 GB, Windows can give 5.0 GB", "not free memory (J7)")
        // T353: 40 MB short read "needs 6.0 GB, 6.0 GB free", on the page and in the notice.
        let line: UInt64 = 6 << 30
        #expect(GateWords.reason(.memory(need: 4 << 30, available: line - (40 << 20), startsAt: line)) == "needs 6.0 GB, 5.9 GB free")
        #expect(GateWords.reason(.memory(need: 4 << 30, available: line - (40 << 20), startsAt: line, promised: true)) == "needs 6.0 GB, Windows can give 5.9 GB")
        #expect(Gate.toldFree(line - (90 << 20), under: line) == line - (90 << 20) && Gate.toldFree(line, under: line) == line && Gate.toldFree(line, under: nil) == line, "told as it is where it reads less, or is not short")
        #expect(GateWords.reason(.gpuBusy(percent: 97)) == "GPU 97% busy")
        #expect(GateWords.reason(.cpuBusy(percent: 97, behind: "suite")) == "CPU 97% busy", "T269")
        #expect(GateWords.reason(.gpuJobStarting) == "another GPU job is starting")
        #expect(GateWords.reason(.pressure(.critical)) == "Memory pressure")
        // Unknown is said, never left blank as if nothing held the job.
        #expect(GateWords.reason(.unread) == "Unknown")
        #expect(GateWords.reason(.gamerMode) == "Gamer mode")
        // T133: a job that fits, held while the first nears its start.
        #expect(GateWords.reason(.nearLine(first: "nw-p2-export", gap: 3 << 30)) == "held so nw-p2-export can start first; it needs 3.0 GB more")
        #expect(GateWords.reason(.nearLine(first: "nw-p2-export", gap: 0)) == "held so nw-p2-export can start first", "nothing is short (T209)")
        // T116: Windows' heat is its hottest sensor, not a SoC: T105's sentence names it.
        #if os(Windows)
        #expect(GateWords.reason(.heat(celsius: 99.4)) == "too hot: 99°C")
        #else
        #expect(GateWords.reason(.heat(celsius: 97.4)) == "SoC too hot: 97°C")
        #endif
    }
}
