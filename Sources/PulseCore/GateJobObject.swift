import Foundation

/// The Windows job object a gate job runs in (T123): `steinra run` names it after the job's own process, and Steinra
/// reads its members by that name. A process stays in its job when the process between it and the job's root ends,
/// which Git Bash's shells do (laptop 2026-12-12: a Blender under `./batch.sh` had a gone bash for its parent), so the
/// job object, not the parent chain, says which processes are the job's.
public enum GateJobObject {
    /// One name per running job: a job's root pid is unique while it runs, and the name dies with the job object.
    public static func name(pid: Int32) -> String { "Local\\Steinra-gate-job-\(pid)" }

    /// Each member's job root, from each root's members (the root included or not). A nested `steinra run` puts its
    /// processes in both job objects: each goes to the innermost job, the one with the fewest members (an inner job's
    /// members are a subset of the outer's), the lower root pid on a tie - never the dictionary's hash order (T173).
    public static func roots(_ members: [Int32: Set<Int32>]) -> [Int32: Int32] {
        var out: [Int32: Int32] = [:]
        func inner(_ a: Int32, than b: Int32) -> Bool {
            let (x, y) = (members[a]?.count ?? 0, members[b]?.count ?? 0)
            return x != y ? x < y : a < b
        }
        for (root, pids) in members {
            for pid in pids where pid != root {
                if let held = out[pid], !inner(root, than: held) { continue }
                out[pid] = root
            }
        }
        return out
    }

    /// What each running gate job used of the processor since the read before, in percent of one core, by Windows' own account of its job object, which counts what has ended in it too.
    /// By the processes that two reads see, a suite that starts 200 short ones a second read as 3 to 9 % while it used 390 to 520 (T277, 2026-12-24): its row said so, no job waited its
    /// turn behind it, and on a hot laptop another one was eased off for it.
    /// - jobs: each job's own process, with the account as its time (`WorkProbe.gateJobCPU`). - previous, interval: of these, as `CPUBaseline` gives them. One that is not in it and began
    ///   a moment ago is judged over its life so far: by its processes its row said 19 % for its first five seconds, where it used a whole core (seen live, build 1931).
    /// Returns - whole: with the jobs asked inside it (`steinra run` in a suite), which stand in its account; - own: without them, for they have rows of their own.
    public static func use(_ jobs: [WinProcess], previous: [Int32: UInt64], interval: TimeInterval, now: Date,
                           members: [Int32: Set<Int32>]) -> (whole: [Int32: Double], own: [Int32: Double]) {
        guard interval > 0, interval <= ActiveWork.maxInterval else { return ([:], [:]) }
        let whole = jobs.reduce(into: [Int32: Double]()) { out, job in
            if let before = previous[job.pid] {
                if job.cpuNanos >= before { out[job.pid] = Double(job.cpuNanos - before) / (interval * 1e9) * 100 }
            } else if let age = job.started.map({ now.timeIntervalSince($0) }), age >= 1, age <= ActiveWork.maxInterval {
                out[job.pid] = Double(job.cpuNanos) / (age * 1e9) * 100
            }
        }
        let around = roots(members)
        var own = whole
        for (job, percent) in whole { if let outer = around[job], let its = own[outer] { own[outer] = max(0, its - percent) } }
        return (whole, own)
    }

    /// A parent lookup in which a job's member leads straight to its job's root when the chain cannot (T117's GPU
    /// users traced up to their gate job, `GPUUse.seen`).
    public static func parent(_ base: @escaping (Int32) -> Int32?, members: [Int32: Set<Int32>]) -> (Int32) -> Int32? {
        let rootOf = roots(members)
        return { pid in rootOf[pid] ?? base(pid) }
    }
}
