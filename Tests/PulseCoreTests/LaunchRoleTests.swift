import Foundation
import Testing
@testable import PulseCore

/// `--print-report` beside a running Steinra woke the job the owner had paused (reproduced 2026-12-20).
@Suite struct LaunchRoleTests {
    @Test func aCopyThatPrintsLeavesTheJobsAlone() {
        for flag in ["--print-report", "--print-ssd", "--trash-pip-selftest"] {
            #expect(LaunchRole(arguments: ["Steinra", flag]) == .printer)
            #expect(FirstRun.launch(alreadyShown: false, arguments: ["Steinra", flag]) == .skip, "nor does it use up the first-run window")
        }
        for args in [["Steinra"], ["Steinra", "--open", "jobs"], ["Steinra", "--order-selftest"], ["Steinra", "--alert-selftest"], []] {
            #expect(LaunchRole(arguments: args) == .app)
        }
    }

    @Test func aRefusedLogoutIsOverAfterTwoMinutes() {
        let said = Date(timeIntervalSince1970: 1_797_000_000)
        #expect(!SessionEnd.isEnding(saidAt: nil, now: said))
        #expect(SessionEnd.isEnding(saidAt: said, now: said.addingTimeInterval(119)))
        #expect(!SessionEnd.isEnding(saidAt: said, now: said.addingTimeInterval(121)))
        #expect(!SessionEnd.isEnding(saidAt: said, now: said.addingTimeInterval(-3_600)), "the clock set back")
    }
}
