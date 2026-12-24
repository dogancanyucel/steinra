import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// Open at login (T14).
@Suite struct LoginItemsTests {
    let slack = RunningApp(bundleID: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app", name: "Slack")
    let other = RunningApp(bundleID: "com.example.other", path: "/Applications/Other.app", name: "Other")

    @Test func aLoginItemIsMatchedToItsRunningAppByPath() {
        let item = LoginItems.Item(name: "Slack", path: "/Applications/Slack.app")
        #expect(LoginItems.apps(for: item, among: [other, slack]) == [slack])
        #expect(LoginItems.apps(for: LoginItems.Item(name: "Gone", path: "/Applications/Gone.app"), among: [slack]).isEmpty)
    }

    /// An old refusal stayed on screen after the owner allowed Automation and a refresh read the list.
    @Test func aGoodReadClearsTheOldReadError() {
        var page = LoginItems.Page()
        page.read(.failure(.automationNotAllowed))
        #expect(page.items == nil && page.readError != nil)
        page.read(.success([]))
        #expect(page.items == [] && page.readError == nil)
    }

    /// Removing a running app's entry took its row — and its Quit now — away at the next read.
    @Test func removingARunningAppsEntryOffersAQuit() {
        var page = LoginItems.Page()
        let item = LoginItems.Item(name: "Slack", path: "/Applications/Slack.app")
        page.removed(item, error: nil, running: [other, slack])
        #expect(page.news == .removed("Slack"))
        #expect(page.quits.apps == [slack])
    }

    /// Refresh pressed while an action's own read ran: the older read finished last and put back the older list, and its
    /// end cleared the spinner while the newer read was still out (T39 section 9).
    @Test func onlyTheNewestReadLands() {
        var page = LoginItems.Page()
        let older = page.startRead()
        let newer = page.startRead()
        let now = [LoginItems.Item(name: "Slack", path: "/Applications/Slack.app")]
        let olderLanded = page.finishRead(older, items: .success([]), helpers: [], running: [])
        #expect(!olderLanded)
        #expect(page.items == nil && page.loading)
        let newerLanded = page.finishRead(newer, items: .success(now), helpers: [], running: [])
        #expect(newerLanded)
        #expect(page.items == now && !page.loading)
    }

    /// The helpers list keeps third-party jobs set to start at login, never Apple's or ones that only run on demand.
    @Test func aReadKeepsOnlyThirdPartyHelpersThatStartAtLogin() {
        func entry(_ label: String, _ plist: [String: Any], _ domain: LaunchDomain = .userAgent) -> BackgroundProbe.Entry {
            BackgroundProbe.Entry(item: LaunchItem(plist: ["Label": label].merging(plist) { a, _ in a },
                                                   path: "/L/\(label).plist", domain: domain),
                                  state: .unknown, disabled: false)
        }
        var page = LoginItems.Page()
        let t = page.startRead()
        page.finishRead(t, items: .success([]), helpers: [entry("com.x.helper", ["RunAtLoad": true]),
                                                          entry("com.x.ondemand", [:]),
                                                          entry("com.apple.thing", ["RunAtLoad": true], .appleAgent)], running: [])
        #expect(page.helpers.map(\.item.label) == ["com.x.helper"])
    }

    /// "Helpers that start at login: 3" sat over three rows, one of them "won't start", below a tile saying 2.
    @Test func theHelperCountsLeaveKeptOffOnesOutAndSayUnknownAsUnknown() {
        func entry(_ label: String, disabled: Bool?) -> BackgroundProbe.Entry {
            BackgroundProbe.Entry(item: LaunchItem(plist: ["Label": label, "RunAtLoad": true], path: "/L/\(label).plist",
                                                   domain: .userAgent), state: .unknown, disabled: disabled)
        }
        var page = LoginItems.Page()
        page.finishRead(page.startRead(), items: .success([]),
                        helpers: [entry("a", disabled: false), entry("b", disabled: false), entry("c", disabled: true)], running: [])
        #expect(page.helpers.count == 3 && page.helpersStarting == 2 && page.helpersKeptOff == 1)
        page.finishRead(page.startRead(), items: .success([]),
                        helpers: [entry("a", disabled: false), entry("c", disabled: nil)], running: [])
        #expect(page.helpersStarting == nil && page.helpersKeptOff == nil)
    }

    /// T206: OneDrive's three jobs offered Enable long after the app had been deleted, and nothing said that they start nothing.
    @Test func aProgramThatIsNoLongerThereIsSaidOnlyWhenTheDiskSaysSo() throws {
        let folder = FileManager.default.temporaryDirectory.path + "/pulse-gone-\(UUID().uuidString)", fm = FileManager.default
        defer { try? fm.removeItem(atPath: folder) }
        try fm.createDirectory(atPath: folder + "/shut", withIntermediateDirectories: true)
        #expect(fm.createFile(atPath: folder + "/there", contents: Data()) && fm.createFile(atPath: folder + "/shut/in", contents: Data()))
        try fm.createSymbolicLink(atPath: folder + "/link", withDestinationPath: folder + "/nothing")
        #expect(BackgroundProbe.isGone(folder + "/OneDrive.app/Contents/MacOS/OneDrive") && BackgroundProbe.isGone(folder + "/link") && BackgroundProbe.isGone(folder + "/there/x"))
        #expect(!BackgroundProbe.isGone(folder + "/there"))
        #expect(!BackgroundProbe.isGone(nil) && !BackgroundProbe.isGone("sh") && !BackgroundProbe.isGone("/Volumes/NotThere-\(UUID().uuidString)/x"), "nothing the disk can say")
        // An app he moved to a disk that is not connected now, by the link it left.
        try fm.createSymbolicLink(atPath: folder + "/Big.app", withDestinationPath: "/Volumes/NotThere-\(UUID().uuidString)/Big.app")
        try fm.createSymbolicLink(atPath: folder + "/Again.app", withDestinationPath: "Big.app")
        #expect(!BackgroundProbe.isGone(folder + "/Big.app/Contents/MacOS/Big") && !BackgroundProbe.isGone(folder + "/Again.app/Contents/MacOS/Big"))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: folder + "/shut")
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder + "/shut") }
        #expect(!BackgroundProbe.isGone(folder + "/shut/none"), "a folder Steinra may not look into")
    }

    @Test func aHelperWhoseProgramIsGoneStartsNothing() {
        func entry(_ label: String, gone: Bool) -> BackgroundProbe.Entry {
            BackgroundProbe.Entry(item: LaunchItem(plist: ["Label": label, "RunAtLoad": true], path: "/L/\(label).plist", domain: .userAgent),
                                  state: .unknown, disabled: false, programGone: gone)
        }
        #expect(BackgroundProbe.startingCount([entry("a", gone: false), entry("b", gone: true)]) == 1)
    }

    /// Open at login read "missing value" under GeminiAppLauncher, whose app macOS cannot find (seen 2026-12-19).
    @Test func anEntryWhoseAppIsGoneHasNoPathAndMatchesNoRunningApp() {
        let items = LoginItems.parse("GeminiAppLauncher\tmissing value\nzoom.us\t/Applications/zoom.us.app\n")
        #expect(items.map(\.path) == ["", "/Applications/zoom.us.app"])
        #expect(LoginItems.apps(for: items[0], among: [slack]).isEmpty)
        // And the row says that it starts nothing (T206).
        let marked = LoginItems.marked(LoginItems.parse("GeminiAppLauncher\tmissing value\nX\t/Applications/NotThere-\(UUID().uuidString).app\nFinder\t/System/Library/CoreServices/Finder.app\n"))
        #expect(marked.map(\.isGone) == [true, true, false] && LoginItems.startingCount(marked) == 1)
    }

    /// Two entries named "Slack" (a copy in ~/Applications): deleting by name took the first, maybe not the pressed row.
    /// Each script is compiled against System Events' dictionary, so a typo fails here, not on the owner's click.
    @Test func aSharedNameIsRemovedByPathAndAUniqueOneByName() throws {
        let mine = LoginItems.Item(name: "Slack", path: "/Users/x/Applications/Slack.app")
        let global = LoginItems.Item(name: "Slack", path: "/Applications/Slack.app")
        let zoom = LoginItems.Item(name: "zoom.us", path: "/Applications/zoom.us.app")
        let byPath = LoginItems.removeScript(mine, among: [global, mine, zoom])
        let byName = LoginItems.removeScript(zoom, among: [global, mine, zoom])
        #expect(byPath == "tell application \"System Events\" to delete (every login item whose path is \"/Users/x/Applications/Slack.app\")")
        #expect(byName == "tell application \"System Events\" to delete login item \"zoom.us\"")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("login-remove-\(getpid()).scpt").path
        defer { try? FileManager.default.removeItem(atPath: out) }
        // Listed beside a Slack whose app is gone: deleting by name took whichever came first.
        let gone = LoginItems.Item(name: "Slack", path: "")
        let byPlace = LoginItems.removeScript(gone, among: [global, gone, zoom])
        #expect(byPlace.contains("{missing value, \"\"} contains path of login item i"))
        #expect(byPlace.hasSuffix("error \"no such login item\""), "nothing removed is never reported as done")
        #expect(byPlace == LoginItems.removeScript(gone, among: [LoginItems.Item(name: "slack", path: "/Applications/slack.app"), gone]),
                "System Events reads Slack and slack as one name")
        #expect(LoginItems.removeScript(gone, among: [gone, zoom]) == "tell application \"System Events\" to delete login item \"Slack\"")
        for script in [byPath, byName, byPlace] {
            #expect(Subprocess.run("/usr/bin/osacompile", ["-o", out, "-e", script], timeout: 60).succeeded)
        }
    }

    @Test func aFailedRemovalSaysWhyAndOffersNothing() {
        var page = LoginItems.Page()
        let why = Refusal.exitedSilently(tool: "osascript", code: 1)
        page.removed(LoginItems.Item(name: "Slack", path: "/Applications/Slack.app"), error: why, running: [slack])
        #expect(page.news == .failed(why) && page.quits.apps.isEmpty)
    }
}
