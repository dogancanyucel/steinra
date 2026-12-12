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
        let hands = JobHands(pause: { $0 }, resume: { _ in }, slow: { _ in [] }, unslow: { _ in }, save: { _, _ in })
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
        jobs.observe(processes: world.processes, work: Self.rows(), readAt: Self.t0, reading: nil)
        jobs.conduct(pressure: .critical, on: true, now: Self.t0)
        // The newest started of the two gate jobs is the least needed; the session is never touched.
        #expect(world.log == ["slow 802,803"])
    }

    /// Laptop 2026-12-12: a session's `steinra mcp` had Windows' console host under it; the conhost read as the job the
    /// client started, and under red memory the conductor slowed and suspended it - another session's MCP console,
    /// frozen. Console plumbing under a client is never a gate job, so nothing eases it off.
    @Test func aClientsConsoleHostIsNoGateJobAndIsNeverEasedOff() {
        let tree = Self.tree + [Self.p(804, 800, "C:\\WINDOWS\\system32\\conhost.exe", 0, 100, 50, false)]
        let previous = Dictionary(uniqueKeysWithValues: tree.map { ($0.pid, $0.cpuNanos) })
        let rows = WinWork.find(tree, previous: previous, interval: 2, now: Self.t0,
                                cwd: { $0 == 2964 ? "C:\\work\\Engine" : nil }, gateNames: [701: "ue-render-shot-12", 802: "trellis"])
        #expect(!rows.contains { $0.pid == 804 }, "the conhost is the client's console, not a job")
        let world = WinJobsTests.World(tree)
        var jobs = WinJobs(ownPID: 99, hands: world.hands)
        jobs.observe(processes: world.processes, work: rows, readAt: Self.t0, reading: nil)
        jobs.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(world.log == ["slow 802,803"], "the newest real gate job, never the younger conhost")
    }

    @Test func theOrderCountsTheGatesLoadingJobsAsTaken() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        let room = WinJobsTests.room(6)
        _ = WinJobsTests.look(&j, w, at: 0, room)
        j.add(w.key(10), now: Self.t0, reading: room)
        j.gateLoading = [Gate.Loading(need: 5 << 30, gpu: false)]
        j.add(w.key(20), now: Self.t0, reading: room)
        #expect(j.held[w.key(20)] != nil, "6 GB free less the gate job's 5 GB still loading is under the margin: no room for #2")
        j.gateLoading = []
        _ = WinJobsTests.look(&j, w, at: 2, room)
        #expect(j.held.isEmpty, "loaded: the room is there again")
        #expect(j.order.isRunning(w.key(20)), "loaded: the room is there again")
    }
}
