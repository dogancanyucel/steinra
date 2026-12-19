import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// The stuck crash reporter's words (owner, 2026-12-13): the program by its own name, its share of a core and for how
/// long, and that quitting it loses only the unsent report; the week's list names the kind; the menu bar does not light.
@Suite struct StuckWordsTests {
    init() { English.use() }

    @Test func theNoticeNamesTheReporterItsShareAndWhatQuittingLoses() {
        let a = Alert(kind: .stuckReporter, key: "stuck:1:2",
                      facts: .stuckReporter(app: "CrashReportClient", percent: 98, minutes: 3210),
                      time: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(a.titleText == "CrashReportClient is stuck")
        #expect(a.bodyText.contains("98%"))
        #expect(a.bodyText.contains("53 hr, 30 min"), "the app's own duration, as every alert says it")
        #expect(a.bodyText.contains("loses only that unsent crash report"))
        #expect(!a.titleText.contains("{") && !a.bodyText.contains("{"))
        #expect(AlertKind.stuckReporter.title == "Stuck crash reporter")
        #expect(WarningReason.current(holding: [.stuckReporter], hot: false).isEmpty)
    }

    @Test func whySlowSaysTheSameAndItsButtonQuitsByName() {
        let s = StuckFinding(key: "stuck:1:2", process: JobKey(pid: 1, started: nil), name: "CrashReportClient",
                             percent: 97, since: Date().addingTimeInterval(-20 * 60))
        #expect(SlowCause.stuckReporter(s).text.hasPrefix("CrashReportClient is stuck: It has used 97% of a processor core for 20 min"))
        #expect(SlowAction.quitStuck(s).title == "Quit CrashReportClient")
    }

    /// Windows' Overview card (T145): red memory still comes first, then the stuck reporter, then the strip's other
    /// reasons; nothing to name, no card.
    @Test func windowsCardNamesTheStuckReporterAfterRedMemory() {
        let s = StuckFinding(key: "stuck:1:2", process: JobKey(pid: 1, started: nil), name: "CrashReportClient",
                             percent: 97, since: Date())
        #expect(WinSlowCause.pick(warnings: [.pressure, .disk], stuck: s) == .warning(.pressure))
        #expect(WinSlowCause.pick(warnings: [.disk], stuck: s) == .stuck(s))
        #expect(WinSlowCause.pick(warnings: [.disk], stuck: nil) == .warning(.disk))
        #expect(WinSlowCause.pick(warnings: [], stuck: nil) == nil)
    }
}
