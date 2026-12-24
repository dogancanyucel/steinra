import Foundation

/// T102 (owner, 2026-12-06): My jobs drawn from made-up rows, for the README and launch pictures. The live page always
/// names the owner's own projects and Claude sessions — the agent taking the picture is one of them — so no quiet
/// moment gives a clean one. Only `--demo-jobs` turns it on, and only what My jobs shows is swapped: the gate, the
/// conductor and the run order keep working on the real Mac meanwhile.
public enum DemoJobs {
    public static let argument = "--demo-jobs"

    /// The process's own arguments, its path first: the path is never read as a flag.
    public static func isOn(_ arguments: [String]) -> Bool { arguments.dropFirst().contains(argument) }

    /// Process ids neither system hands out, so Pause or Stop pressed on a demo row reaches no process: above macOS's
    /// highest (99,998) and odd, where Windows hands out only multiples of 4 (100,004 would have been one).
    public static func pid(_ index: Int32) -> Int32 { 100_001 + 2 * index }

    /// An agent's render that waits at the gate for memory, as `steinra run --name blender-shot-12 --ram 12 --gpu`
    /// would on a Mac with 10.3 GB free.
    public static func waiting() -> [GateState.Waiting] {
        let gb: UInt64 = 1 << 30
        let need = 12 * gb, startsAt = Gate.wanted(need: need, totalRAM: 32 * gb)
        return [GateState.Waiting(id: "demo-blender-shot-12", name: "blender-shot-12", place: 1,
                                  wait: .memory(need: need, available: 10 * gb + 3 * gb / 10, startsAt: startsAt),
                                  need: need, startsAt: startsAt, client: pid(4))]
    }

    /// The agent's job the gate let run.
    public static func gateRunning(now: Date) -> [GateState.Job] {
        [GateState.Job(id: "demo-sdxl-batch", name: "sdxl-batch", pid: pid(0), gpu: true, needRAM: 6 << 30,
                       grantedAt: now.addingTimeInterval(-7 * 60), paused: false)]
    }

    /// The rows under the gate's: the running gate job, two Claude Code sessions and the Claude app.
    public static func work(now: Date) -> [WorkItem] {
        [WorkItem(kind: .command, name: "sdxl-batch", detail: "Claude Code · my-app", cpuPercent: 96, bytes: 6_200_000_000,  // not words: a product name and demo names
                  started: now.addingTimeInterval(-7 * 60), pid: pid(0), session: pid(1), owner: JobOwner(name: "my-app", chat: pid(1)), viaGate: true),
         WorkItem(kind: .claudeSession, name: "Claude Code", detail: "my-app", cpuPercent: 2, bytes: 310_000_000,  // not words: a product name and demo names
                  started: now.addingTimeInterval(-2 * 3600), pid: pid(1)),
         WorkItem(kind: .claudeSession, name: "Claude Code", detail: "renders", cpuPercent: 1, bytes: 280_000_000,  // not words: a product name and demo names
                  started: now.addingTimeInterval(-50 * 60), pid: pid(2)),
         WorkItem(kind: .claudeApp, name: "Claude", detail: "", cpuPercent: 9, bytes: 1_900_000_000,
                  started: now.addingTimeInterval(-5 * 3600), pid: pid(3))]
    }

    /// The sessions' states: one runs the gate's job, the other works while its render waits (an idle one has no row).
    public static func sessions(now: Date) -> [Int32: SessionActivity.State] {
        [pid(1): .working, pid(2): .working]
    }

    /// The Mac's page of cards (T226): the rows above with their owners and earlier runs, a third session that waits for him while its render works, one with a
    /// command, two that run nothing, and a copy in a Terminal tab. `--demo-jobs` shows it, and `--label-selftest` draws it into a picture.
    /// - first: the first session's project is put first.
    /// - waitsFor: whom a job stands behind in a made-up order.
    public static func page(now: Date, first: Bool = false, waitsFor: @escaping (JobKey) -> String? = { _ in nil }) -> (cards: JobCards, times: JobTimes) {
        func ago(_ s: Double) -> Date { now.addingTimeInterval(-s) }
        func session(_ n: Int32, _ name: String) -> WorkItem {
            WorkItem(kind: .claudeSession, name: "Claude Code", detail: name, cpuPercent: 1, bytes: 290_000_000, started: ago(9_000), pid: pid(n))  // not words: a product name
        }
        func command(_ n: Int32, _ name: String, _ owner: JobOwner?, from: String = "", cpu: Double, bytes: UInt64, ran: Double) -> WorkItem {
            WorkItem(kind: .command, name: name, detail: from, cpuPercent: cpu, bytes: bytes, started: ago(ran), pid: pid(n), owner: owner)
        }
        let film = JobOwner(name: "short-film", chat: pid(5)), editor = JobOwner(name: "editor", chat: pid(6))
        var work = Self.work(now: now) + [session(5, "short-film"), session(6, "editor"), session(7, "website"), session(8, "notes"),
                                          command(10, "test-all", editor, cpu: 85, bytes: 1_070_000_000, ran: 1_560), command(11, "rsync", nil, from: "Terminal", cpu: 3, bytes: 42_000_000, ran: 720)]
        for i in work.indices where work[i].kind == .claudeSession { work[i].folder = "/" + work[i].detail }
        var owners = JobOwners()
        owners.take([(pid(4), JobOwner(name: "renders", chat: pid(2))), (pid(12), film)].map { .init(key: JobKey(pid: $0, started: now), name: $1.name, isAbove: true, owner: $1) })
        let render = RenderState(text: "name=scene-4\nengine=blender\npreset=final\nframes=325\npid=\(pid(12))\nstart=\(ago(1_208).timeIntervalSince1970)\n").map { RenderRun(state: $0, framesDone: 66) }
        let granted = gateRunning(now: now)
        let past = PastRuns([("sdxl-batch", 1_260.0), ("blender-shot-12", 540.0)].flatMap { name, seconds in
            (0..<PastRuns.fewest).map { _ in JobRun(name: name, folder: "", seconds: seconds, exit: 0, ended: now) }
        })
        let states: [Int32: SessionActivity.State] = [pid(5): .idle(since: ago(20_000)), pid(6): .working, pid(7): .idle(since: ago(900)), pid(8): .idle(since: ago(900))]
        let cards = JobCards(work: work, states: sessions(now: now).merging(states) { a, _ in a }, waiting: waiting(), granted: granted, renders: render.map { [$0] } ?? [],
                             uses: [pid(12): .init(cpuPercent: 343, bytes: 8_600_000_000)], owners: owners, projects: work.compactMap(\.folder), first: first ? FirstProject(folder: "/my-app", now: now) : nil,
                             now: now, isPaused: { _ in false }, isQueued: { waitsFor($0) != nil }, waitsFor: waitsFor)
        return (cards, JobTimes(past: past, granted: granted, now: now))
    }
}
