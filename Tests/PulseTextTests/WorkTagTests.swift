import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

@Suite struct WorkTagTests {
    /// T149: a job nobody is above says so; one somebody started keeps that name.
    @Test func aJobLeftBehindIsTaggedAsRunningInTheBackground() {
        func item(_ detail: String, left: Bool, kind: WorkItem.Kind = .command) -> WorkItem {
            WorkItem(kind: kind, name: "x", detail: detail, cpuPercent: nil, bytes: 0, started: nil, pid: 1, isLeftBehind: left)
        }
        #expect(item("", left: true).tag == t(.workBackground) && !t(.workBackground).isEmpty)
        #expect(item("Noodlewhy", left: true).tag == factLine(["Noodlewhy", t(.workBackground)]), "whose it is too (T210)")
        #expect(item("tmux", left: false).tag == "tmux" && item("", left: false).tag.isEmpty)
        #expect(item("", left: false, kind: .claudeApp).tag == t(.workClaudeAppDetail))
    }
}
