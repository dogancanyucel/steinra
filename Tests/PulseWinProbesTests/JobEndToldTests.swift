import Foundation
import PulseCore
import Testing

/// T339, the Mac's T333 on Windows: the notification at a job's end. The rule and its words are the shared `JobMessage`'s; here is the app's half, read from its sources (it has no test module).
@Suite struct JobEndToldTests {
    static func body(_ file: String, _ head: String) throws -> Substring { try ProcessEndsTests.body(file, head) }

    /// By the runs the ledger gets: a job he stopped is none of them.
    @Test func theGateTellsOfWholeRunsAlone() throws {
        let look = try Self.body("GateKeeper.swift", "func lookAtGate(")
        #expect(look.contains("let ended = gateBook.look(look.state.running, now: now, done: gateFiles.done)\n") && look.contains("\n    tellJobEnds(ended)\n"))
        let tell = try Self.body("JobMessages.swift", "func tellJobEnds(")
        #expect(tell.contains("for run in jobMessage.wanted(ended) {") && tell.contains("page: .jobs, isSilent: true)"), "the sound is a choice of its own")
        #expect(try !Self.body("GateKeeper.swift", "func readPublishedGate(").contains("tellJobEnds"), "his Steinra tells, not a copy beside it")
    }

    @Test func hisChoiceIsKeptAndSettingsSaysWhereWindowsShowsNone() throws {
        let pick = try Self.body("JobMessages.swift", "func pickJobMessage("), card = try Self.body("JobMessages.swift", "func drawJobMessageCard(")
        #expect(pick.contains("Settings.write(JobMessage.key, choices[index].rawValue)") && pick.contains("readNotificationSetting()"))
        #expect(card.contains("guard jobMessage != .off, WinToast.showsOffCard(setting: reportNotifySetting) else { return bottom }"))
        #expect(try Self.body("SettingsPage.swift", "func drawSettings(").contains("drawJobMessageCard(p, x: pad, y: y, w: w, parts: &parts)"))
        // Asked as the page opens and as he comes back from Windows' Settings.
        #expect(try Self.body("MainWindow.swift", "func readOnArrival(").contains("if page == .settings { readNotificationSetting() }"))
        #expect(try MeasuringCopyTests.source("MainWindow.swift").contains("asksForNotifications(currentPage) { readNotificationSetting() }"))
        #expect(try MeasuringCopyTests.source("ReportPage.swift").contains("func asksForNotifications(_ page: RailPage) -> Bool { page == .report || page == .settings }\n"))
    }

    /// The Mac's `deliverReport`, `deliverUpdate` and `deliverJobEnd` have no sound; its alerts have one.
    @Test func whatIsSilentOnTheMacIsSilentHere() throws {
        #expect(try MeasuringCopyTests.source("ReportPage.swift").contains("page: .report, isSilent: true)"))
        #expect(try MeasuringCopyTests.source("SelfUpdate.swift").components(separatedBy: "page: .settings, isSilent: true)").count == 3)
        #expect(try !Self.body("Toasts.swift", "func raise(").contains("isSilent"))
    }
}
