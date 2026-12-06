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
        #expect(r.top == nil)
    }
}
