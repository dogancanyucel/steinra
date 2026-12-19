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

    /// A parent lookup in which a job's member leads straight to its job's root when the chain cannot (T117's GPU
    /// users traced up to their gate job, `GPUUse.seen`).
    public static func parent(_ base: @escaping (Int32) -> Int32?, members: [Int32: Set<Int32>]) -> (Int32) -> Int32? {
        let rootOf = roots(members)
        return { pid in rootOf[pid] ?? base(pid) }
    }
}
