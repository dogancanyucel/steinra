import Foundation
import Testing
@testable import PulseCore

/// T272: a simulator left open is one line that can be closed. The paths and arguments are those of this Mac, 2026-12-24: an iPhone 18 Pro open for six hours, 159 programs,
/// 2.5 GB, 2.0 of it compressed, and no page that named it.
@Suite struct SimulatorsTests {
    static let me: UInt32 = 501, s: UInt64 = 1_000_000_000, now = Date(timeIntervalSince1970: 1_798_100_000)
    static let set = "/Users/o/Library/Developer/CoreSimulator/Devices", udid = "C57563FE-66A0-4315-80B2-282FB6E8A093", other = "90F9B44D-FD2B-4263-967D-286564ED7DF4"
    static let system = "/private/var/run/com.apple.security.cryptexd/mnt/com.apple.iPhoneOS.SimulatorRuntime-v24.2.8117.0.57OYzS/Library/Developer/CoreSimulator/Profiles/Runtimes/"
        + "iOS 27.2.simruntime/Contents/Resources/RuntimeRoot"
    static let app = set + "/" + udid + "/data/Containers/Bundle/Application/26808879-4EBE-4B9F-83F2-386EF7A2E0E1/Cairn.app"
    static let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild"
    static let simctl = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl"

    static func row(_ pid: Int32, _ ppid: Int32, _ path: String, uid: UInt32 = me, mb: UInt64 = 10, cpu: UInt64 = 1, hoursOld: Double = 6) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: uid, footprint: mb << 20, ppid: ppid, cpuNanos: cpu * s, started: now - hoursOld * 3600)
    }
    /// What stands in one with nobody at it: its own system, a calendar and a Spotlight of its own, a web page's helper, a widget it started by itself.
    static let idle: [ProcessRow] = [
        row(100, 1, system + "/sbin/launchd_sim", mb: 20), row(101, 100, system + "/System/Library/CoreServices/SpringBoard.app/SpringBoard", mb: 180),
        row(102, 100, system + "/Applications/MobileCal.app/MobileCal", mb: 80), row(103, 100, system + "/System/Library/CoreServices/Spotlight.app/Spotlight", mb: 150),
        row(104, 100, system + "/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/com.apple.WebKit.WebContent", mb: 70),
        row(105, 100, system + "/usr/libexec/testmanagerd"), row(106, 100, app + "/PlugIns/CairnWidget.appex/CairnWidget", mb: 30),
    ]
    static let macs: [ProcessRow] = [row(1, 0, "/sbin/launchd", uid: 0, mb: 0), row(50, 1, "/System/Library/CoreServices/Spotlight.app/Contents/MacOS/Spotlight", mb: 140)]

    static func arguments(_ more: [Int32: [String]] = [:]) -> (Int32) -> [String]? {
        { pid in more[pid] ?? (pid == 100 ? ["launchd_sim", "\(set)/\(udid)/data/var/run/launchd_bootstrap.plist"]
                               : pid == 200 ? ["launchd_sim", "\(set)/\(other)/data/var/run/launchd_bootstrap.plist"] : nil) }
    }
    static func open(_ rows: [ProcessRow], more: [Int32: [String]] = [:], previous: [Int32: UInt64] = [:]) -> [OpenSimulator] {
        Simulators.open(rows, myUID: me, previous: previous, interval: previous.isEmpty ? 0 : 5, now: now, arguments: arguments(more)) { folder in
            folder == set + "/" + udid ? ("iPhone 18 Pro", "com.apple.CoreSimulator.SimRuntime.iOS-27-2") : folder == set + "/" + other ? ("iPhone 17", "com.apple.CoreSimulator.SimRuntime.iOS-27-1") : nil
        }
    }

    @Test func oneLeftOpenIsOneLineWithAQuit() throws {
        let rows = Self.macs + Self.idle, open = Self.open(rows), it = try #require(open.first)
        #expect(open.count == 1 && it.name == "iPhone 18 Pro · iOS 27.2" && it.pids.count == 7 && it.bytes == 540 << 20 && it.use == .empty)
        let list = RunningList.build(rows, apps: [], myUID: Self.me, unreadable: 0, simulators: open)
        let line = try #require(list.first { $0.kind == .simulator })
        #expect(line.name == .plain("iPhone 18 Pro · iOS 27.2") && line.processCount == 7 && line.bytes == 540 << 20 && line.note == .simulator(.empty))
        #expect(line.quit == it.candidate && it.candidate.simulator == JobKey(Self.idle[0]) && it.candidate.appPath == Self.set + "/" + Self.udid)
        #expect(list.map(\.id) == [it.id, "/System/Library/CoreServices/Spotlight.app"], "none of its programs stands beside it, and the Mac's own Spotlight stays")
        // Overview's kinds: one item, its web page with it, and nothing under browsers.
        let groups = Grouper.summarize(rows, myUID: Self.me, unreadable: 0, isElectron: { _ in false }, simulators: Simulators.names(open))
        #expect(groups.map(\.group) == [.xcode, .system] && groups.first?.items.map(\.name) == ["iPhone 18 Pro · iOS 27.2"] && groups.first?.items.first?.processCount == 7)
        // In gamer mode he may tick it with the rest, today and by his saved choice.
        #expect(GamerPick.lists(list).background.map(\.id) == list.map(\.id) && GamerPick.offer(.init(ids: [it.id], pauseJobs: false), entries: list).map(\.id) == [it.id])
    }

    @Test func oneNobodyCanNameStaysAListOfPrograms() {
        let rows = Self.idle, unread = Simulators.open(rows, myUID: Self.me, arguments: { _ in nil }) { _ in nil }
        #expect(unread.isEmpty && RunningList.build(rows, apps: [], myUID: Self.me, unreadable: 0, simulators: unread).count == 7)
        // Its record gone, its id names it.
        #expect(Simulators.open(rows, myUID: Self.me, arguments: Self.arguments()) { _ in nil }.first?.name == Self.udid)
        #expect(Simulators.open(Self.macs, myUID: Self.me, arguments: Self.arguments()) { _ in nil }.isEmpty)
    }

    @Test func itsFolderIsReadOffItsOwnArguments() {
        #expect(Simulators.device(["launchd_sim", "\(Self.set)/\(Self.udid)/data/var/run/launchd_bootstrap.plist"])! == (Self.set, Self.udid))
        let previews = "/Users/o/Library/Developer/Xcode/UserData/Previews/Simulator Devices"
        #expect(Simulators.device(["launchd_sim", "\(previews)/\(Self.other)/data/var/run/launchd_bootstrap.plist"])! == (previews, Self.other))
        #expect(Simulators.device(["launchd_sim"]) == nil && Simulators.device(["launchd_sim", "/tmp/x/data/var/run/y"]) == nil && Simulators.device(nil) == nil)
    }

    /// Never closed under an app or a test at work; an app that only stands open there does not keep it.
    @Test func whatWorksInItIsTold() {
        func use(_ more: [ProcessRow] = [], _ commands: [Int32: [String]] = [:], previous: [Int32: UInt64] = [:]) -> OpenSimulator.Use? {
            Self.open(Self.idle + more, more: commands, previous: previous).first?.use
        }
        let cairn = Self.row(110, 100, Self.app + "/Cairn", mb: 90, cpu: 20)
        #expect(use([cairn]) == .open("Cairn", isIdle: false), "the first read cannot tell")
        #expect(use([cairn], previous: [110: 20 * Self.s]) == .open("Cairn", isIdle: true))
        #expect(use([cairn], previous: [110: 20 * Self.s - 200_000_000]) == .open("Cairn", isIdle: true), "4 % of a core")
        #expect(use([cairn], previous: [110: 20 * Self.s - 300_000_000]) == .atWork, "6 %")
        // Its own system at 64 % of a core is nobody's work.
        #expect(use(previous: [102: 1]) == .empty && Self.open(Self.idle, previous: [102: 1]).first?.cpuPercent ?? 0 > 15)
        #expect(use([Self.row(111, 100, Self.system + "/Applications/MobileSafari.app/MobileSafari")]) == .open("Safari", isIdle: false))
        #expect(use([Self.row(112, 100, Self.set + "/\(Self.udid)/data/Containers/Bundle/Application/X/CairnUITests-Runner.app/CairnUITests-Runner")]) == .atWork)
        #expect(use([Self.row(113, 100, "/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/Library/Xcode/Agents/xctest")]) == .atWork)
        #expect([OpenSimulator.Use.atWork, .open("Cairn", isIdle: false), .open("Cairn", isIdle: true), .empty].map { u in
            OpenSimulator(key: JobKey(pid: 1, started: nil), udid: "", devices: "", device: "", use: u).mayClose } == [false, false, true, true])

        func by(_ path: String, _ words: String...) -> OpenSimulator.Use? { use([Self.row(300, 1, path)], [300: [path] + words]) }
        #expect(by(Self.xcodebuild, "test", "-scheme", "Tiny", "-destination", "platform=iOS Simulator,id=\(Self.udid)", "-derivedDataPath", "../dd") == .atWork)
        #expect(by(Self.xcodebuild, "-scheme", "Tiny", "-destination", "platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2", "test-without-building") == .atWork)
        #expect(by(Self.xcodebuild, "test", "-destination", "platform=iOS Simulator,name=iPhone 18 Pro") == .atWork && by(Self.xcodebuild, "test", "-destination", "name=iPhone 18 Pro,OS=latest") == .atWork)
        #expect(by(Self.xcodebuild, "test", "-destination", "platform=iOS Simulator,name=iPhone 18 Pro,OS=27.1") == .empty)
        #expect(by(Self.xcodebuild, "test", "-destination", "platform=iOS Simulator,name=iPhone 17") == .empty)
        for destination in ["platform=iOS Simulator,id=\(Self.other)", "platform=iOS,name=iPhone 18 Pro", "platform=macOS"] {
            #expect(by(Self.xcodebuild, "test", "-destination", destination) == .empty, "\(destination)")
        }
        #expect(by(Self.xcodebuild, "build", "-destination", "id=\(Self.udid)") == .atWork && by(Self.xcodebuild, "build", "-destination", "generic/platform=iOS Simulator") == .empty, "a build for it puts an app in it next")
        #expect(by(Self.simctl, "io", Self.udid, "recordVideo", "a.mov") == .atWork && by(Self.simctl, "--set", Self.set, "install", "booted", "x.app") == .atWork)
        #expect(by(Self.simctl, "io", "iPhone 18 Pro", "screenshot", "a.png") == .atWork)
        #expect(by(Self.simctl, "--set", Self.set, "spawn", "booted", "log", "stream") == .empty)
        #expect(by(Self.simctl, "--set", Self.set, "shutdown", Self.udid) == .empty, "Steinra's own, while it closes")
        // As it stood here for three hours after the chat that asked: the Claude app's look at how the device is held.
        #expect(by(Self.simctl, "spawn", Self.udid, "notifyutil", "-v") == .empty && by(Self.simctl, "launch", "--console", "booted", "x") == .empty && by(Self.simctl, "io", Self.other, "screenshot") == .empty)
    }

    @Test func oneAtWorkIsListedWithoutAQuit() {
        func line(_ use: OpenSimulator.Use) -> RunningEntry? {
            RunningList.build([], apps: [], myUID: Self.me, unreadable: 0, simulators: [OpenSimulator(key: JobKey(pid: 100, started: Self.now), udid: Self.udid, devices: Self.set, device: "iPhone 18 Pro", use: use)]).first
        }
        #expect(line(.atWork)?.quit == nil && line(.atWork)?.note == .simulator(.atWork) && line(.open("Cairn", isIdle: false))?.quit == nil && line(.open("Cairn", isIdle: true))?.quit != nil)
    }

    /// A command that may mean either keeps both open (a recording of `booted` was cut off), and is on neither's account.
    @Test func whatMayMeanEitherOfTwoKeepsBothOpen() {
        let second = [Self.row(200, 1, Self.system + "/sbin/launchd_sim")], install = Self.row(300, 1, Self.simctl)
        let both = Self.open(Self.idle + second + [install], more: [300: [Self.simctl, "install", "booted", "x.app"]])
        #expect(both.map(\.device) == ["iPhone 18 Pro", "iPhone 17"] && both.allSatisfy { $0.use == .atWork })
        #expect(both.allSatisfy { !Simulators.isFor([Self.simctl, "install", "booted", "x.app"], $0, alone: false) } && Simulators.isFor([Self.simctl, "install", "booted", "x.app"], both[0], alone: true))
        let clone = ["launchd_sim", "/Users/o/Library/Developer/XCTestDevices/\(Self.other)/data/var/run/launchd_bootstrap.plist"]
        let test = Self.open(Self.idle + second + [Self.row(300, 1, Self.xcodebuild)], more: [200: clone, 300: [Self.xcodebuild, "test", "-destination", "id=\(Self.udid)"]])
        #expect(test.map(\.use) == [.atWork, .atWork])
        #expect(Self.open(Self.idle + second + [Self.row(300, 1, Self.xcodebuild)], more: [200: clone, 300: [Self.xcodebuild, "build"]]).map(\.use) == [.empty, .empty])
        // A test of a Mac app beside them: they stay open for it, and its agent is not told of their memory.
        let clones = OpenSimulator(key: JobKey(pid: 200, started: Self.now), udid: Self.other, devices: "/Users/o/Library/Developer/XCTestDevices", device: "Clone 1 of iPhone 17", system: "iOS 27.1")
        #expect(!Simulators.tests([Self.xcodebuild, "test", "-destination", "platform=macOS"], on: clones))
        #expect(Simulators.works([Self.xcodebuild, "test", "-destination", "platform=macOS"], on: clones))
        #expect(Simulators.tests([Self.xcodebuild, "test", "-destination", "platform=iOS Simulator,name=iPhone 17"], on: clones) && !Simulators.tests([Self.xcodebuild, "build", "-destination", "name=iPhone 17"], on: clones))
        #expect(!Simulators.tests([Self.xcodebuild, "-scheme", "test", "build", "-destination", "name=iPhone 17"], on: clones), "a scheme may be called test")
    }

    /// A Watch's test runs through the iPhone it is paired with, which stood there as nobody's.
    @Test func aWatchAtWorkKeepsTheIPhonesOpen() {
        let rows = Self.idle + [Self.row(200, 1, Self.system + "/sbin/launchd_sim")]
        func uses(_ watch: [String]?) -> [OpenSimulator.Use] {
            Simulators.open(rows + (watch == nil ? [] : [Self.row(300, 1, Self.xcodebuild)]), myUID: Self.me, now: Self.now, arguments: Self.arguments(watch.map { [300: [Self.xcodebuild] + $0] } ?? [:])) { folder in
                folder.hasSuffix(Self.udid) ? ("iPhone 18 Pro", "com.apple.CoreSimulator.SimRuntime.iOS-27-2") : ("Apple Watch Series 12 (46mm)", "com.apple.CoreSimulator.SimRuntime.watchOS-27-2")
            }.map(\.use)
        }
        #expect(uses(nil) == [.empty, .empty] && uses(["test", "-destination", "platform=watchOS Simulator,name=Apple Watch Series 12 (46mm)"]) == [.atWork, .atWork])
        #expect(uses(["test", "-destination", "name=iPhone 18 Pro"]) == [.atWork, .atWork])
    }

    /// "Cairn keeps taking memory" stood there for the Cairn of a simulator, and he has one on the Mac.
    @Test func aLeakInItNamesTheSimulator() {
        #expect(Simulators.leakName(Self.app + "/Cairn", in: "iPhone 18 Pro · iOS 27.2") == "Cairn (iPhone 18 Pro · iOS 27.2)")
        for path in [Self.idle[1].path, Self.idle[4].path, Self.app + "/PlugIns/CairnWidget.appex/CairnWidget"] { #expect(Simulators.leakName(path, in: "iPhone 18 Pro · iOS 27.2") == "iPhone 18 Pro · iOS 27.2") }
        #expect(OpenSimulator.isID(Self.set + "/" + Self.udid) && !OpenSimulator.isID("/Applications/Slack.app"))
    }

    /// Suggested by itself only once a build had the time to put an app in it.
    @Test func oneJustStartedIsNotSuggested() {
        func at(_ minutes: Double?, _ use: OpenSimulator.Use = .empty) -> OpenSimulator {
            OpenSimulator(key: JobKey(pid: 100, started: minutes.map { Self.now - $0 * 60 }), udid: Self.udid, devices: Self.set, device: "iPhone 18 Pro", bytes: 2 << 30, use: use)
        }
        #expect(at(10).isLeftOpen(now: Self.now) && !at(9).isLeftOpen(now: Self.now) && !at(nil).isLeftOpen(now: Self.now), "a start nobody read is not long ago")
        #expect(!at(600, .open("Cairn", isIdle: true)).isLeftOpen(now: Self.now) && !at(600, .atWork).isLeftOpen(now: Self.now))
        #expect(FreeUpPlanner.plan([at(600).candidate]).suggestions == [at(600).candidate])
        var terminal = at(600)
        terminal.device = "Terminal test"
        #expect(FreeUpPlanner.plan([terminal.candidate]).suggestions.count == 1, "a device's name is no app's")
    }

    /// Its Spotlight and its Siri were offered as the Mac's own, "macOS starts it again".
    @Test func itsServicesAreNotTheMacs() {
        let rows = Self.idle + Self.macs
        #expect(SafeServices.candidates(rows, myUID: Self.me).map(\.servicePID) == [50])
        let list = RunningList.build(Self.idle, apps: [], myUID: Self.me, unreadable: 0)
        #expect(!list.contains { $0.kind == .service } && RunningList.build([Self.row(51, 1, "/usr/libexec/siriknowledged")], apps: [], myUID: Self.me, unreadable: 0).first?.kind == .service)
    }

    /// "Cairn uses 60 % of the processor", with a Quit for the Mac's Cairn, which was not the one.
    @Test func aBusyOneIsHisWorkAndNoApp() throws {
        let rows = Self.idle + [Self.row(110, 100, Self.app + "/Cairn", cpu: 30)], names = Simulators.names(Self.open(rows))
        let kind: (ProcessRow) -> (AppGroup, String) = { (Grouper.group(for: $0, myUID: Self.me, isElectron: { _ in false }), Grouper.displayName(of: $0.path)) }
        let before = Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, $0.pid == 110 ? UInt64(1) : $0.cpuNanos) })
        let top = try #require(CPUUse.read(rows, previous: before, interval: 5, cores: 10, now: Self.now, simulators: names, kind: kind)?.top)
        #expect(top.name == "iPhone 18 Pro · iOS 27.2" && top.group == .xcode && top.appPath == nil && top.holdsWork && top.percent > 50)
        #expect(WhySlow.action(for: .cpuBusy(total: 95, top: top)) == .myJobs)
    }

    /// The row of a test said 0.4 GB while the simulator it ran in held four.
    @Test func aTestsRowHoldsTheSimulatorItRunsIn() throws {
        let words = [Self.xcodebuild, "test", "-scheme", "Tiny", "-destination", "platform=iOS Simulator,name=iPhone 18 Pro"]
        let shell = [Self.row(400, 1, "/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"), Self.row(401, 400, "/bin/zsh"), Self.row(402, 401, Self.xcodebuild, mb: 400, cpu: 3)]
        let rows = Self.idle + shell, before = Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, $0.pid == 101 ? 500_000_000 : $0.cpuNanos) })
        func work(_ rows: [ProcessRow], _ more: [Int32: [String]]) -> [WorkItem] {
            ActiveWork.find(rows, previous: before, interval: 5, myUID: Self.me, now: Self.now, simulators: Self.open(rows, more: more, previous: before), cwd: { _ in nil }, arguments: Self.arguments(more))
        }
        let item = try #require(work(rows, [402: words]).first { $0.pid == 402 })
        #expect(item.simulators == ["iPhone 18 Pro · iOS 27.2"] && item.bytes == 940 << 20 && item.treePIDs == [402] && abs((item.cpuPercent ?? 0) - 10) < 0.01)
        #expect(item.reachablePercent == 0 && WorkItem(kind: .command, name: "x", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: 1).reachablePercent == nil, "none of it stops with the job")
        #expect(work(rows, [402: [Self.xcodebuild, "build"]]).first { $0.pid == 402 }?.bytes == 400 << 20)
        // Two tests on one: it is counted once.
        let two = work(rows + [Self.row(403, 400, "/bin/zsh"), Self.row(404, 403, Self.xcodebuild, mb: 400)], [402: words, 404: words]).filter { $0.name == "xcodebuild" }
        #expect(two.count == 2 && two.map(\.bytes).sorted() == [400 << 20, 940 << 20])
        // A job of the gate's too.
        let gate = Self.idle + [Self.row(500, 1, "/Applications/Steinra.app/Contents/Helpers/steinra"), Self.row(501, 500, "/bin/bash"), Self.row(502, 501, Self.xcodebuild, mb: 400)]
        #expect(work(gate, [502: words]).first { $0.pid == 501 }?.simulators == ["iPhone 18 Pro · iOS 27.2"])
    }

    /// Seen on this Mac: a test that had opened its own simulator was told "most memory 0.4 GB, asked 5.0 GB: next time --ram 0.5".
    @Test func aJobsMostMemoryHoldsTheSimulatorItWorkedOn() {
        var most = MostMemory()
        let job = [Self.row(600, 1, "/bin/bash", mb: 60), Self.row(700, 1, "/bin/bash", mb: 60)], command = Self.row(601, 600, Self.simctl)
        var asked = 0
        func look(_ rows: [ProcessRow], _ more: [Int32: [String]] = [:], jobs: [Int32] = [600, 700]) {
            most.take(jobs, rows: rows, myUID: Self.me, simulators: { asked += 1; return Self.open(rows, more: more) }, arguments: Self.arguments(more))
        }
        look(Self.idle + job)
        #expect(most[600] == 60 << 20 && asked == 0, "nobody asks for the simulators while no job works on one")
        look(Self.idle + job + [command], [601: [Self.simctl, "bootstatus", Self.udid, "-b"]])
        #expect(most[600] == 610 << 20 && most[700] == 60 << 20, "its own, and no other job's")
        // The command has ended; the simulator grew under the app it had put there.
        look(Self.idle + job + [Self.row(110, 100, Self.app + "/Cairn", mb: 1000)])
        #expect(most[600] == 1600 << 20)
        look(Self.idle + [job[1]], jobs: [700])
        look(Self.idle + job)
        #expect(most[600] == 60 << 20, "a job that took the number of one that ended has worked on none")
    }
}
