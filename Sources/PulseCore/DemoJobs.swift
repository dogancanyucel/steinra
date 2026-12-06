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
                                  need: need, startsAt: startsAt)]
    }

    /// The agent's job the gate let run.
    public static func gateRunning(now: Date) -> [GateState.Job] {
        [GateState.Job(id: "demo-sdxl-batch", name: "sdxl-batch", pid: pid(0), gpu: true, needRAM: 6 << 30,
                       grantedAt: now.addingTimeInterval(-7 * 60), paused: false)]
    }

    /// The rows under the gate's: the running gate job, two Claude Code sessions and the Claude app.
    public static func work(now: Date) -> [WorkItem] {
        [WorkItem(kind: .command, name: "sdxl-batch", detail: "Claude Code · my-app", cpuPercent: 96, bytes: 6_200_000_000,  // not words: a product name and demo names
                  started: now.addingTimeInterval(-7 * 60), pid: pid(0), viaGate: true),
         WorkItem(kind: .claudeSession, name: "Claude Code", detail: "my-app", cpuPercent: 2, bytes: 310_000_000,  // not words: a product name and demo names
                  started: now.addingTimeInterval(-2 * 3600), pid: pid(1)),
         WorkItem(kind: .claudeSession, name: "Claude Code", detail: "renders", cpuPercent: 1, bytes: 280_000_000,  // not words: a product name and demo names
                  started: now.addingTimeInterval(-50 * 60), pid: pid(2)),
         WorkItem(kind: .claudeApp, name: "Claude", detail: "", cpuPercent: 9, bytes: 1_900_000_000,
                  started: now.addingTimeInterval(-5 * 3600), pid: pid(3))]
    }

    /// The sessions' states: the one that runs the job works, the other waits for the gate's render.
    public static func sessions(now: Date) -> [Int32: SessionActivity.State] {
        [pid(1): .working, pid(2): .idle(since: now.addingTimeInterval(-3 * 60))]
    }
}
