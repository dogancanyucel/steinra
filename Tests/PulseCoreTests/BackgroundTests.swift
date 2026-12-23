import Foundation
import Testing
@testable import PulseCore

@Suite struct BackgroundTests {
    func item(_ label: String, _ domain: LaunchDomain, program: String? = "/opt/x/bin/agent") -> LaunchItem {
        LaunchItem(plist: ["Label": label, "Program": program as Any], path: "/L/\(label).plist", domain: domain)
    }

    @Test func plistParsingUsesProgramArgumentsAndFallsBackToTheFileName() {
        let a = LaunchItem(plist: ["Label": "com.google.keystone.agent",
                                   "ProgramArguments": ["/Users/x/Library/Google/GoogleSoftwareUpdate/agent", "-runMode"],
                                   "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false]],
                           path: "/Users/x/Library/LaunchAgents/com.google.keystone.agent.plist", domain: .userAgent)
        #expect(a.program == "/Users/x/Library/Google/GoogleSoftwareUpdate/agent")
        #expect(a.runAtLoad && a.keepAlive)
        // An empty plist (measured on this Mac: com.google.keystone.agent.plist printed "{}") is still listed.
        let b = LaunchItem(plist: [:], path: "/Library/LaunchAgents/com.empty.thing.plist", domain: .globalAgent)
        #expect(b.label == "com.empty.thing" && b.program == nil)
    }

    @Test func appleItemsCanBeStoppedAndDisabledButNeverRemoved() {
        let apple = item("com.apple.photoanalysisd", .appleAgent)
        #expect(BackgroundPolicy.actions(for: apple, disabled: false) == [.stop, .disable])
        #expect(BackgroundPolicy.actions(for: apple, disabled: true) == [.stop, .enable])
        #expect(BackgroundPolicy.needsSecondConfirmation(apple, .stop) && BackgroundPolicy.needsSecondConfirmation(apple, .disable))
        #expect(!BackgroundPolicy.needsSecondConfirmation(apple, .enable), "\"can break the feature until you Enable it again\" asked that of Enable itself (T206)")
        let third = item("com.microsoft.update.agent", .globalAgent)
        #expect(BackgroundPolicy.actions(for: third, disabled: false) == [.stop, .disable, .remove])
        #expect(!BackgroundPolicy.needsSecondConfirmation(third, .disable))
        #expect(BackgroundPolicy.needsSecondConfirmation(third, .remove))
    }

    @Test func untouchableItemsGetNoAction() {
        #expect(BackgroundPolicy.actions(for: item("com.apple.WindowServer", .appleDaemon), disabled: false).isEmpty)
        #expect(BackgroundPolicy.actions(for: item("com.apple.loginwindow", .appleAgent), disabled: false).isEmpty)
    }

    /// T206: seven names on the list were no job of macOS 26, whose own names for them had Stop and Disable: a disabled sound, name
    /// lookup or keybag service stays off over restarts. `LaunchdProbeTests` holds the list to the Mac's own names.
    @Test func theServicesTheMacNeedsGetNoActionUnderTheirNamesOfToday() {
        for label in ["com.apple.security.authtrampoline", "com.apple.security.agent", "com.apple.security.agent.login", "com.apple.secinitd", "com.apple.bluetoothd",
                      "com.apple.CoreAuthentication.daemon", "com.apple.CoreAuthentication.agent", "com.apple.LocalAuthentication.userauthd", "com.apple.coreservices.appleevents",
                      "com.apple.mDNSResponder.reloaded", "com.apple.audio.coreaudiod", "com.apple.metadata.mds", "com.apple.WindowManager.agent",
                      "com.apple.mobile.usermanagerd", "com.apple.trustd.agent", "com.apple.securityd.system", "com.apple.containermanagerd.system",
                      "com.apple.coreservices.launchservicesd", "com.apple.logind", "com.apple.UserEventAgent-Aqua", "com.apple.MobileFileIntegrity",
                      "com.apple.security.syspolicy", "com.apple.mobile.keybagd", "com.apple.thermalmonitord"] {
            #expect(BackgroundPolicy.actions(for: item(label, .appleDaemon), disabled: false).isEmpty, "\(label)")
        }
        // Only the same service under a longer name: this one counts messages for Apple.
        for label in ["com.apple.loginwindow.LWWeeklyMessageTracer", "com.apple.trustdFileHelper", "com.google.keystone.agent", "agent", ".agent"] {
            #expect(!BackgroundPolicy.isUntouchable(label), "\(label)")
        }
    }

    @Test func adminOnlyForTheSystemDomainAndRootOwnedFiles() {
        #expect(!BackgroundPolicy.needsAdmin(item("a.b", .userAgent), .remove))
        #expect(!BackgroundPolicy.needsAdmin(item("a.b", .globalAgent), .disable))
        #expect(BackgroundPolicy.needsAdmin(item("a.b", .globalAgent), .remove))
        #expect(BackgroundPolicy.needsAdmin(item("a.b", .globalDaemon), .stop))
        #expect(BackgroundPolicy.needsAdmin(item("com.apple.x", .appleDaemon), .disable))
    }

    /// The label reaches a root shell; a crafted plist must not be able to run its own command.
    @Test func unsafeLabelsAreRefusedEverywhere() {
        let evil = item("com.evil\"; rm -rf / #", .globalDaemon)
        #expect(!BackgroundPolicy.isSafeLabel(evil.label))
        #expect(BackgroundPolicy.actions(for: evil, disabled: false).isEmpty)
        #expect(LaunchCommand.arguments(.stop, item: evil, uid: 501) == nil)
        #expect(!BackgroundPolicy.isSafeLabel("com.x$(whoami)"))
        for label in ["com.x;y", "com.x'y", "com.x\ny", "com.x/y", "com.x\\y", "com.x&y", " com.x", "@com.x", "+com.x", "com.xé"] { #expect(!BackgroundPolicy.isSafeLabel(label), "\(label)") }
        #expect(!BackgroundPolicy.isSafeLabel(""))
        // T196: an option to the tool it is handed to: `defaults delete -g` empties every program's shared settings.
        #expect(!BackgroundPolicy.isSafeLabel("-g") && !BackgroundPolicy.isSafeLabel("--all"))
        #expect(BackgroundPolicy.isSafeLabel("com.docker.vmnetd"))
        #expect(BackgroundPolicy.isSafeLabel("com.valve-software.steam_clean2"))
    }

    /// T206: real labels hold these too, and stood as "protected" with no button at all. As one argument, or quoted for the shell.
    @Test func aLabelWithASpaceOrAnAtSignCanBeSwitchedOff() {
        let epic = item("Epic Games Launcher", .userAgent), sql = item("homebrew.mxcl.postgresql@17", .userAgent), root = item("Old Helper c++ @1", .globalDaemon)
        #expect(BackgroundPolicy.actions(for: epic, disabled: false) == [.stop, .disable, .remove] && BackgroundPolicy.actions(for: sql, disabled: false) == [.stop, .disable, .remove])
        #expect(LaunchCommand.arguments(.stop, item: epic, uid: 501) == ["bootout", "gui/501/Epic Games Launcher"])
        #expect(LaunchCommand.arguments(.disable, item: sql, uid: 501) == ["disable", "gui/501/homebrew.mxcl.postgresql@17"])
        #expect(LaunchCommand.removeShell(root, uid: 501, destination: "/Users/x/.Trash/a b")?.hasPrefix("'/bin/launchctl' 'bootout' 'system/Old Helper c++ @1' ; /bin/mv -n -h ") == true)
    }

    @Test func commandsTargetTheRightDomain() {
        #expect(LaunchCommand.arguments(.stop, item: item("com.x.agent", .userAgent), uid: 501) == ["bootout", "gui/501/com.x.agent"])
        #expect(LaunchCommand.arguments(.disable, item: item("com.x.d", .globalDaemon), uid: 501) == ["disable", "system/com.x.d"])
        #expect(LaunchCommand.arguments(.enable, item: item("com.apple.Siri.agent", .appleAgent), uid: 501) == ["enable", "gui/501/com.apple.Siri.agent"])
    }

    @Test func quotingSurvivesQuotesBackslashesAndSpaces() {
        #expect(LaunchCommand.shellQuote("/Library/Launch Agents/it's.plist") == "'/Library/Launch Agents/it'\\''s.plist'")
        #expect(AppleScript.quote("echo \"a\\b\"") == "\"echo \\\"a\\\\b\\\"\"")
    }

    /// T206: the services that joined the list today had Disable until then: one switched off stood as "protected", off for good.
    @Test func aProtectedServiceSwitchedOffBeforeHasItsWayBack() {
        let bluetooth = item("com.apple.bluetoothd", .appleDaemon)
        #expect(BackgroundPolicy.actions(for: bluetooth, disabled: true) == [.enable] && BackgroundPolicy.actions(for: bluetooth, disabled: false).isEmpty && BackgroundPolicy.actions(for: bluetooth, disabled: nil).isEmpty)
    }

    /// T206: Remote Login, Screen Sharing and File Sharing are off as macOS ships them. One press on Enable here opened the Mac to the
    /// network after a question about something else; System Settings switches them on.
    @Test func whatMacOSShipsSwitchedOffIsNotSwitchedOnHere() {
        let sshd = LaunchItem(plist: ["Label": "com.openssh.sshd", "Disabled": true], path: "/System/Library/LaunchDaemons/ssh.plist", domain: .appleDaemon)
        #expect(sshd.isOffByMacOS([:]) && !sshd.isOffByMacOS(["com.openssh.sshd": false]))
        #expect(sshd.isOffByMacOS(["com.openssh.sshd": true]) && sshd.isOffByMacOS(nil), "launchd's list names Screen Sharing so on a Mac nobody touched; and unread is no yes")
        #expect(BackgroundPolicy.actions(for: sshd, disabled: true, offByMacOS: true) == [.stop] && BackgroundPolicy.actions(for: sshd, disabled: nil, offByMacOS: true) == [.stop])
        let his = LaunchItem(plist: ["Label": "com.x.y", "Disabled": true], path: "/Library/LaunchDaemons/com.x.y.plist", domain: .globalDaemon)
        #expect(!his.isOffByMacOS([:]))
    }

    /// A failed read listed nothing, and every agent read "not loaded" (T14, found in passing).
    @Test func aListThatCouldNotBeReadIsUnknownNotNotLoaded() {
        let jobs: [String: Int32?] = ["com.apple.cloudphotod": 88837, "com.apple.SafariHistoryServiceAgent": nil]
        #expect(LaunchState.of("com.apple.cloudphotod", in: jobs) == .running(pid: 88837) && LaunchState.of("com.apple.cloudphotod", in: jobs).isRunning)
        #expect(LaunchState.of("com.apple.SafariHistoryServiceAgent", in: jobs) == .loaded && !LaunchState.loaded.isRunning)
        #expect(LaunchState.of("missing", in: jobs) == .notLoaded && LaunchState.of("missing", in: nil) == .unknown)
        // The same for what is disabled: no block is unknown, and an unknown offers both Disable and Enable.
        #expect(LaunchctlOutput.overrides("") == nil && LaunchctlOutput.overrides("\tdisabled services = {\n\t}\n") == [:])
        let third = LaunchItem(plist: ["Label": "com.docker.helper"], path: "/Library/LaunchAgents/com.docker.helper.plist", domain: .userAgent)
        #expect(third.isDisabled(nil) == nil && BackgroundPolicy.actions(for: third, disabled: nil) == [.stop, .disable, .enable, .remove])
    }

    /// T206: a job can be off by its own plist, as sshd and thirty more of Apple's are: its row offered Disable and never Enable. What
    /// launchd's own list says of it comes first.
    @Test func aJobIsOffAsLaunchdsListSaysElseAsItsPlist() {
        let text = "\n\tdisabled services = {\n\t\t\"com.docker.helper\" => enabled\n\t\t\"com.apple.Siri.agent\" => disabled\n\t\t\"com.valvesoftware.steamclean\" => true\n\t\t\"com.openssh.sshd\" => false\n\t}\n"
        let list = LaunchctlOutput.overrides(text)
        #expect(list == ["com.docker.helper": false, "com.apple.Siri.agent": true, "com.valvesoftware.steamclean": true, "com.openssh.sshd": false])
        func off(_ plist: Bool?, _ label: String, _ list: [String: Bool]?) -> Bool? {
            var keys: [String: Any] = ["Label": label]
            keys["Disabled"] = plist
            return LaunchItem(plist: keys, path: "/S/\(label).plist", domain: .appleDaemon).isDisabled(list)
        }
        #expect(off(true, "com.apple.ftpd", list) == true && off(false, "com.apple.ftpd", list) == false && off(nil, "com.apple.ftpd", list) == false)
        #expect(off(true, "com.openssh.sshd", list) == false && off(nil, "com.apple.Siri.agent", list) == true && off(true, "com.openssh.sshd", nil) == nil)
    }
}

@Suite struct RelatedAppsTests {
    let docker = RunningApp(bundleID: "com.docker.docker", path: "/Applications/Docker.app", name: "Docker")
    let onedrive = RunningApp(bundleID: "com.microsoft.OneDrive", path: "/Applications/OneDrive.app", name: "OneDrive")
    let finder = RunningApp(bundleID: "com.apple.finder", path: "/System/Library/CoreServices/Finder.app", name: "Finder")

    /// The owner's case: a root daemon outside the app, matched by vendor.
    @Test func daemonOutsideTheAppMatchesByVendor() {
        let vmnetd = LaunchItem(plist: ["Label": "com.docker.vmnetd", "Program": "/Library/PrivilegedHelperTools/com.docker.vmnetd"],
                                path: "/Library/LaunchDaemons/com.docker.vmnetd.plist", domain: .globalDaemon)
        #expect(RelatedApps.find(for: vmnetd, among: [docker, onedrive, finder]) == [docker])
    }

    @Test func helperInsideTheAppMatchesExactly() {
        let sync = LaunchItem(plist: ["Label": "com.microsoft.SyncReporter",
                                      "Program": "/Applications/OneDrive.app/Contents/SyncReporter.app/Contents/MacOS/SyncReporter"],
                              path: "/Library/LaunchAgents/com.microsoft.SyncReporter.plist", domain: .globalAgent)
        #expect(RelatedApps.find(for: sync, among: [docker, onedrive]) == [onedrive])
    }

    @Test func appleItemsAndOneWordLabelsDoNotMatchByVendor() {
        let apple = LaunchItem(plist: ["Label": "com.apple.Siri.agent"], path: "/S/a.plist", domain: .appleAgent)
        #expect(RelatedApps.find(for: apple, among: [finder]).isEmpty)
        let odd = LaunchItem(plist: ["Label": "steamclean"], path: "/L/s.plist", domain: .userAgent)
        #expect(RelatedApps.find(for: odd, among: [docker]).isEmpty)
    }

    /// T206: Steinra is of the same maker as the owner's own agents: stopping one offered "Steinra is still running - Quit".
    @Test func steinraNeverOffersToQuitItself() {
        let maker = ThisApp.bundleID.split(separator: ".").prefix(2).joined(separator: ".")
        let other = RunningApp(bundleID: maker + ".turquoise", path: "/Applications/Turquoise.app", name: "Turquoise")
        let own = LaunchItem(plist: ["Label": maker + ".backup"], path: "/L/b.plist", domain: .userAgent)
        #expect(RelatedApps.find(for: own, among: [RunningApp(bundleID: ThisApp.bundleID, path: "/Applications/Steinra.app", name: "Steinra"), other]) == [other])
    }
}
