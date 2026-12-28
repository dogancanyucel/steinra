import Foundation
import Testing
@testable import PulseCore

/// My jobs on Windows, part 4 (T51): an agent's job through the gate (`steinra.exe run`, MCP's run_job) is one row, named
/// as the agent named it, that never joins the run order; its waiting client is never a row and never paused with the
/// session above it; the conductor eases gate jobs off with the rest, and the order counts their loading memory.
@Suite struct WinGateJobsTests {
    static let t0 = WinWorkTests.t0
    static let steinra = "C:\\Users\\me\\.local\\bin\\steinra.exe"
    static let p = WinWorkTests.p

    /// A Claude Code session -> its bash -> `steinra run` (granted) -> `bash -lc` -> Blender rendering; a second
    /// `steinra run` still waiting; and through MCP: the session -> `steinra mcp` -> `steinra run` -> `bash -lc` -> python.
    static let tree: [WinProcess] = [
        p(2964, 11564, WinWorkTests.code, 3000, 100, 3000, false),
        p(13584, 2964, WinWorkTests.bash, 0, 100, 700, false),
        p(700, 13584, steinra, 0, 100, 300, false),
        p(701, 700, WinWorkTests.bash, 0, 100, 299, false),
        p(702, 701, WinWorkTests.blender, 0, 900, 298, false),
        p(710, 13584, steinra, 0, 100, 200, false),
        p(800, 2964, steinra, 0, 100, 900, false),
        p(801, 800, steinra, 0, 100, 100, false),
        p(802, 801, WinWorkTests.bash, 0, 100, 99, false),
        p(803, 802, "C:\\Python313\\python.exe", 0, 400, 98, false),
    ]

    /// The trees' numbers read as megabytes: red memory leaves a job that holds next to nothing alone (T285).
    static func inMB(_ rows: [WorkItem]) -> [WorkItem] { rows.map { var r = $0; r.bytes <<= 20; return r } }

    static func rows() -> [WorkItem] {
        let previous = Dictionary(uniqueKeysWithValues: tree.map { ($0.pid, $0.cpuNanos) })
        let now = tree.map { q -> WinProcess in
            var q = q
            if q.pid == 702 { q.cpuNanos += UInt64(4e9) }  // Blender at 200 % of a core over the 2 s
            return q
        }
        return WinWork.find(now, previous: previous, interval: 2, now: t0, cwd: { $0 == 2964 ? "C:\\work\\Engine" : nil },
                            gateNames: [701: "ue-render-shot-12", 802: "trellis"])
    }

    /// T189, seen live 2026-12-19 21:26: cairn's `steinra run --name cairn-app-some -- .../gradlew.bat` job stood as a
    /// "cmd" row (Windows starts a batch file as cmd.exe) between its client starting it and the gate's state naming its
    /// pid. The client's own `--name` names it meanwhile; the gate's name wins once it is there.
    @Test func aGateJobIsNamedByItsClientBeforeTheGateNamesItsPid() throws {
        let tree = [Self.p(2964, 11564, WinWorkTests.code, 3000, 100, 3000, false),
                    Self.p(13584, 2964, WinWorkTests.bash, 0, 100, 700, false),
                    Self.p(900, 13584, Self.steinra, 0, 100, 60, false),
                    Self.p(901, 900, "C:\\WINDOWS\\system32\\cmd.exe", 0, 100, 59, false)]
        let client = [Self.steinra, "run", "--name", "cairn-app-some", "--ram", "1", "--",
                      "C:/Users/me/Desktop/cairn-w11/Cairn/W11Os/gradlew.bat", "test", "--name", "inner"]
        func name(_ gateNames: [Int32: String], _ args: [String]?) -> String? {
            WinWork.find(tree, previous: [:], interval: 0, now: Self.t0, cwd: { _ in nil }, arguments: { $0 == 900 ? args : nil },
                         gateNames: gateNames).first { $0.pid == 901 && $0.viaGate }?.name
        }
        #expect(name([:], client) == "cairn-app-some")
        #expect(name([901: "from-the-gate"], client) == "from-the-gate")
        #expect(name([:], nil) == "cmd", "arguments unread: the program's name, as before")
        #expect(ActiveWork.gateJobName([Self.steinra, "run", "--ram", "1", "--", "tool", "--name", "x"]) == nil, "the command's own --name")
        #expect(ActiveWork.gateJobName([Self.steinra, "mcp"]) == nil)
        #expect(ActiveWork.gateJobName([Self.steinra, "run", "--name"]) == nil)
    }

    @Test func aGateJobIsOneRowNamedByItsAgentAndItsClientsAreNone() throws {
        let items = Self.rows()
        let gate = items.filter(\.viaGate)
        #expect(gate.map(\.pid) == [701, 802], "the clients' children, nothing deeper and no client")
        let render = try #require(gate.first { $0.pid == 701 })
        #expect(render.kind == .render, "Blender renders below its bash -lc root")
        #expect(render.name == "ue-render-shot-12")
        #expect(render.detail == "Claude Code · Engine")
        #expect(render.session == 2964)
        let model = try #require(gate.first { $0.pid == 802 })
        #expect(model.kind == .command)
        #expect(model.name == "trellis")
        #expect(model.detail == "Claude Code · Engine")
        #expect(gate.filter(\.joinsOrder).isEmpty, "the gate queues them, never the run order too")
        let listed = Set(items.map(\.pid))
        #expect(listed.isDisjoint(with: [700, 702, 710, 800, 801, 803]))
    }

    @Test func aSessionsPauseNeverReachesAGateClientOrItsJob() throws {
        let items = Self.rows()
        let hands = JobHands(pause: { $0 }, resume: { _ in }, slow: { _ in [] }, unslow: { _ in }, save: { _, _ in true })
        var jobs = WinJobs(ownPID: 99, hands: hands)
        jobs.observe(processes: Self.tree, work: items, readAt: Self.t0, reading: nil)
        let session = try #require(items.first { $0.kind == .claudeSession })
        let members = Set(jobs.members(of: session.key).map(\.pid))
        #expect(members == [2964, 13584], "the session and its shell; no client, no gate job")
        #expect(Set(jobs.members(of: JobKey(pid: 701, started: Self.t0 - 299)).map(\.pid)) == [701, 702])
    }

    @Test func theConductorEasesAGateJobOffUnderRedMemory() {
        let world = WinJobsTests.World(Self.tree)
        var jobs = WinJobs(ownPID: 99, hands: world.hands)
        jobs.observe(processes: world.processes, work: Self.inMB(Self.rows()), readAt: Self.t0, reading: nil)
        jobs.conduct(pressure: .critical, on: true, now: Self.t0)
        // The newest started of the two gate jobs is the least needed; the session is never touched.
        #expect(world.log == ["slow 802,803"])
    }

    /// Laptop 2026-12-12: a session's `steinra mcp` had Windows' console host under it; the conhost read as the job the
    /// client started, and under red memory the conductor slowed and suspended it - another session's MCP console,
    /// frozen. Console plumbing under a client is never a gate job, so nothing eases it off.
    @Test func aClientsConsoleHostIsNoGateJobAndIsNeverEasedOff() {
        let tree = Self.tree + [Self.p(804, 800, "C:\\WINDOWS\\system32\\conhost.exe", 0, 400, 50, false)]
        let previous = Dictionary(uniqueKeysWithValues: tree.map { ($0.pid, $0.cpuNanos) })
        let rows = WinWork.find(tree, previous: previous, interval: 2, now: Self.t0,
                                cwd: { $0 == 2964 ? "C:\\work\\Engine" : nil }, gateNames: [701: "ue-render-shot-12", 802: "trellis"])
        #expect(!rows.contains { $0.pid == 804 }, "the conhost is the client's console, not a job")
        let world = WinJobsTests.World(tree)
        var jobs = WinJobs(ownPID: 99, hands: world.hands)
        jobs.observe(processes: world.processes, work: Self.inMB(rows), readAt: Self.t0, reading: nil)
        jobs.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(world.log == ["slow 802,803"], "the newest real gate job, never the younger conhost")
    }

    /// Laptop 2026-12-12 (T123): `steinra run --name 122 -- bash -c 'exec ./batch.sh'`; Blender's parent was a Git Bash
    /// shell that had ended, so Blender was a render row of its own: the conductor suspended it while job 122 read as
    /// running. The job object lists Blender in job 122, so it is that job's - no row of its own, paused with it.
    static let brokenChain: [WinProcess] = [
        p(2964, 11564, WinWorkTests.code, 3000, 100, 3000, false),
        p(13584, 2964, WinWorkTests.bash, 0, 100, 700, false),
        p(700, 13584, steinra, 0, 100, 300, false),
        p(701, 700, WinWorkTests.bash, 0, 100, 299, false),
        p(905, 904, WinWorkTests.blender, 0, 3900, 298, false),  // 904: the ended bash, not listed
        // An older gate job, so 122 is the least needed one the conductor eases off first.
        p(710, 13584, steinra, 0, 100, 600, false),
        p(711, 710, WinWorkTests.bash, 0, 400, 599, false),
    ]

    static func brokenRows(members: [Int32: Set<Int32>]) -> [WorkItem] {
        let previous = Dictionary(uniqueKeysWithValues: brokenChain.map { ($0.pid, $0.cpuNanos) })
        let now = brokenChain.map { q -> WinProcess in
            var q = q
            if q.pid == 905 { q.cpuNanos += UInt64(4e9) }
            return q
        }
        return WinWork.find(now, previous: previous, interval: 2, now: t0, cwd: { $0 == 2964 ? "C:\\work\\Engine" : nil },
                            gateNames: [701: "122", 711: "older"], gateMembers: members)
    }

    /// T205: with the memory calm and the laptop hot, the conductor eases off the job that makes the heat: the gate's render, seen at 0 %, never was it.
    @Test func heatEasesOffTheGateJobThatMakesIt() {
        let members: [Int32: Set<Int32>] = [701: [701, 905]]
        let world = WinJobsTests.World(Self.brokenChain)
        var jobs = WinJobs(ownPID: 99, hands: world.hands)
        jobs.gateMembers = members
        jobs.observe(processes: world.processes, work: Self.brokenRows(members: members), readAt: Self.t0, reading: nil)
        for s in stride(from: 0.0, through: 120, by: 5) { jobs.conduct(pressure: .normal, heat: Heat.hotAt, on: true, now: Self.t0 + s) }
        #expect(world.log.first == "slow 701,905", "\(world.log)")
    }

    /// T277, measured on 2026-12-24: `kit-hook-suite` started 200 programs a second and used 390 to 520 % by its job object's account; the processes two reads saw, 3 to 9 %. Its row said that,
    /// and on a hot laptop the job beside it was eased off.
    @Test func aGateJobOfShortProgramsIsCountedByItsJobObject() throws {
        func rows(_ use: [Int32: Double]) -> [WorkItem] {
            WinWork.find(Self.brokenChain, previous: Dictionary(uniqueKeysWithValues: Self.brokenChain.map { ($0.pid, $0.cpuNanos) }), interval: 2, now: Self.t0, cwd: { _ in nil },
                         gateNames: [701: "suite", 711: "older"], gateMembers: [701: [701, 905], 711: [711]], gateUse: use)
        }
        #expect(rows([711: 512]).first { $0.pid == 711 }?.cpuPercent == 512 && rows([711: 512]).first { $0.pid == 701 }?.cpuPercent == 0, "without an account by its processes, as before")
        let world = WinJobsTests.World(Self.brokenChain)
        var jobs = WinJobs(ownPID: 99, hands: world.hands)
        jobs.gateMembers = [701: [701, 905], 711: [711]]
        jobs.observe(processes: world.processes, work: rows([701: 60, 711: 512]), readAt: Self.t0, reading: nil)
        jobs.conduct(pressure: .normal, heat: Heat.hotAt, on: true, now: Self.t0)
        #expect(world.log == ["slow 711"], "the one that makes the heat: \(world.log)")
    }

    /// A job asked inside another stands in both accounts: once in its own row, and with the one around it where that one is asked whether it works at all.
    @Test func aJobAskedInsideAnotherIsCountedInItsOwnRowAlone() {
        func job(_ pid: Int32, _ seconds: Double) -> WinProcess { WinProcess(pid: pid, ppid: 0, path: "", cpuNanos: UInt64(seconds * 1e9), started: Self.t0) }
        let members: [Int32: Set<Int32>] = [10: [10, 11, 20, 21, 30], 20: [20, 21, 30], 30: [30], 40: [40]]
        let now = [job(10, 110), job(20, 58), job(30, 9), job(40, 5)], previous: [Int32: UInt64] = [10: 100_000_000_000, 20: 50_000_000_000, 30: 7_000_000_000, 40: 6_000_000_000]
        let use = GateJobObject.use(now, previous: previous, interval: 2, now: Self.t0 + 600, members: members)
        #expect(use.whole == [10: 500, 20: 400, 30: 100], "one whose account went back is another's by now: \(use)")
        #expect(use.own == [10: 100, 20: 300, 30: 100], "\(use)")
        for gap in [0, -3, ActiveWork.maxInterval + 1] {
            #expect(GateJobObject.use(now, previous: previous, interval: gap, now: Self.t0 + 600, members: members).whole.isEmpty, "\(gap) s say nothing of now")
        }
        // Seen for the first time: one that began a moment ago by its life so far, one that has run for long by nothing yet.
        func first(_ age: TimeInterval) -> Double? { GateJobObject.use([job(40, 5)], previous: [:], interval: 2, now: Self.t0 + age, members: members).whole[40] }
        #expect(first(10) == 50 && first(ActiveWork.maxInterval + 1) == nil && first(0.2) == nil && first(-30) == nil)
    }

    @Test func aGateJobOwnsItsProcessWhoseParentChainBroke() throws {
        let members: [Int32: Set<Int32>] = [701: [701, 905]]
        let rows = Self.brokenRows(members: members)
        #expect(!rows.contains { $0.pid == 905 }, "Blender is job 122's, not a render of its own")
        let job = try #require(rows.first { $0.pid == 701 })
        #expect(job.kind == .render && job.name == "122")
        // T205: the row counts what its buttons reach, the Blender beyond the broken chain too; its shell alone read 0 % and 100 bytes.
        #expect(job.bytes == 4000 && job.cpuPercent == 200)
        let world = WinJobsTests.World(Self.brokenChain)
        var jobs = WinJobs(ownPID: 99, hands: world.hands)
        jobs.gateMembers = members
        jobs.observe(processes: world.processes, work: Self.inMB(rows), readAt: Self.t0, reading: nil)
        #expect(Set(jobs.members(of: job.key).map(\.pid)) == [701, 905])
        jobs.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(world.log == ["slow 701,905"], "the job and its Blender together, as one")
    }

    @Test func aJobObjectNeverHandsOneJobAnotherRowsProcesses() {
        // A nested `steinra run` inside job 701 puts its own job 802 in both job objects: 802's processes stay its own.
        let tree = Self.brokenChain + [Self.p(801, 701, Self.steinra, 0, 100, 200, false),
                                       Self.p(802, 801, WinWorkTests.bash, 0, 100, 199, false)]
        let members: [Int32: Set<Int32>] = [701: [701, 905, 801, 802], 802: [802]]
        let world = WinJobsTests.World(tree)
        var jobs = WinJobs(ownPID: 99, hands: world.hands)
        jobs.gateMembers = members
        let previous = Dictionary(uniqueKeysWithValues: tree.map { ($0.pid, $0.cpuNanos) })
        let rows = WinWork.find(tree, previous: previous, interval: 2, now: Self.t0, cwd: { _ in nil },
                                gateNames: [701: "122", 802: "inner"], gateMembers: members)
        jobs.observe(processes: world.processes, work: rows, readAt: Self.t0, reading: nil)
        let outer = JobKey(pid: 701, started: Self.t0 - 299)
        #expect(Set(jobs.members(of: outer).map(\.pid)) == [701, 905], "no client, no inner job")
        #expect(rows.first { $0.pid == 701 }?.bytes == 4000 && rows.first { $0.pid == 802 }?.bytes == 100, "nor counted in the outer row")
        // T205: an inner job's render does not make the script around it a second one.
        let inner = Self.brokenChain.filter { $0.pid != 905 } + [Self.p(801, 701, Self.steinra, 0, 100, 200, false), Self.p(802, 801, WinWorkTests.bash, 0, 100, 199, false),
                                                                Self.p(803, 802, WinWorkTests.blender, 4_000_000_000, 100, 198, false)]
        let kinds = WinWork.find(inner, previous: Dictionary(uniqueKeysWithValues: inner.map { ($0.pid, 0) }), interval: 2, now: Self.t0, cwd: { _ in nil },
                                 gateNames: [701: "122", 802: "inner"], gateMembers: [701: [701, 801, 802, 803], 802: [802, 803]])
        #expect(kinds.first { $0.pid == 701 }?.kind == .command && kinds.first { $0.pid == 802 }?.kind == .render)
    }

    /// T173: a nested `steinra run` puts its job's processes in both job objects; each belongs to the innermost job,
    /// whatever order the dictionary walks them in (before, a coin toss per pid: the GPU use of an inner render could
    /// count for the outer job). Many pid sets, so the old hash-order pick cannot pass by luck.
    @Test func aProcessInNestedGateJobsBelongsToTheInnermost() {
        for base in stride(from: Int32(100), to: 2100, by: 100) {
            let outer = base, middle = base + 10, inner = base + 20
            let members: [Int32: Set<Int32>] = [
                outer: [outer, base + 1, middle, base + 11, inner, base + 21, base + 22],
                middle: [middle, base + 11, inner, base + 21, base + 22],
                inner: [inner, base + 21, base + 22],
            ]
            let roots = GateJobObject.roots(members)
            #expect(roots[base + 1] == outer && roots[middle] == outer)
            #expect(roots[base + 11] == middle && roots[inner] == middle)
            #expect(roots[base + 21] == inner && roots[base + 22] == inner)
            #expect(roots[outer] == nil, "a root has no root of its own")
        }
    }

    @Test func aGPUUserWhoseChainBrokeCountsForItsJob() {
        let parent = GateJobObject.parent({ $0 == 701 ? 700 : nil }, members: [701: [701, 905]])
        #expect(parent(905) == 701)
        #expect(parent(701) == 700, "the root itself keeps its real parent")
        #expect(GPUUse.seen(jobs: ["job-122": 701], reading: GPUHolders.Reading(at: Self.t0, gpuNanos: [905: GPUUse.seenAfter], names: [:]),
                            parent: parent) == ["job-122"])
        #expect(GateJobObject.name(pid: 701) == "Local\\Steinra-gate-job-701")
    }

    @Test func theGateAndSteinraNameTheJobObjectTheSameWay() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let gate = try String(contentsOf: root.appendingPathComponent("Sources/PulseGateWin/GateWin.swift"), encoding: .utf8)
        let probe = try String(contentsOf: root.appendingPathComponent("Sources/PulseWinProbes/WorkProbe.swift"), encoding: .utf8)
        #expect(gate.contains("withWide(GateJobObject.name(pid: Int32(bitPattern: started.dwProcessId))) { CreateJobObjectW(nil, $0) }"))
        #expect(gate.contains("GetLastError() == DWORD(ERROR_ALREADY_EXISTS)"))
        #expect(probe.contains("withWide(GateJobObject.name(pid: pid), { OpenJobObjectW(DWORD(0x0004), false, $0) })"))
    }

    @Test func theOrderCountsTheGatesLoadingJobsAsTaken() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        let room = WinJobsTests.room(6)
        _ = WinJobsTests.look(&j, w, at: 0, room)
        j.add(w.key(10), now: Self.t0, reading: room)
        j.gateLoading = [Gate.Loading(need: 11 << 29, gpu: false)]
        j.add(w.key(20), now: Self.t0, reading: room)
        #expect(j.held[w.key(20)] != nil, "6 GB free less the gate job's 5.5 GB still loading is under the margin: no room for #2")
        j.gateLoading = []
        _ = WinJobsTests.look(&j, w, at: 2, room)
        #expect(j.held.isEmpty, "loaded: the room is there again")
        #expect(j.order.isRunning(w.key(20)), "loaded: the room is there again")
    }
}
