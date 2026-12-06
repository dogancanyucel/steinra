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
        #expect(BackgroundPolicy.needsSecondConfirmation(apple, .stop))
        let third = item("com.microsoft.update.agent", .globalAgent)
        #expect(BackgroundPolicy.actions(for: third, disabled: false) == [.stop, .disable, .remove])
        #expect(!BackgroundPolicy.needsSecondConfirmation(third, .disable))
        #expect(BackgroundPolicy.needsSecondConfirmation(third, .remove))
    }

    @Test func untouchableItemsGetNoAction() {
        #expect(BackgroundPolicy.actions(for: item("com.apple.WindowServer", .appleDaemon), disabled: false).isEmpty)
        #expect(BackgroundPolicy.actions(for: item("com.apple.loginwindow", .appleAgent), disabled: false).isEmpty)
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
        #expect(!BackgroundPolicy.isSafeLabel("com.x y"))
        #expect(!BackgroundPolicy.isSafeLabel(""))
        #expect(BackgroundPolicy.isSafeLabel("com.docker.vmnetd"))
        #expect(BackgroundPolicy.isSafeLabel("com.valve-software.steam_clean2"))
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

    /// A failed `launchctl list` printed nothing, and every agent read "not loaded" (T14, found in passing).
    @Test func aFailedListIsUnknownNotNotLoaded() {
        #expect(LaunchctlOutput.parseList("") == nil)
        #expect(LaunchState.agent("com.docker.helper", in: LaunchctlOutput.parseList("")) == .unknown)
        #expect(LaunchctlOutput.parseList("PID\tStatus\tLabel\n")?.isEmpty == true)
        // The same for the disabled list: no block is unknown, and an unknown offers both Disable and Enable.
        #expect(LaunchctlOutput.parseDisabled("") == nil)
        #expect(LaunchctlOutput.parseDisabled("\tdisabled services = {\n\t}\n") == [])
        let third = LaunchItem(plist: ["Label": "com.docker.helper"], path: "/Library/LaunchAgents/com.docker.helper.plist", domain: .userAgent)
        #expect(BackgroundPolicy.actions(for: third, disabled: nil) == [.stop, .disable, .enable, .remove])
    }

    @Test func launchctlOutputsParse() {
        let list = "PID\tStatus\tLabel\n-\t0\tcom.apple.SafariHistoryServiceAgent\n88837\t-9\tcom.apple.cloudphotod\n"
        let l = LaunchctlOutput.parseList(list) ?? [:]
        #expect(l["com.apple.cloudphotod"] == .some(88837))
        #expect(l["com.apple.SafariHistoryServiceAgent"] == .some(nil))
        #expect(l["missing"] == nil)
        #expect(LaunchState.agent("com.apple.cloudphotod", in: l) == .running(pid: 88837))
        #expect(LaunchState.agent("com.apple.SafariHistoryServiceAgent", in: l) == .loaded)
        #expect(LaunchState.agent("missing", in: l) == .notLoaded)
        let dis = "\n\tdisabled services = {\n\t\t\"com.docker.helper\" => enabled\n\t\t\"com.apple.Siri.agent\" => disabled\n\t\t\"com.valvesoftware.steamclean\" => disabled\n\t}\n"
        #expect(LaunchctlOutput.parseDisabled(dis) == ["com.apple.Siri.agent", "com.valvesoftware.steamclean"])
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
}

/// A daemon is running only when launchd started a process of its own program — measured on this Mac: a bash in a
/// terminal marked `com.apple.xpc.uscwoap` running, one diskimagesiod marked three entries.
@Suite struct DaemonStateTests {
    func d(_ label: String, _ program: String) -> LaunchItem {
        LaunchItem(plist: ["Label": label, "ProgramArguments": [program]], path: "/D/\(label).plist", domain: .globalDaemon)
    }

    @Test func onlyAProcessLaunchdStartedForAProgramNoOtherDaemonRunsCounts() {
        let items = [d("com.apple.xpc.uscwoap", "/bin/bash"), d("io.x.helper", "/opt/x/helper"),
                     d("com.apple.diskimagesiod", "/usr/libexec/diskimagesiod"), d("com.apple.diskimagesiod.ram", "/usr/libexec/diskimagesiod"),
                     d("io.y.idle", "/opt/y/idle")]
        let ps = [ProcessRow(pid: 95238, path: "/bin/bash", uid: 501, footprint: 0, ppid: 95233),
                  ProcessRow(pid: 77, path: "/opt/x/helper", uid: 0, footprint: 0, ppid: 1),
                  ProcessRow(pid: 90, path: "/opt/x/helper", uid: 0, footprint: 0, ppid: 77),
                  ProcessRow(pid: 26230, path: "/usr/libexec/diskimagesiod", uid: 0, footprint: 0, ppid: 1)]
        let s = LaunchState.daemons(items, processes: ps)
        #expect(s["/D/com.apple.xpc.uscwoap.plist"] == .unknown, "a terminal's bash is not the daemon")
        #expect(s["/D/io.x.helper.plist"] == .running(pid: 77), "launchd's own process, not its child")
        #expect(s["/D/com.apple.diskimagesiod.plist"] == .unknown && s["/D/com.apple.diskimagesiod.ram.plist"] == .unknown,
                "two entries, one program: which one runs is not known")
        #expect(s["/D/io.y.idle.plist"] == .unknown)
    }
}
