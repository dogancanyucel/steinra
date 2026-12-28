import Foundation
import Testing
@testable import PulseCore

/// T338, the Mac's T334 on Windows: what holds memory without having asked at the gate, by Windows' own walks.
@Suite struct WinOutsideTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000), gb: UInt64 = 1 << 30

    /// 10 a script, 11 its `steinra run`, 12 the job, whose parent has ended, and 13 under it; 14 one of the job's that Git Bash left without a parent. 20 an emulator a chat started beside the line,
    /// 21 its helper, 30 a build of half a gigabyte.
    static func jobs(running: Bool = true) -> WinJobs {
        var jobs = WinJobs(ownPID: 1, hands: .none)
        jobs.gateMembers = running ? [12: [12, 13, 14]] : [:]
        jobs.gate = GateState(time: t0, availableRAM: 3 * gb, pressure: .normal, gpuBusy: 4, waiting: [],
                              running: running ? [.init(id: "a", name: "suite", pid: 12, gpu: false, needRAM: 4 * gb, grantedAt: t0, paused: false, client: 11)] : [])
        let parents: [(Int32, Int32)] = [(10, 0), (11, 10), (12, 0), (13, 12), (14, 0), (20, 0), (21, 20), (30, 0)]
        func item(_ pid: Int32, _ held: UInt64, viaGate: Bool = false, detail: String = "") -> WorkItem {
            WorkItem(kind: .command, name: "p\(pid)", detail: detail, cpuPercent: nil, bytes: held, started: t0 + Double(pid), pid: pid, viaGate: viaGate)
        }
        _ = jobs.observe(processes: parents.map { WinProcess(pid: $0.0, ppid: $0.1, path: "C:\\Tools\\p\($0.0).exe", cpuNanos: 0, bytes: 1, started: t0 + Double($0.0)) },
                         work: [item(10, 2 * gb), item(12, 3 * gb, viaGate: running), item(13, 2 * gb), item(14, 2 * gb), item(20, 4 * gb, detail: "Claude Code · Cairn"), item(30, gb / 2)],
                         readAt: t0, reading: nil)
        return jobs
    }

    @Test func aGateJobItsScriptAndWhatGitBashLeftAreNotOutside() {
        #expect(Self.jobs().outside() == [.init(name: "p20", bytes: 4 * Self.gb, of: "Claude Code · Cairn")])
        #expect(Self.jobs(running: false).outside().map(\.name) == ["p20", "p12", "p10", "p13", "p14"], "with no job of the gate's all of them never asked")
    }

    /// The Mac's T341: in the look that lets a job run its own process is not known yet, and the script around it is told by its `steinra run`.
    @Test func aJobJustLetRunIsKnownByItsCommand() {
        var jobs = Self.jobs()
        jobs.gate?.running[0].pid = nil
        jobs.gateMembers = [:]
        #expect(!jobs.outside().contains { $0.name == "p10" } && jobs.outside().contains { $0.name == "p20" })
    }

    /// Asked only for a job that waits for memory (`GateDesk.look`), and never told by an old list.
    @Test func theLaptopsKeeperHandsItOver() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keeper = try String(contentsOf: root.appendingPathComponent("Sources/PulseWin/GateKeeper.swift"), encoding: .utf8)
        #expect(keeper.contains("outside: { isFresh ? jobControl.outside() : [] }, app: gateApp,\n"))
        #expect(keeper.contains("    let isFresh = jobReadAt.map { $0.isWithin(gateRenderReadAge, of: Date()) } ?? false\n    let makers = isFresh ? jobHeatMakers : []\n"))
    }
}
