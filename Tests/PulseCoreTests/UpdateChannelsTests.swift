import Foundation
import Testing
@testable import PulseCore

/// T79: App Store, Homebrew and macOS-support facts — read offline, an unread fact never judged up to date.
@Suite struct UpdateChannelsTests {
    @Test func appStoreCountComesFromTheDaemonsBadge() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let three = UpdateChannels.appStore(["BadgeCount": NSNumber(value: 3), "LastUpdatesCheck": day])
        #expect(three == .init(waiting: 3, checked: day))
        #expect(UpdateChannels.status(three, now: day + 400 * 86_400) == .attention)
        // T206: "none waits" is only as good as the last look: with the automatic check off it stayed green for months.
        let none = UpdateChannels.appStore(["BadgeCount": NSNumber(value: 0), "LastUpdatesCheck": day])
        #expect(UpdateChannels.status(none, now: day + 30 * 86_400) == .good && UpdateChannels.status(none, now: day + 31 * 86_400) == .unknown)
        let never = UpdateChannels.appStore(["BadgeCount": NSNumber(value: 0)])
        #expect(never == .init(waiting: 0, checked: nil) && UpdateChannels.status(never, now: day) == .unknown)
        // No count is unknown, never "nothing waiting".
        #expect(UpdateChannels.appStore(["LastUpdatesCheck": day]) == nil)
        #expect(UpdateChannels.appStore(["BadgeCount": NSNumber(value: -1)]) == nil)
        #expect(UpdateChannels.status(UpdateChannels.AppStore?.none) == .unknown)
    }

    /// The shape `brew outdated --json=v2` printed on this Mac (brew 7.0.15, 2026-11-27), cut to two entries.
    @Test func brewOutdatedNamesFormulaeThenCasks() {
        let json = #"{"formulae":[{"name":"bitcoin","installed_versions":["31.1_1"],"current_version":"32.1"}],"casks":[{"name":"dockdoor"}]}"#
        #expect(UpdateChannels.outdated(brewJSON: Data(json.utf8)) == ["bitcoin", "dockdoor"])
        #expect(UpdateChannels.outdated(brewJSON: Data(#"{"formulae":[],"casks":[]}"#.utf8)) == [])
        #expect(UpdateChannels.outdated(brewJSON: Data("Error: no list".utf8)) == nil)
        #expect(UpdateChannels.outdated(brewJSON: Data(#"{"formulae":[]}"#.utf8)) == nil)
    }

    /// Update apps (owner, 2026-12-05): the entries as `brew outdated --json=v2` printed them on this Mac that day — a
    /// formula, a pinned formula and a cask. The newest installed version is the one shown.
    @Test func brewPackagesKeepKindVersionsAndPin() {
        let json = #"""
        {"formulae":[{"name":"bitcoin","installed_versions":["31.0","31.1_1"],"current_version":"32.1","pinned":false,"pinned_version":null},
                     {"name":"capnp","installed_versions":["1.5.0"],"current_version":"1.5.0_1","pinned":true,"pinned_version":"1.5.0"}],
         "casks":[{"name":"dockdoor","installed_versions":["1.41.0"],"current_version":"1.42.5"}]}
        """#
        let list = UpdateChannels.packages(brewJSON: Data(json.utf8))
        #expect(list == [
            .init(name: "bitcoin", cask: false, installed: "31.1_1", current: "32.1"),
            .init(name: "capnp", cask: false, installed: "1.5.0", current: "1.5.0_1", pinned: true),
            .init(name: "dockdoor", cask: true, installed: "1.41.0", current: "1.42.5"),
        ])
        #expect(UpdateChannels.packages(brewJSON: Data("Error: no list".utf8)) == nil)
    }

    /// T91: a cask is an app only when it installs one. Shapes as `brew info --cask --json=v2` printed them on this Mac
    /// (2026-12-05, cut): `diversion` puts a `dv` binary in brew's bin, `dockdoor` an app; a cask the answer leaves out
    /// stays unknown, never "App".
    @Test func aCaskIsAnAppOnlyWhenItInstallsOne() throws {
        let json = #"""
        {"formulae":[],"casks":[
          {"token":"diversion","artifacts":[{"uninstall":[{"launchctl":"diversion.dv.agent"}]},
                                            {"binary":["darwin-arm64",{"target":"dv"}],"target":"/opt/homebrew/bin/dv"}]},
          {"token":"dockdoor","artifacts":[{"app":["DockDoor.app"],"target":"/Applications/DockDoor.app"},{"zap":[]}]},
          {"token":"old-shape","artifacts":[{"app":["Old.app"]}]}]}
        """#
        let apps = try #require(UpdateChannels.caskPlaces(infoJSON: Data(json.utf8)))
        #expect(apps == ["diversion": .init(apps: []), "dockdoor": .init(apps: ["/Applications/DockDoor.app"]), "old-shape": .init(apps: ["/Applications/Old.app"])])
        let list = UpdateChannels.withApps([
            .init(name: "bitcoin", cask: false, installed: "1", current: "2"),
            .init(name: "diversion", cask: true, installed: "1", current: "2"),
            .init(name: "dockdoor", cask: true, installed: "1", current: "2"),
            .init(name: "gone", cask: true, installed: "1", current: "2"),
        ], apps)
        #expect(list.map(\.kind) == [.tool, .tool, .app, .unknown])
        // brew did not answer: every cask is unknown, the formula still a tool.
        #expect(UpdateChannels.withApps(list, nil).map(\.kind) == [.tool, .unknown, .unknown, .unknown])
        #expect(UpdateChannels.caskPlaces(infoJSON: Data("Error: no such cask".utf8)) == nil)
    }

    /// T206: Homebrew writes an app it renames as a name and a target, and a suite as a folder; read as a list of names they were no
    /// app, and brew replaced one that was open. A package's place it does not say at all. Shapes from Homebrew's own list (2026-12-22).
    @Test func anAppBrewRenamesOrPutsInAFolderIsSeenAndAPackageIsNotGuessed() throws {
        let json = #"""
        {"formulae":[],"casks":[
          {"token":"telegram-desktop","artifacts":[{"app":["Telegram.app",{"target":"Telegram Desktop.app"}],"target":"/Applications/Telegram Desktop.app"}]},
          {"token":"art-suite","artifacts":[{"suite":["Art Suite"],"target":"/Applications/Art Suite"}]},
          {"token":"vpn","artifacts":[{"uninstall":[{"quit":"x"}]},{"pkg":["Vpn.pkg"]}]},
          {"token":"setup","artifacts":[{"installer":[{"manual":"Setup.app"}]}]},
          {"token":"jameica","artifacts":[{"artifact":["jameica.app",{"target":"/Applications/jameica.app"}],"target":"/Applications/jameica.app"}]},
          {"token":"words","artifacts":[{"artifact":["words.txt",{"target":"/opt/homebrew/etc/words.txt"}],"target":"/opt/homebrew/etc/words.txt"}]},
          {"token":"both","artifacts":[{"app":["Both.app"],"target":"/Applications/Both.app"},{"pkg":["Driver.pkg"]}]}]}
        """#
        let places = try #require(UpdateChannels.caskPlaces(infoJSON: Data(json.utf8)))
        #expect(places == ["telegram-desktop": .init(apps: ["/Applications/Telegram Desktop.app"]), "art-suite": .init(apps: ["/Applications/Art Suite"]),
                           "vpn": .init(apps: [], hasInstaller: true), "setup": .init(apps: [], hasInstaller: true),
                           "jameica": .init(apps: ["/Applications/jameica.app"]), "words": .init(apps: []),
                           "both": .init(apps: ["/Applications/Both.app"], hasInstaller: true)])
        let list = UpdateChannels.withApps(["telegram-desktop", "vpn", "both"].map { .init(name: $0, cask: true, installed: "1", current: "2") }, places)
        #expect(list.map(\.kind) == [.app, .unknown, .app], "nobody said what a package alone is")
        #expect(UpdateChannels.holds(["/Applications/Art Suite"], "/Applications/Art Suite/Paint.app") && UpdateChannels.holds(["/Applications/A.app"], "/Applications/A.app"))
        #expect(!UpdateChannels.holds(["/Applications/A.app"], "/Applications/A.app 2") && !UpdateChannels.holds([], "/Applications/A.app"))
    }

    /// T242: asked by its windows alone, a Blender that rendered from the command line was replaced under its render, and `claude` under the chats that ran it.
    @Test func whatRunsFromAPackageIsSeenWithoutAWindow() {
        let brew = "/opt/homebrew", blender = "/Applications/Blender.app/Contents/MacOS/Blender", claude = brew + "/Caskroom/claude-code/2.1.0/claude", node = brew + "/Cellar/node/24.1.0/bin/node"
        let paths = [blender, claude, node, brew + "/Cellar/node@22/22.1.0/bin/node", "/Applications/Blender.app 2/x", "/bin/zsh"]
        func running(_ name: String, cask: Bool, _ apps: [String]? = nil) -> Set<String> {
            UpdateChannels.running(.init(name: name, cask: cask, installed: "1", current: "2"), place: apps.map { .init(apps: $0) }, prefix: brew, paths: paths)
        }
        #expect(running("blender", cask: true, ["/Applications/Blender.app"]) == [blender])
        #expect(running("claude-code", cask: true, []) == [claude] && running("node", cask: false) == [node])
        #expect(running("maker/tap/node", cask: false) == [node], "a tap's package is unpacked under its own name")
        #expect(running("git", cask: false).isEmpty && running("node", cask: true, []).isEmpty)
    }

    /// T242: Homebrew clears the old files of what it updates, of what comes along and once a month of all: an update of OpenSSL took them from a Python that ran.
    @Test func theFormulaeSomethingRunsFromAreNamed() {
        let paths = ["/opt/homebrew/Cellar/python@3.13/3.13.1/bin/python3.13", "/opt/homebrew/Cellar/python@3.13/3.13.1/Python", "/opt/homebrew/Cellar/uv/0.9/bin/uv", "/opt/homebrew/Caskroom/x/1/x", "/usr/local/Cellar/git/2/git"]
        #expect(UpdateChannels.formulaeInUse(prefix: "/opt/homebrew", paths: paths) == ["python@3.13", "uv"] && UpdateChannels.formulaeInUse(prefix: "/opt/homebrew", paths: ["/bin/zsh"]).isEmpty)
    }

    /// The rows of My jobs an update would pull the ground from under: what runs from the program, and what his quit of it would end.
    @Test func theJobsInAProgramHoldItsUpdate() {
        func p(_ pid: Int32, _ ppid: Int32, _ path: String) -> ProcessRow { ProcessRow(pid: pid, path: path, uid: 501, footprint: 1, ppid: ppid) }
        func job(_ kind: WorkItem.Kind, _ name: String, _ detail: String = "", pid: Int32, tree: [Int32] = [], pipeline: [Int32] = []) -> WorkItem {
            WorkItem(kind: kind, name: name, detail: detail, cpuPercent: nil, bytes: 0, started: nil, pid: pid, treePIDs: tree, pipeline: pipeline)
        }
        let rows = [p(10, 1, "/Applications/Blender.app/Contents/MacOS/Blender"), p(20, 1, "/bin/bash"), p(21, 20, "/Applications/Blender.app/Contents/MacOS/Blender"),
                    p(30, 1, "/Applications/Ghostty.app/Contents/MacOS/ghostty"), p(31, 30, "/bin/zsh"), p(32, 31, "/x/claude"), p(40, 1, "/bin/zsh"), p(41, 40, "/x/tail"),
                    p(60, 1, "/bin/bash"), p(61, 60, "/Applications/Night.app/Contents/MacOS/Blender"), p(62, 60, "/opt/homebrew/Caskroom/x/1/tool")]
        let work = [job(.render, "shot_1", pid: 10), job(.render, "film", pid: 20, tree: [20, 21]), job(.claudeSession, "Claude Code", "Noodlewhy", pid: 32), job(.command, "make", pid: 40, pipeline: [41])]
        // render-run's own renders are no rows of the work: his night render was replaced under it. One that is a gate job stands in both.
        let renders = [("night", 60), ("shot_1", 10)].map { RenderRun(state: RenderState(text: "name=\($0.0)\npid=\($0.1)\nstart=1000\n")!, framesDone: nil) }
        func use(_ app: String, _ running: Set<Int32>) -> PackageUse { PackageUse(by: rows.filter { running.contains($0.pid) }, place: .init(apps: [app]), work: work, renders: renders, rows: rows) }
        let blender = use("/Applications/Blender.app", [10, 21])
        #expect(blender.jobs == ["shot_1", "film"] && !blender.holdsSession && !blender.isEmpty, "itself, and in its tree")
        let ghostty = use("/Applications/Ghostty.app", [30])
        #expect(ghostty.jobs.isEmpty && ghostty.holdsSession && !ghostty.isEmpty, "the terminal the chat was typed into")
        #expect(use("/Applications/Tail.app", [41]).jobs == ["make"], "a command of its pipeline")
        #expect(use("/Applications/Slack.app", [50]).isEmpty, "an app's own helper is no job")
        #expect(use("/Applications/Night.app", []).jobs == ["night"] && use("/Applications/None.app", [62]).jobs == ["night"], "by the app it renders in, and by the tool it runs")
    }

    /// T206: Homebrew's row for Steinra said "Quit it first", and its Quit took the page away. It updates itself.
    @Test func steinraIsNotUpdatedByItsOwnPage() {
        func app(_ name: String, _ apps: [String]?) -> UpdateChannels.Package { .init(name: name, cask: true, installed: "1", current: "2", apps: apps) }
        let list = [app("steinra", ["/Applications/Steinra.app"]), app("dockdoor", ["/Applications/DockDoor.app"]), app("vpn", nil)]
        #expect(UpdateChannels.withoutOwn(list, own: "/Applications/Steinra.app").map(\.name) == ["dockdoor", "vpn"])
        #expect(UpdateChannels.withoutOwn(list, own: "/Users/x/Steinra.app").count == 3, "another copy, not the one that asks")
    }

    /// A name both kinds share (this Mac has `diversion` as a formula and `diversion-app` as a cask; brew allows the same
    /// name for both) must update the kind its row shows.
    @Test func anUpdateNamesItsKind() {
        let tool = UpdateChannels.Package(name: "diversion", cask: false, installed: "1", current: "2")
        let app = UpdateChannels.Package(name: "diversion", cask: true, installed: "1", current: "2")
        #expect(UpdateChannels.upgradeArguments(tool) == ["upgrade", "--formula", "diversion"])
        #expect(UpdateChannels.upgradeArguments(app) == ["upgrade", "--cask", "diversion"])
        #expect(UpdateChannels.upgradeCommand(app) == "brew upgrade --cask diversion")
        #expect(tool.id != app.id)
    }

    /// sudo with no terminal is the owner's password being asked: he runs the command in Terminal. Any other failure
    /// is brew's own code, and no answer is never read as updated.
    @Test func anUpdatesEndIsReadFromItsCodeAndSudo() {
        #expect(UpdateChannels.upgradeOutcome(exitCode: 0, stderr: "") == .updated)
        #expect(UpdateChannels.upgradeOutcome(exitCode: 1, stderr: "sudo: a terminal is required to read the password") == .needsPassword)
        #expect(UpdateChannels.upgradeOutcome(exitCode: 1, stderr: "Error: Download failed") == .failed(1))
        #expect(UpdateChannels.upgradeOutcome(exitCode: nil, stderr: "") == .noAnswer)
    }

    @Test func homebrewStatusNeverCallsAnUnreadListUpToDate() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.outdated([], listed: day), now: day + 86_400) == .good)
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.outdated([], listed: day), now: day + 60 * 86_400) == .unknown, "against a list of two months ago")
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.outdated([], listed: nil), now: day) == .unknown)
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.outdated(["git"], listed: nil), now: day) == .attention)
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.listMissing) == .unknown)
        #expect(UpdateChannels.status(UpdateChannels.Homebrew?.none) == .unknown)
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.notInstalled) == .info)
    }

    /// brew asks the network when its package list is missing, so the list must be on disk first. Names as found in
    /// brew 7's cache on this Mac and in older brews.
    @Test func packageListIsFoundByItsEndingInAnyBrew() {
        #expect(UpdateChannels.hasPackageList(["internal/packages.arm64_tahoe.jws.json", "internal/executables.txt"]))
        #expect(UpdateChannels.hasPackageList(["formula.jws.json", "cask.jws.json"]))
        #expect(!UpdateChannels.hasPackageList(["formula/kotlin.json", "cask_names.txt"]))
        #expect(!UpdateChannels.hasPackageList([]))
    }

    @Test func supportCountsMajorsBehindTheNewestKnown() {
        // This Mac on 2026-11-27: macOS 26, offered 27.
        let now = UpdateChannels.support(running: 26, offered: [27], newestKnown: 27)
        #expect(now.behind == 1)
        #expect(UpdateChannels.status(now) == .good)
        #expect(UpdateChannels.status(UpdateChannels.support(running: 25, offered: [], newestKnown: 27)) == .good)
        // T206: Apple went from 15 to 26. Counted by the numbers, every Mac on 15 read that its security fixes had ended.
        let fifteen = UpdateChannels.support(running: 15, offered: [], newestKnown: 27)
        #expect(fifteen.behind == 2 && UpdateChannels.status(fifteen) == .good)
        #expect(UpdateChannels.support(running: 15, offered: [], newestKnown: 26).behind == 1 && UpdateChannels.support(running: 14, offered: [15], newestKnown: 15).behind == 1)
        let old = UpdateChannels.support(running: 14, offered: [], newestKnown: 27)
        #expect(old.behind == 3)
        #expect(UpdateChannels.status(old) == .attention)
        // A newer major macOS offers wins over the built-in floor; the floor holds when nothing is offered.
        #expect(UpdateChannels.support(running: 27, offered: [30], newestKnown: 27).newest == 30)
        #expect(UpdateChannels.status(UpdateChannels.support(running: 27, offered: [30], newestKnown: 27)) == .attention)
        // A macOS newer than Steinra knows is the newest, never "behind".
        #expect(UpdateChannels.support(running: 29, offered: [], newestKnown: 27).behind == 0)
    }

    @Test func updateReadKeepsTheMajorOfEachOfferedUpgrade() {
        let plist = try! PropertyListSerialization.data(fromPropertyList: ["RecommendedUpdates": [
            ["Display Name": "macOS Tahoe 26.7.3", "Display Version": "26.7.3", "MobileSoftwareUpdate": true],
            ["Display Name": "macOS 27.2.1", "Display Version": "27.2.1", "MobileSoftwareUpdate": true],
        ]], format: .binary, options: 0)
        let u = HealthCheck.updates(softwareUpdatePlist: plist, running: OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 2))
        #expect(u?.upgrades == ["macOS 27.2.1"])
        #expect(u?.upgradeMajors == [27])
        #expect(u?.waiting == ["macOS Tahoe 26.7.3"])
    }
}
