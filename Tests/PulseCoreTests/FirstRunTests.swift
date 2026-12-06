import Foundation
import Testing
@testable import PulseCore

/// T61 (owner, 2026-11-21): the first-run window shows once, its alerts step asks for notifications, the donation ask
/// is the last step, and the main window opens after it.
@Suite struct FirstRunTests {
    @Test func aFirstLaunchShowsItAndLeavesTheNotificationPromptToTheStep() {
        let launch = FirstRun.launch(alreadyShown: false, arguments: ["/Applications/Steinra.app/Contents/MacOS/Steinra"])
        #expect(launch == .show)
        #expect(!FirstRun.asksForNotificationsAtLaunch(launch))
    }

    @Test func onceShownItNeverShowsAgainAndLaterLaunchesAskAsBefore() {
        let launch = FirstRun.launch(alreadyShown: true, arguments: ["Steinra"])
        #expect(launch == .skip)
        #expect(FirstRun.asksForNotificationsAtLaunch(launch))
    }

    @Test func aCheckRunDoesNotUseUpTheOneTime() {
        // An agent's `--open jobs` or a selftest on a Mac that never saw the window: skipped, and not recorded (only
        // `.show` records), so the person still gets it at their own first launch.
        for args in [["Steinra", "--open", "jobs"], ["Steinra", "--open", "disk", "--scan"], ["Steinra", "--order-selftest"],
                     ["Steinra", "--label-selftest", "/tmp/x"], ["Steinra", "--print-report"]] {
            #expect(FirstRun.launch(alreadyShown: false, arguments: args) == .skip, "\(args)")
        }
    }

    @Test func openWelcomeShowsItAgainWithoutRecording() {
        #expect(FirstRun.launch(alreadyShown: true, arguments: ["Steinra", "--open", "welcome"]) == .showAgain)
        #expect(FirstRun.launch(alreadyShown: false, arguments: ["Steinra", "--open", "jobs,welcome"]) == .showAgain)
        #expect(FirstRun.asksForNotificationsAtLaunch(.showAgain))
    }

    @Test func theStepsRunLanguageThenAlertsThenTheDonationLast() {
        #expect(FirstRun.Step.allCases == [.language, .alerts, .support])
        #expect(FirstRun.Step.language.next == .alerts)
        #expect(FirstRun.Step.alerts.next == .support)
        #expect(FirstRun.Step.support.next == nil)
    }

    /// The donation step: Return must neither give money away nor turn it down, so neither button is the default
    /// (DECISIONS 2026-11-21 T61). The window ends at the next function, a structural marker.
    @Test func theDonationStepHasNoDefaultButton() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/Pulse/WelcomeView.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "case .support:\n            // The same size"))
        let end = try #require(source.range(of: "private func advance()", range: start.upperBound..<source.endIndex))
        let step = source[start.upperBound..<end.lowerBound]
        #expect(step.contains("ThisApp.sponsors"))
        #expect(step.contains("commonNotNow"))
        #expect(!step.contains("defaultAction"))
    }
}
