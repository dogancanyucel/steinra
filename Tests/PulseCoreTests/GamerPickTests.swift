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
        #expect(GamerPick.chosen(lists, ticked: ["app1", "gone"]).map(\.bundleID) == ["app1"])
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
