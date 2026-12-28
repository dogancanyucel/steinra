import Foundation
import Testing
@testable import PulseCore

/// T333 (owner, 2026-12-27): which jobs of the gate's he is told of as they end.
@Suite struct JobMessageTests {
    static func run(_ name: String, _ seconds: Double, exit: Int32?) -> JobRun {
        JobRun(name: name, folder: "/p/Cairn", seconds: seconds, exit: exit, ended: Date(timeIntervalSince1970: 1_800_000_000), memory: nil)
    }

    @Test func onlyTheOnesHeChose() {
        let ended = [Self.run("short", 3, exit: 0), Self.run("red", 3, exit: 1), Self.run("almost", 299.9, exit: 0), Self.run("long", 300, exit: 0), Self.run("unseen", 4, exit: nil)]
        for (choice, told) in [(JobMessage.off, []), (.failed, ["red"]), (.fiveMinutes, ["long"]), (.every, ended.map(\.name))] as [(JobMessage, [String])] {
            #expect(choice.wanted(ended).map(\.name) == told, "\(choice)")
        }
    }

    @Test func nobodyIsToldUnasked() { #expect(JobMessage.standard == .off) }

    /// render-run.sh asks for this key by name.
    @Test func theKeyTheAgentsScriptsReadStays() { #expect(JobMessage.key == "jobMessage") }
}
