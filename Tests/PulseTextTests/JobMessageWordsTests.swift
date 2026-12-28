import Foundation
import PulseCore
import Testing
@testable import PulseText

/// T333 (owner, 2026-12-27: told of every end without a word of what had ended).
@Suite struct JobMessageWordsTests {
    static func run(_ exit: Int32?) -> JobRun {
        JobRun(name: "cairn-android-ui", folder: "/Users/x/Projects/20dk'lik ", seconds: 1020, exit: exit, ended: Date(timeIntervalSince1970: 1_800_000_000), memory: nil)
    }

    @Test func theMessageNamesTheJobItsProjectItsTimeAndAFailure() {
        let good = JobMessage.words(Self.run(0)), bad = JobMessage.words(Self.run(1))
        #expect(good.title == "cairn-android-ui" && good.body == factLine(["20dk'lik", Format.duration(1020)]))
        #expect(bad.title == tf(.notifyJobFailedTitle, ["job": "cairn-android-ui"]) && bad.title != good.title && bad.body == good.body)
        #expect(JobMessage.words(Self.run(nil)).title == good.title, "an end nobody saw is no failure")
        #if os(Windows)  // Foundation splits a path at "\" there alone; no job of the Mac's has such a folder
        let windows = JobRun(name: "gnomando-build", folder: "C:\\Users\\me\\Desktop\\gnomando-windows", seconds: 1020, exit: 0, ended: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(JobMessage.words(windows).body == factLine(["gnomando-windows", Format.duration(1020)]), "a folder as Windows writes it")
        #endif
    }

    /// The gate tells of the jobs that ran to their own end, by his choice, and Settings says so where macOS shows nothing.
    @Test func theGateTellsOfWholeRunsAlone() throws {
        let gate = try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift")
        #expect(gate.contains("            for run in chosen.wanted(whole) { tellEnd?(run) }\n"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/Monitor.swift").contains("GateKeeper.shared.tellEnd = { [weak self] in self?.notifier.deliverJobEnd($0) }"))
        let settings = try JobsRedrawTests.source("Sources/Pulse/SettingsView.swift")
        #expect(settings.contains("if jobMessage != .off, monitor.notifier.permission == .denied {") && settings.contains("Task { await monitor.notifier.ask() }"))
    }
}
