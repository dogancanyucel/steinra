import Foundation
import Testing
@testable import PulseCore

/// Free up memory's full list (owner, 2026-11-14: "all of them listed, a Quit picker").
@Suite struct RunningListTests {
    static let me: UInt32 = 501
    static func row(_ pid: Int32, _ path: String, uid: UInt32 = me, mb: UInt64) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: uid, footprint: mb << 20)
    }

    static let rows: [ProcessRow] = [
        row(1, "/Applications/Slack.app/Contents/MacOS/Slack", mb: 300),
        row(2, "/Applications/Slack.app/Contents/Frameworks/Slack Helper (Renderer).app/Contents/MacOS/Slack Helper (Renderer)", mb: 500),
        row(3, "/Applications/Claude.app/Contents/MacOS/Claude", mb: 480),
        row(4, "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", mb: 90),
        row(5, "/Applications/Rectangle.app/Contents/MacOS/Rectangle", mb: 60),
        row(6, "/System/Library/PrivateFrameworks/MediaAnalysis.framework/Versions/A/mediaanalysisd", mb: 700),
        row(7, "/usr/libexec/routined", mb: 40),
        row(8, "/opt/homebrew/bin/node", mb: 250),
        row(9, "/Applications/Safari.app/Contents/MacOS/Safari", mb: 200),
        row(10, "/usr/libexec/launchd-helper", uid: 0, mb: 0),       // root, unreadable: only a parent link
        row(11, "/usr/sbin/cfprefsd", uid: 0, mb: 12),               // another user's, but readable
        row(12, "/Applications/Blender.app/Contents/MacOS/Blender", mb: 4800),
        row(13, "/Users/o/Library/Application Support/Claude/claude-code/2.1.321/h/claude.app/Contents/MacOS/claude", mb: 250),
        row(14, "/Users/o/Library/Application Support/Claude/claude-code/2.1.321/h/claude.app/Contents/MacOS/claude", mb: 250),
    ]
    static let apps: [RunningApp] = [
        RunningApp(bundleID: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app", name: "Slack"),
        RunningApp(bundleID: "com.anthropic.claudefordesktop", path: "/Applications/Claude.app", name: "Claude"),
        RunningApp(bundleID: "com.apple.controlcenter", path: "/System/Library/CoreServices/ControlCenter.app", name: "Control Center",
                   policy: .accessory),
        RunningApp(bundleID: "com.knollsoft.Rectangle", path: "/Applications/Rectangle.app", name: "Rectangle", policy: .accessory),
        RunningApp(bundleID: "org.blenderfoundation.blender", path: "/Applications/Blender.app", name: "Blender"),
        RunningApp(bundleID: "com.apple.Safari", path: "/Applications/Safari.app", name: "Safari", isFrontmost: true),
    ]

    static func list() -> [RunningEntry] {
        RunningList.build(rows, apps: apps, myUID: me, unreadable: 6 << 30)
    }
    /// A line's name as a test reads it: the app's or program's name, a service's executable, "Claude Code", "remainder".
    static func key(_ n: RunningEntry.Name) -> String {
        switch n {
        case .plain(let s): s
        case .claudeCode: "Claude Code"
        case .service(let exe): exe
        case .kernelAndRoot: "remainder"
        }
    }
    /// By the exact name: a prefix found "Claude Code" (500 MB, listed first) for "Claude", and the old note check
    /// passed on the sessions' note instead of the app's.
    static func entry(_ name: String) -> RunningEntry? { list().first { key($0.name) == name } }

    @Test func everythingIsListedBiggestFirstWithTheRemainder() {
        let names = Self.list().map { Self.key($0.name) }
        #expect(Self.list().first?.name == .kernelAndRoot, "6 GB unreadable is the biggest line")
        #expect(Self.list().map(\.bytes) == Self.list().map(\.bytes).sorted(by: >))
        for n in ["Slack", "Claude", "Control Center", "Rectangle", "mediaanalysisd", "routined", "node", "Safari", "cfprefsd"] {
            #expect(names.contains { $0.hasPrefix(n) }, "\(n)")
        }
        #expect(!names.contains("launchd-helper"), "a root row with no readable memory is only a parent link")
    }

    @Test func anAppCountsAllItsHelpers() throws {
        let slack = try #require(Self.entry("Slack"))
        #expect(slack.bytes == 800 << 20 && slack.processCount == 2 && slack.kind == .app)
        #expect(slack.quit?.bundleID == "com.tinyspeck.slackmacgap" && slack.quit?.servicePID == nil)
    }

    @Test func quitIsOfferedOnlyWhereSafe() throws {
        #expect(Self.entry("Safari")?.quit != nil, "Apple's Dock apps quit normally, even the one in front (confirmed)")
        #expect(Self.entry("Rectangle")?.quit != nil, "a third-party menu bar app quits normally")
        #expect(Self.entry("mediaanalysisd")?.quit?.servicePID == 6, "a restart-by-itself service ends by pid")
        let claude = try #require(Self.entry("Claude"))
        #expect(claude.quit == nil && claude.note == .endsClaudeSessions)
        let cc = try #require(Self.entry("Control Center"))
        #expect(cc.quit == nil && cc.kind == .backgroundApp && cc.note == .partOfMacOS)
        let routined = try #require(Self.entry("routined"))
        #expect(routined.quit == nil && routined.kind == .macOS)
        let node = try #require(Self.entry("node"))
        #expect(node.quit == nil && node.kind == .tool)
        #expect(Self.entry("remainder")?.quit == nil && Self.entry("remainder")?.note == .rootOnly)
    }

    @Test func blenderKeepsQuitButSaysItMayRunAJob() throws {
        let blender = try #require(Self.entry("Blender"))
        #expect(blender.quit != nil && blender.note == .mayRunAJob)
    }

    @Test func claudeCodeSessionsAreOneNamedLineWithoutQuit() throws {
        let cc = try #require(Self.entry("Claude Code"))
        #expect(cc.name == .claudeCode(sessions: 2) && cc.bytes == 500 << 20 && cc.quit == nil)
    }

    /// T206: each of WebKit's helpers was a line named "com.apple.WebKit.…". A simulator's web page is the simulator's: in one line with
    /// macOS's, whichever was read first spoke for both.
    @Test func webKitsHelpersAreOneLineAndASimulatorsItsOwn() throws {
        let kit = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit."
        let own = ["WebContent", "WebContent", "GPU", "Networking"].enumerated().map { n, part in
            Self.row(Int32(40 + n), kit + part + ".xpc/Contents/MacOS/com.apple.WebKit." + part, mb: 100)
        }
        let simulator = Self.row(39, "/Library/Developer/CoreSimulator/Volumes/iOS_24A/Runtimes/iOS 27.1.simruntime/Contents/Resources/RuntimeRoot" + kit + "WebContent", mb: 700)
        let list = RunningList.build([simulator] + own, apps: [], myUID: Self.me, unreadable: 0)
        #expect(list.count == 2 && list.allSatisfy { $0.name == .plain(Grouper.webContent) && $0.quit == nil })
        let line = try #require(list.first { $0.processCount == 4 })
        #expect(line.bytes == 400 << 20 && line.kind == .macOS && line.note == .macOSRestartsIt)
        #expect(list.first { $0.processCount == 1 }?.note == .toolOrJob)
    }

    /// T293 (owner, 2026-12-24: he had closed most of his agents, and the swap had not come back): whose memory is compressed or in swap, the most first, each with the Quit it has in the list.
    @Test func whoseMemoryIsInSwapComesWithItsQuit() throws {
        let slack = "/Applications/Slack.app/Contents/"
        let rows = [Self.row(50, Self.jbr, mb: 4800), Self.row(51, slack + "MacOS/Slack", mb: 900), Self.row(52, slack + "Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper", mb: 300),
                    Self.row(53, "/opt/homebrew/bin/node", mb: 200)]
        func held(_ squeezed: [Int32: UInt64]) -> [RunningEntry] {
            RunningList.swapped(RunningList.build(rows, apps: Self.apps, myUID: Self.me, unreadable: 1 << 30, helpers: [50: "Gradle"], idle: [50], squeezed: squeezed))
        }
        let most = held([50: 4600 << 20, 51: 200 << 20, 52: 100 << 20, 53: 99 << 20])
        #expect(most.map(\.name) == [.plain("Gradle"), .plain("Slack")] && most.map(\.squeezed) == [4600 << 20, 300 << 20], "an app counts with its helpers; what holds little is not named")
        #expect(most.first?.quit?.servicePID == 50 && most.last?.quit?.appPath == "/Applications/Slack.app")
        #expect(held([:]).isEmpty, "not read is nobody's")
        let many = (60..<70).map { Self.row(Int32($0), "/opt/homebrew/bin/tool\($0)", mb: 500) }
        let five = RunningList.swapped(RunningList.build(many, apps: [], myUID: Self.me, unreadable: 0, squeezed: Dictionary(uniqueKeysWithValues: many.map { ($0.pid, UInt64($0.pid) << 21) })))
        #expect(five.map(\.bytes).count == 5 && five.first?.squeezed == 69 << 21)
    }

    @Test func noRemainderLineWhenEverythingWasReadable() {
        #expect(!RunningList.build(Self.rows, apps: Self.apps, myUID: Self.me, unreadable: 0).contains { $0.id == "remainder" })
    }

    @Test func anAppWithoutABundleIDCanBeQuitToo() throws {
        // T39 (2026-11-18): such an app had no Quit here, and Free up memory's suggestion of it quit nothing — Quit
        // matched running apps by bundle id only. It is quit by its bundle's path now (`JobsProbe.isCopy`).
        let rows = [Self.row(30, "/Applications/Tool.app/Contents/MacOS/Tool", mb: 400)]
        let apps = [RunningApp(bundleID: "", path: "/Applications/Tool.app", name: "Tool")]
        let tool = try #require(RunningList.build(rows, apps: apps, myUID: Self.me, unreadable: 0).first)
        #expect(tool.quit?.appPath == "/Applications/Tool.app" && tool.note == nil)
        // macOS's own agents can lack one too (measured 2026-11-18: universalaccessd, GamePolicyAgent): still no Quit.
        let agent = RunningList.build([Self.row(31, "/usr/sbin/universalaccessd", mb: 60)],
                                      apps: [RunningApp(bundleID: "", path: "/usr/sbin/universalaccessd", name: "universalaccessd",
                                                        policy: .prohibited)], myUID: Self.me, unreadable: 0)
        #expect(agent.first?.quit == nil && agent.first?.note == .partOfMacOS)
    }

    // MARK: - Build helpers (T40, owner 2026-11-18: "yes, stop it, and add the Quit button")

    static let jbr = "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java"

    @Test func aBuildToolsDaemonIsKnownByItsMainClassNotItsPath() {
        // The measured Gradle daemon's arguments (shortened), and Android Studio's own IDE on the same Java.
        #expect(BuildHelpers.tool(arguments: [Self.jbr, "--add-opens=java.base/java.lang=ALL-UNNAMED", "-cp",
                                              "/Users/o/.gradle/wrapper/dists/gradle-9.4.1/lib/gradle-daemon-main-9.4.1.jar",
                                              "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "9.4.1"]) == "Gradle")
        #expect(BuildHelpers.tool(arguments: ["java", "-cp", "k.jar", "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"]) == "Kotlin")
        #expect(BuildHelpers.tool(arguments: [Self.jbr, "-cp", "lib/app.jar", "com.intellij.idea.Main"]) == nil)
        #expect(BuildHelpers.mayBe(Self.row(1, Self.jbr, mb: 1)) && !BuildHelpers.mayBe(Self.row(2, "/opt/homebrew/bin/node", mb: 1)))
    }

    @Test func anIdleBuildHelperIsItsOwnLineWithQuitAndABusyOneHasNone() throws {
        // Measured 2026-11-18: the daemon read as "Android Studio · a tool or a job — it shows under My jobs".
        let rows = [Self.row(89107, Self.jbr, mb: 4500)]
        let idle = try #require(RunningList.build(rows, apps: [], myUID: Self.me, unreadable: 0,
                                                  helpers: [89107: "Gradle"], idle: [89107]).first)
        #expect(idle.name == .plain("Gradle") && idle.note == .buildHelper && idle.kind == .tool)
        #expect(idle.quit?.servicePID == 89107 && idle.quit?.appPath == Self.jbr, "ends by pid, checked against its path")
        let busy = try #require(RunningList.build(rows, apps: [], myUID: Self.me, unreadable: 0,
                                                  helpers: [89107: "Gradle"], idle: []).first)
        #expect(busy.quit == nil && busy.note == .buildHelper, "a build in progress is never cut")
    }

    /// T196: every terminal My jobs knows may hold jobs; only Terminal and iTerm were kept out of the suggestions.
    @Test func everyTerminalMyJobsKnowsIsNeverSuggested() {
        for name in ActiveWork.terminalApps {
            let c = Candidate(name: name, appPath: "/Applications/\(name).app", bundleID: "x.\(name)", bytes: 900 << 20, isFrontmost: false)
            #expect(FreeUpPlanner.plan([c]).suggestions.isEmpty, "\(name)")
            let app = RunningApp(bundleID: "x.\(name)", path: c.appPath, name: name)
            let row = RunningList.build([Self.row(1, c.appPath + "/Contents/MacOS/x", mb: 900)], apps: [app], myUID: Self.me, unreadable: 0)
            #expect(row.first?.note == .mayRunAJob, "\(name)")
        }
        #expect(!RunningList.mayHoldJobs("Warpinator"))
    }

    /// T196: an editor whose terminal holds a Claude Code session, and an Unreal an agent started, end their job when quit.
    @Test func anAppAJobRunsInOrUnderIsItsHost() {
        func p(_ pid: Int32, _ ppid: Int32, _ path: String) -> ProcessRow { ProcessRow(pid: pid, path: path, uid: Self.me, footprint: 1, ppid: ppid) }
        let rows = [p(10, 1, "/Applications/Cursor.app/Contents/MacOS/Cursor"), p(11, 10, "/bin/zsh"), p(12, 11, "/Users/o/.local/bin/claude"),
                    p(20, 1, "/bin/bash"), p(21, 20, "/UE/UnrealEditor.app/Contents/MacOS/UnrealEditor"), p(30, 1, "/Applications/Slack.app/Contents/MacOS/Slack")]
        let work = [WorkItem(kind: .claudeSession, name: "Claude Code", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: 12),
                    WorkItem(kind: .render, name: "shot", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: 20, treePIDs: [20, 21])]
        let hosts = RunningList.hosts(work, rows: rows)
        #expect(hosts == ["/Applications/Cursor.app", "/UE/UnrealEditor.app"])
        let app = RunningApp(bundleID: "c", path: "/Applications/Cursor.app", name: "Cursor")
        let list = RunningList.build(rows, apps: [app], myUID: Self.me, unreadable: 0, hosts: hosts)
        #expect(list.first { $0.id == app.path }?.note == .mayRunAJob)
        #expect(GamerPick.lists(list, hosts: hosts).apps.isEmpty && GamerPick.lists(list).apps.count == 1)
        #expect(GamerPick.offer(.init(ids: [app.path], pauseJobs: false), entries: list, hosts: hosts).isEmpty)
    }
}
