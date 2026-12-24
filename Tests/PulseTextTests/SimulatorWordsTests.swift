import Foundation
import Testing
@testable import PulseCore
#if canImport(PulseProbes)
import PulseProbes
#endif
@testable import PulseText

/// T272: what Free up memory says under a simulator's name, and what a yes to closing one does.
@Suite struct SimulatorWordsTests {
    init() { English.use() }

    @Test func itsLineSaysWhatGoesOnInIt() {
        func said(_ use: OpenSimulator.Use) -> String { RunningEntry.Note.simulator(use).text }
        #expect(said(.atWork) == "A simulator — a test or an app is at work in it" && said(.empty) == "A simulator — no app is open in it")
        #expect(said(.open("Cairn", isIdle: true)) == "A simulator — Cairn is open in it" && said(.open("Cairn", isIdle: false)) == "A simulator — Cairn is open in it")
    }

    @Test func theQuestionSaysWhatStays() {
        let one = OpenSimulator(key: JobKey(pid: 1, started: nil), udid: "U", devices: "/s", device: "iPhone 18 Pro", system: "iOS 27.2").candidate
        #expect(one.title == "iPhone 18 Pro · iOS 27.2" && one.quitBody() == "What is open in it closes; its apps and their data stay. Xcode or the Simulator app opens it again.")
        #expect(one.quitBody(note: .simulator(.empty)) == one.quitBody())
        func app(_ pid: Int32?) -> Candidate { Candidate(name: "Slack", appPath: "/A/Slack.app", bundleID: "x", bytes: 1, isFrontmost: false, servicePID: pid) }
        #expect(app(nil).quitBody() == "A normal quit: the app may ask you to save. Nothing is forced." && app(7).quitBody() == "macOS starts it again when it is needed.")
        #expect(app(7).quitBody(note: .buildHelper) == "Kept running between builds — the next build starts it again")
        // Several at once, in gamer mode: an app asks him to save, the simulator beside it does not.
        #expect(Candidate.quitBody([app(nil)]) == app(nil).quitBody() && Candidate.quitBody([app(nil), one]) == app(nil).quitBody() + "\niPhone 18 Pro · iOS 27.2: " + one.quitBody())
    }

    /// T282: what his yes to several came to. An app that a job had begun in since he was asked was quit with it.
    @Test func theOneAJobHasBegunInIsNamedAndNotCounted() {
        func app(_ name: String) -> Candidate { Candidate(name: name, appPath: "/A/\(name).app", bundleID: name, bytes: 100 << 20, isFrontmost: false) }
        let stays = "Cursor · May be running one of your jobs — check My jobs first"
        #expect(app("Cursor").jobBegan == stays && QuitOffers.News.mayRunAJob("Cursor").text == stays && Candidate.quitNews([], stay: [app("Cursor")]) == stays, "nothing was asked to quit, and nothing says so")
        #expect(Candidate.quitNews([app("Slack"), app("Mail")], stay: [app("Cursor")]) == tf(.panelAskedToQuit, ["count": "2", "size": Format.bytes(200 << 20)]) + "\n" + stays)
        #expect(Candidate.quitNews([app("Slack")], stay: []) == tf(.panelAskedToQuit, ["count": "1", "size": Format.bytes(100 << 20)]))
    }

    #if canImport(PulseProbes)
    @Test func oneThatStaysOpenSaysWhy() {
        let one = OpenSimulator(key: JobKey(pid: 1, started: nil), udid: "U", devices: "/s", device: "iPhone 18 Pro").candidate
        #expect(SimulatorProbe.Answer.closed.refusal(of: one) == nil && SimulatorProbe.Answer.atWork.refusal(of: one) == "iPhone 18 Pro · A simulator — a test or an app is at work in it")
        #expect(SimulatorProbe.Answer.refused(.toolSaid("no")).refusal(of: one) == "iPhone 18 Pro · " + Refusal.toolSaid("no").text)
    }
    #endif
}
