import Foundation
import Testing
@testable import PulseCore
@testable import PulseGateKit

/// T202 (G4-3): state.json can be written by any program; a value no whole number fits used to trap `Int(_:)` in
/// `steinra status`, MCP's gpu_status/job_status and every look of a waiting client. Now it reads "?".
@Suite struct GateTextTrapTests {
    @Test func aReadingNoNumberFitsIsAQuestionMark() {
        for bad in [1e300, -1e300, Double.nan, Double.infinity] {
            #expect(GateText.describe(.gpuBusy(percent: bad, limit: 80)).contains("GPU is ? % busy"))
            #expect(GateText.describe(.gpuBusy(percent: 50, limit: bad)).contains("under ? %"))
            #expect(GateText.describe(.gpuBusy(percent: bad)).contains("GPU is ? % busy"))
            #expect(GateText.describe(.heat(celsius: bad)).contains("at ? °C"))
            let state = GateState(time: Date(timeIntervalSince1970: 0), availableRAM: nil, pressure: .normal, gpuBusy: bad,
                                  waiting: [], running: [], hottestSoC: bad)
            let text = GateText.status(state, running: false, now: Date(timeIntervalSince1970: bad.isFinite ? bad : 0))
            #expect(text.contains("GPU: ? % busy"), "\(text)")
        }
        #expect(GateText.describe(.gpuBusy(percent: 72.4, limit: 80)).contains("GPU is 72 % busy — starts under 80 %"))
    }
}
