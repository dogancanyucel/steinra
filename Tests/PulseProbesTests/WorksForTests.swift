import Foundation
import PulseCore
import TestSupport
import Testing
@testable import PulseProbes

/// T338: macOS still names whom a process works for. The call is private: should it go in a later macOS, this says so.
@Suite struct WorksForTests {
    @Test func macOSNamesSomebody() throws {
        #expect(try #require(ProcessProbe.worksFor(getpid())) > 1)
        #expect(ProcessProbe.worksFor(-5) == nil)
    }

    @Test func bothListsCountWithTheHelpers() throws {
        func source(_ name: String) throws -> String {
            try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Pulse/" + name), encoding: .utf8)
        }
        #expect(try source("GateKeeper.swift").contains("helpers: JobHelpers.bytes(rows, worksFor: ProcessProbe.worksFor), simulators:"))
        let control = try source("WorkControl.swift")
        #expect(control.contains("ended: ended, helpers: helpers, pipes:") && control.contains("ended: ended, helpers: helpers),\n"))
    }
}
