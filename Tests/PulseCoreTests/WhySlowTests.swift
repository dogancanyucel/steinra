import Foundation
import Testing
@testable import PulseCore

/// T42: one cause and one action for "Why is my Mac slow?".
@Suite struct WhySlowTests {
    let gb: UInt64 = 1_000_000_000
    /// A Mac where every reading the rules use was read and is calm.
    var calm: SlowInput {
        SlowInput(pressure: .normal, swapUsed: 0, hot: false, cpu: 20, gpu: 10, diskFree: 400 * gb, diskTotal: 1000 * gb,
                  spotlightCPU: 0)
    }

    @Test func calmMacFindsNothing() {
        #expect(WhySlow.diagnose(calm) == .nothingFound)
        #expect(WhySlow.action(for: .nothingFound) == nil)
    }

    /// "Fine" needs pressure and the processor read; an unread reading is never calm.
    @Test func unreadMemoryOrProcessorIsNotKnown() {
        var i = calm; i.pressure = .unknown
        #expect(WhySlow.diagnose(i) == .notKnown)
        i = calm; i.cpu = nil
        #expect(WhySlow.diagnose(i) == .notKnown)
    }

    /// T206: "graphics and disk are all fine" stood there with neither of them read.
    @Test func nothingFoundNeedsEveryReadingItNames() {
        for unread: (inout SlowInput) -> Void in [{ $0.gpu = nil }, { $0.diskFree = nil }, { $0.diskTotal = nil }, { ($0.pressure, $0.swapUsed) = (.warning, nil) }] {
            var i = calm
            unread(&i)
            #expect(WhySlow.diagnose(i) == .notKnown, "\(i)")
        }
        var i = calm; i.swapUsed = nil
        #expect(WhySlow.diagnose(i) == .nothingFound, "swap counts only while memory is yellow")
    }

    /// An unread reading still lets a cause that was read be named.
    @Test func aReadCauseIsNamedEvenWhenAnotherReadingIsMissing() {
        var i = calm; i.cpu = nil; i.diskFree = 50 * gb
        #expect(WhySlow.diagnose(i) == .diskFull(percentFree: 5))
    }

    @Test func redMemoryComesFirstAndNamesTheBiggestGroup() {
        let browsers = GroupMemory(group: .browsers, bytes: 9 * gb)
        var i = calm; i.pressure = .critical; i.hot = true; i.cpu = 99; i.biggestGroup = browsers; i.diskFree = 10 * gb
        #expect(WhySlow.diagnose(i) == .memoryFull(biggest: browsers))
        #expect(WhySlow.action(for: .memoryFull(biggest: browsers)) == .freeMemory)
    }

    @Test func heatBeatsADiskAndABusyProcessor() {
        let blender = AppCPU(name: "Blender", group: .blenderUnreal, percent: 80)
        var i = calm; i.hot = true; i.cpu = 95; i.topCPU = blender; i.diskFree = 10 * gb
        #expect(WhySlow.diagnose(i) == .hot(top: blender))
        #expect(WhySlow.action(for: .hot(top: blender)) == .myJobs)
    }

    /// The low-disk alert's line (15 % free), not a second one.
    @Test func diskUnderTheAlertLine() {
        var i = calm; i.diskFree = 149 * gb
        #expect(WhySlow.diagnose(i) == .diskFull(percentFree: 14))
        i.diskFree = 151 * gb
        #expect(WhySlow.diagnose(i) == .nothingFound)
        #expect(WhySlow.action(for: .diskFull(percentFree: 14)) == .cleanDisk)
    }

    /// Yellow pressure alone is not named (it is common and rarely felt); with swap past Levels.swap's line it is.
    @Test func yellowMemoryNeedsSwapPastItsLine() {
        var i = calm; i.pressure = .warning; i.swapUsed = 2 << 30
        #expect(WhySlow.diagnose(i) == .nothingFound)
        i.swapUsed = 6 << 30
        #expect(WhySlow.diagnose(i) == .memoryTight(swap: 6 << 30))
        i.pressure = .normal
        #expect(WhySlow.diagnose(i) == .nothingFound, "swap left over from an earlier rush, memory calm now")
    }

    @Test func spotlightFromItsLineAndBeforeTheProcessor() {
        var i = calm; i.spotlightCPU = WhySlow.spotlightPercent - 0.1; i.cpu = 90
        #expect(WhySlow.diagnose(i) == .cpuBusy(total: 90, top: nil))
        i.spotlightCPU = WhySlow.spotlightPercent
        #expect(WhySlow.diagnose(i) == .spotlight(percent: WhySlow.spotlightPercent))
        #expect(WhySlow.action(for: .spotlight(percent: 30)) == nil, "it ends by itself; a system process is never touched")
    }

    @Test func busyProcessorFromTheDangerLine() {
        var i = calm; i.cpu = 84.9
        #expect(WhySlow.diagnose(i) == .nothingFound)
        i.cpu = 85
        #expect(WhySlow.diagnose(i) == .cpuBusy(total: 85, top: nil))
        #expect(WhySlow.action(for: .cpuBusy(total: 85, top: nil)) == .myJobs)
    }

    @Test func busyAppIsQuitAJobIsPausedASystemProcessIsLeftAlone() {
        let chrome = AppCPU(name: "Google Chrome", group: .browsers, percent: 70, appPath: "/Applications/Google Chrome.app")
        #expect(WhySlow.action(for: .cpuBusy(total: 90, top: chrome))
                == .quit(name: "Google Chrome", appPath: "/Applications/Google Chrome.app"))
        let python = AppCPU(name: "python3.12", group: .pythonAI, percent: 70)
        #expect(WhySlow.action(for: .cpuBusy(total: 90, top: python)) == .myJobs)
        let kernel = AppCPU(name: "WindowServer", group: .system, percent: 40, appPath: nil)
        #expect(WhySlow.action(for: .cpuBusy(total: 90, top: kernel)) == nil)
        let tool = AppCPU(name: "ffmpeg", group: .apps, percent: 70, appPath: nil)
        #expect(WhySlow.action(for: .cpuBusy(total: 90, top: tool)) == nil, "a command-line program has no app to ask")
    }

    /// T206: root's processes are not in the list and a build's compilers were gone before the next read, so the biggest one seen could be
    /// a browser at 3 % - named as the cause of a processor 93 % busy, with a Quit.
    @Test func aBystanderIsNeitherNamedNorOffered() {
        func chrome(_ percent: Double) -> AppCPU { AppCPU(name: "Google Chrome", group: .browsers, percent: percent, appPath: "/Applications/Google Chrome.app") }
        func cause(_ percent: Double, seen: Double?, hot: Bool = false) -> SlowCause {
            var i = calm; i.cpu = 93; i.topCPU = chrome(percent); i.seenCPU = seen; i.hot = hot
            return WhySlow.diagnose(i)
        }
        #expect(cause(3, seen: 10) == .cpuBusy(total: 93, top: nil) && cause(3, seen: 92) == .cpuBusy(total: 93, top: nil), "3 % is nobody's cause")
        #expect(cause(30, seen: 35) == .cpuBusy(total: 93, top: nil), "58 % is somebody else's")
        #expect(cause(40, seen: 85) == .cpuBusy(total: 93, top: chrome(40)) && cause(70, seen: nil) == .cpuBusy(total: 93, top: chrome(70)))
        #expect(cause(3, seen: 10, hot: true) == .hot(top: nil) && cause(70, seen: 90, hot: true) == .hot(top: chrome(70)))
        #expect(WhySlow.action(for: cause(3, seen: 10)) == .myJobs)
    }

    /// T206: Quit Xcode while `xcodebuild` ran in Terminal, Quit Ghostty with a Claude session in it, Quit Cursor with an agent in its terminal.
    @Test func whatHoldsWorkIsSentToMyJobs() {
        func action(_ name: String, _ group: AppGroup, path: String?, holdsWork: Bool) -> SlowAction? {
            WhySlow.action(for: .cpuBusy(total: 95, top: AppCPU(name: name, group: group, percent: 80, appPath: path, holdsWork: holdsWork)))
        }
        #expect(action("swift-frontend", .xcode, path: nil, holdsWork: true) == .myJobs && action("Cursor", .electron, path: "/Applications/Cursor.app", holdsWork: true) == .myJobs)
        #expect(action("Ghostty", .apps, path: "/Applications/Ghostty.app", holdsWork: false) == .myJobs, "root's login hides what runs in a terminal")
        #expect(action("Cursor", .electron, path: "/Applications/Cursor.app", holdsWork: false) == .quit(name: "Cursor", appPath: "/Applications/Cursor.app"))
    }

    @Test func busyGPUOnlyWhenTheProcessorIsCalm() {
        var i = calm; i.gpu = 97
        #expect(WhySlow.diagnose(i) == .gpuBusy(percent: 97))
        i.cpu = 90
        #expect(WhySlow.diagnose(i) == .cpuBusy(total: 90, top: nil))
    }
}

/// The processor's share per app, read from two process lists.
@Suite struct CPUUseTests {
    func row(_ pid: Int32, _ path: String, _ nanos: UInt64) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: 501, footprint: 0, cpuNanos: nanos)
    }
    let kind: (ProcessRow) -> (AppGroup, String) = { r in
        (Grouper.group(for: r, myUID: 501, isElectron: { _ in false }), Grouper.displayName(of: r.path))
    }

    /// A first read has nothing to compare with: no answer, never an idle 0.
    @Test func firstReadIsNil() {
        #expect(CPUUse.read([row(1, "/bin/x", 10)], previous: [:], interval: 5, cores: 10, kind: kind) == nil)
    }

    /// Chrome's helpers add up under Chrome; the share is of all 10 cores (Activity Monitor's 400 % = 40 % here).
    @Test func helpersAddUpUnderTheirAppAsAShareOfAllCores() throws {
        let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        let helper = "/Applications/Google Chrome.app/Contents/Frameworks/x/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/h"
        let s: UInt64 = 1_000_000_000
        let previous: [Int32: UInt64] = [1: 0, 2: 0, 3: 0]
        let rows = [row(1, chrome, 5 * s), row(2, helper, 15 * s), row(3, "/usr/local/bin/ffmpeg", 10 * s)]
        let r = try #require(CPUUse.read(rows, previous: previous, interval: 5, cores: 10, kind: kind))
        let top = try #require(r.top)
        #expect(top.name == "Google Chrome" && top.group == .browsers)
        #expect(abs(top.percent - 40) < 0.001)
        #expect(top.appPath == "/Applications/Google Chrome.app")
        #expect(r.spotlight == 0)
    }

    @Test func spotlightWorkersAreSummed() throws {
        let s: UInt64 = 1_000_000_000
        let w = "/System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared"
        // A simulator runtime's own indexer (seen on this Mac 2026-11-20) indexes the simulator, not the Mac.
        let sim = "/Library/Developer/CoreSimulator/Volumes/iOS/27.1.simruntime/Contents/Resources/RuntimeRoot" + w
        let rows = [row(1, w, 6 * s), row(2, w, 4 * s), row(3, "/System/Library/Frameworks/CoreSpotlight.framework/corespotlightd", 0),
                    row(4, sim, 30 * s)]
        let r = try #require(CPUUse.read(rows, previous: [1: 0, 2: 0, 3: 0, 4: 0], interval: 5, cores: 10, kind: kind))
        #expect(abs(r.spotlight - 20) < 0.001)
    }

    /// A pid reused since the last read starts below the old count: left out, not a huge wrapped number.
    @Test func reusedPidIsLeftOut() throws {
        let r = try #require(CPUUse.read([row(1, "/bin/x", 10)], previous: [1: 1_000_000], interval: 5, cores: 10, kind: kind))
        #expect(r.top == nil && r.seen == 0)
    }

    /// T206: a compiler that began and will end within seconds was in no pair of reads; the browser beside it was the biggest.
    @Test func whatWasBornSinceTheLastReadCountsWhole() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000), s: UInt64 = 1_000_000_000
        func born(_ pid: Int32, _ path: String, _ nanos: UInt64, ago: TimeInterval) -> ProcessRow {
            ProcessRow(pid: pid, path: path, uid: 501, footprint: 0, cpuNanos: nanos, started: now - ago)
        }
        let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        let rows = [born(1, chrome, 2 * s, ago: 3600), born(2, "/opt/homebrew/bin/ffmpeg", 20 * s, ago: 3), born(3, "/usr/local/bin/node", 5 * s, ago: 2),
                    born(4, "/usr/local/bin/old", 40 * s, ago: 60)]
        // Pid 3 was another process's before; pid 4 was not seen before and is older than the last read.
        let r = try #require(CPUUse.read(rows, previous: [1: s, 3: 900 * s], interval: 5, cores: 10, now: now, kind: kind))
        #expect(r.top?.name == "ffmpeg" && r.top?.percent == 40 && r.seen == 52)
    }

    func child(_ pid: Int32, of ppid: Int32, _ path: String, _ nanos: UInt64 = 0) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: 501, footprint: 0, ppid: ppid, cpuNanos: nanos)
    }
    func top(_ rows: [ProcessRow]) -> AppCPU? {
        CPUUse.read(rows, previous: Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, 0) }), interval: 5, cores: 10, kind: kind)?.top
    }

    /// T206: Xcode's compilers under `xcodebuild` in Terminal read "Xcode uses 80 %", with Xcode closed; Gradle on Android Studio's Java alike.
    @Test func aToolAnAppCarriesIsNamedByItselfUnlessTheAppRunsIt() {
        let developer = "/Applications/Xcode.app/Contents/Developer", swift = developer + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend"
        let tool = AppCPU(name: "swift-frontend", group: .xcode, percent: 80, holdsWork: true)
        #expect(top([child(10, of: 1, "/bin/zsh"), child(11, of: 10, developer + "/usr/bin/xcodebuild"), child(12, of: 11, swift, 40_000_000_000)]) == tool)
        let xcode = "/Applications/Xcode.app/Contents/MacOS/Xcode", service = "/Applications/Xcode.app/Contents/SharedFrameworks/SwiftBuild.framework/SWBBuildService"
        #expect(top([child(10, of: 1, xcode), child(11, of: 10, service), child(12, of: 11, swift, 40_000_000_000)])
                == AppCPU(name: "Xcode", group: .xcode, percent: 80, appPath: "/Applications/Xcode.app"), "built in Xcode")
        #expect(top([child(10, of: 1, "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java", 40_000_000_000)])
                == AppCPU(name: "java", group: .apps, percent: 80, holdsWork: true))
        #expect(top([child(10, of: 1, developer + "/Applications/Simulator.app/Contents/MacOS/Simulator", 40_000_000_000)])
                == AppCPU(name: "Simulator", group: .xcode, percent: 80, appPath: developer + "/Applications/Simulator.app"), "an app of its own")
    }

    /// T206: an editor with an agent or a command in its terminal is no app to quit; one with its own helpers, or an idle shell, is.
    @Test func anEditorWithACommandInItsTerminalHoldsWork() {
        let code = "/Applications/Cursor.app/Contents/MacOS/Cursor", helper = "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)"
        func holds(_ rest: [ProcessRow], nanos: UInt64 = 40_000_000_000) -> Bool? { top([child(10, of: 1, code, nanos), child(11, of: 10, helper)] + rest)?.holdsWork }
        #expect(holds([child(12, of: 11, "/bin/zsh"), child(13, of: 12, "/Users/x/.local/bin/claude")]) == true)
        #expect(holds([child(12, of: 11, "/bin/zsh"), child(13, of: 12, "/opt/homebrew/bin/npm"), child(14, of: 13, "/opt/homebrew/bin/node")]) == true)
        // T206: an editor's extension starts its agent without a shell; a language server beside it is the editor's own.
        #expect(holds([child(12, of: 11, "/Users/x/.vscode/extensions/anthropic.claude-code-2.1/resources/native-binary/claude")]) == true && holds([child(12, of: 11, "/opt/homebrew/bin/codex")]) == true)
        #expect(holds([child(12, of: 11, "/bin/zsh")]) == false && holds([child(12, of: 11, "/usr/local/bin/gopls")]) == false && holds([]) == false)
        #expect(holds([child(20, of: 1, "/bin/zsh"), child(21, of: 20, "/usr/local/bin/node")]) == false, "somebody else's terminal")
        #expect(holds([child(12, of: 11, "/bin/zsh"), child(13, of: 12, "/usr/local/bin/node")], nanos: 5_000_000_000) == false, "10 % is not named, so nobody asks")
    }
}
