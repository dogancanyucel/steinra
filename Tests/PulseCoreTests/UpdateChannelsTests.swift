import Foundation
import Testing
@testable import PulseCore

/// T79: App Store, Homebrew and macOS-support facts — read offline, an unread fact never judged up to date.
@Suite struct UpdateChannelsTests {
    @Test func appStoreCountComesFromTheDaemonsBadge() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let three = UpdateChannels.appStore(["BadgeCount": NSNumber(value: 3), "LastUpdatesCheck": day])
        #expect(three == .init(waiting: 3, checked: day))
        #expect(UpdateChannels.status(three) == .attention)
        let none = UpdateChannels.appStore(["BadgeCount": NSNumber(value: 0)])
        #expect(none == .init(waiting: 0, checked: nil))
        #expect(UpdateChannels.status(none) == .good)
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
        let apps = try #require(UpdateChannels.caskApps(infoJSON: Data(json.utf8)))
        #expect(apps == ["diversion": [], "dockdoor": ["/Applications/DockDoor.app"], "old-shape": ["/Applications/Old.app"]])
        let list = UpdateChannels.withApps([
            .init(name: "bitcoin", cask: false, installed: "1", current: "2"),
            .init(name: "diversion", cask: true, installed: "1", current: "2"),
            .init(name: "dockdoor", cask: true, installed: "1", current: "2"),
            .init(name: "gone", cask: true, installed: "1", current: "2"),
        ], apps)
        #expect(list.map(\.kind) == [.tool, .tool, .app, .unknown])
        // brew did not answer: every cask is unknown, the formula still a tool.
        #expect(UpdateChannels.withApps(list, nil).map(\.kind) == [.tool, .unknown, .unknown, .unknown])
        #expect(UpdateChannels.caskApps(infoJSON: Data("Error: no such cask".utf8)) == nil)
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
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.outdated([])) == .good)
        #expect(UpdateChannels.status(UpdateChannels.Homebrew.outdated(["git"])) == .attention)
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
        let old = UpdateChannels.support(running: 24, offered: [], newestKnown: 27)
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
