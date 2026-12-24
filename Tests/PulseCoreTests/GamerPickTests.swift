import Foundation
import Testing
@testable import PulseCore

/// T101 (owner, 2026-12-06): gamer mode lists the apps and the background items he may quit; nothing starts ticked.
@Suite struct GamerPickTests {
    static func entry(_ id: String, _ kind: RunningEntry.Kind, mb: UInt64, quits: Bool = true) -> RunningEntry {
        RunningEntry(name: .plain(id), bytes: mb << 20, processCount: 1, kind: kind,
                     quit: quits ? Candidate(name: id, appPath: "/Applications/\(id).app", bundleID: id, bytes: mb << 20,
                                             isFrontmost: false) : nil,
                     note: nil, id: id)
    }

    @Test func appsAndBackgroundAreSplitAndOnlyQuittableLinesShow() {
        let entries = [Self.entry("Game", .app, mb: 4000), Self.entry("WindowServer", .macOS, mb: 900, quits: false),
                       Self.entry("Chrome", .app, mb: 800), Self.entry("Dropbox", .backgroundApp, mb: 300),
                       Self.entry("mediaanalysisd", .service, mb: 200), Self.entry("python3", .tool, mb: 150),
                       Self.entry("Steinra", .app, mb: 50, quits: false)]
        let lists = GamerPick.lists(entries)
        #expect(lists.apps.map(\.id) == ["Game", "Chrome"])
        #expect(lists.background.map(\.id) == ["Dropbox", "mediaanalysisd"], "a job's command is My jobs', not a quit")
        #expect(GamerPick.chosen(lists, ticked: []).isEmpty, "nothing starts ticked — the game is never quit for him")
    }

    @Test func eachListKeepsItsBiggestEightAndOnlyTickedLinesStillRunningAreQuit() {
        let many = (0..<12).map { Self.entry("app\($0)", .app, mb: UInt64(1000 - $0)) }
        let lists = GamerPick.lists(many)
        #expect(lists.apps.count == GamerPick.shown && lists.apps.first?.id == "app0")
        #expect(GamerPick.chosen(lists, ticked: ["app1", "gone"]).map(\.id) == ["app1"])
    }

    /// T282 (the laptop's T277): his saved choice is offered from every app that runs, and the ones past the eighth place had no line: seen and unticked nowhere, offered each time.
    @Test func whatHeTickedHasALineWhateverItsSize() {
        let apps = (0..<12).map { Self.entry("app\($0)", .app, mb: UInt64(1000 - $0)) }, tray = (0..<10).map { Self.entry("tray\($0)", .backgroundApp, mb: UInt64(100 - $0)) }
        var choice = GamerPick.Choice(GamerPick.Saved(ids: ["app1", "app10", "tray9", "gone"], pauseJobs: false))
        func lists(_ hosts: Set<String> = []) -> GamerPick.Lists { GamerPick.lists(apps + tray, hosts: hosts, named: choice.named) }
        #expect(lists().apps.map(\.id) == (0..<8).map { "app\($0)" } + ["app10"], "after the biggest eight, among which app1 has its line already")
        #expect(lists().background.map(\.id) == (0..<8).map { "tray\($0)" } + ["tray9"])
        #expect(GamerPick.chosen(lists(), ticked: choice.ticked) == GamerPick.offer(choice.saved, entries: apps + tray), "Quit ticked asks what the offer did")
        #expect(!lists(["app10"]).apps.contains { $0.id == "app10" }, "a job's app is not offered, ticked or not")
        // It stays when its tick goes: it would vanish under the pointer, and a slip could not be put right.
        choice.toggle("app10")
        #expect(!choice.ticked.contains("app10") && lists().apps.last?.id == "app10")
        #expect(GamerPick.Choice(choice.saved).named == ["app1", "tray9", "gone"], "the next time it has none")
    }

    /// T282: Quit ticked first, Save choice then: the next game offered nothing.
    @Test func whatGamerModeQuitIsStillOfHisChoice() {
        var choice = GamerPick.Choice(GamerPick.Saved(ids: ["mail"], pauseJobs: true))
        choice.toggle("chat")
        choice.quit(["chat", "mail"])
        #expect(choice.ticked.isEmpty && choice.saved == GamerPick.Saved(ids: ["chat", "mail"], pauseJobs: true))
        // It asks him to save and stands there still, or he has opened it again: his tick and untick take it out, as they do any line.
        choice.toggle("chat")
        #expect(choice.ticked == ["chat"] && choice.saved.ids == ["chat", "mail"])
        choice.toggle("chat")
        #expect(choice.ticked.isEmpty && choice.saved.ids == ["mail"])
        choice.pauseJobs = false
        #expect(choice.saved == GamerPick.Saved(ids: ["mail"], pauseJobs: false))
    }

    /// T282: Tick all dropped a saved app that does not run now, and Untick all left it ticked where he could not see it.
    @Test func tickAllKeepsWhatHasNoLineAndUntickAllLeavesNothing() {
        var choice = GamerPick.Choice(ticked: ["mail", "gone"])
        #expect(!choice.areTicked(["mail", "chat"]) && !choice.areTicked([]))
        choice.quit(["mail"])
        choice.tickAll(["mail", "chat"])
        #expect(choice.ticked == ["mail", "chat", "gone"] && choice.named == choice.ticked && choice.areTicked(["mail", "chat"]))
        choice.tickAll(["mail", "chat"])
        #expect(choice.saved.isEmpty, "what it had quit goes too")
        choice.toggle("gone")
        choice.tickAll([])
        #expect(choice.ticked == ["gone"], "no line, nothing to untick")
    }

    /// The saved choice: offered from the whole list (past the shown eight), only what runs now and can be quit; a pid
    /// is never what is saved, and the choice survives its file.
    @Test func aSavedChoiceOffersOnlyWhatRunsNowAndCanBeQuit() throws {
        let many = (0..<12).map { Self.entry("app\($0)", .app, mb: UInt64(1000 - $0)) }
            + [Self.entry("WindowServer", .macOS, mb: 900, quits: false), Self.entry("Dropbox", .backgroundApp, mb: 300),
               Self.entry("Steinra", .app, mb: 50, quits: false)]
        // Steinra is an app with no Quit (`RunningList.neverQuit`): saved, it is still never offered.
        let saved = GamerPick.Saved(ids: ["app11", "Dropbox", "WindowServer", "Steinra", "gone"], pauseJobs: true)
        #expect(GamerPick.offer(saved, entries: many).map(\.id) == ["app11", "Dropbox"])
        #expect(GamerPick.offer(.none, entries: many).isEmpty && GamerPick.Saved.none.isEmpty)
        #expect(!GamerPick.Saved(ids: [], pauseJobs: true).isEmpty, "the pause tick alone is a choice")
        let back = try JSONDecoder().decode(GamerPick.Saved.self, from: JSONEncoder().encode(saved))
        #expect(back == saved)
    }
}
