import Foundation

/// The most memory each of the gate's running jobs has held, its whole tree at one look (T271; owner, 2026-12-24: too much goes to swap). An agent's `--ram` is a guess: a film's
/// render asked 6 GB and held 14 in the windows it draws with, and the gate let others in beside it as if it held six. What macOS's own helpers hold for a job (its video decoder,
/// 10.6 GB that morning) stands under launchd and is counted with it (`JobHelpers`). A simulator it works on stands there too and is: a test that had opened one of 3 GB was told to ask for 0.5
/// the next time (T272). It is counted open before or not, since the next run may find it closed.
public struct MostMemory: Sendable, Equatable {
    private var most: [Int32: UInt64] = [:]
    /// The simulators each job has worked on, by `OpenSimulator.id`: a `simctl` of it is gone by the next look.
    private var worked: [Int32: Set<String>] = [:]
    public init() {}
    public subscript(pid: Int32) -> UInt64? { most[pid] }

    /// One look's. - jobs: the running jobs' own processes. A step that is a job of the gate's itself counts for itself alone (`ProcessTree.members` ends at its `steinra run`).
    /// - simulators: the ones that stand open; asked only once a job works on one. - helpers: what macOS's helpers hold, by the process they work for (`JobHelpers.bytes`).
    public mutating func take(_ jobs: [Int32], rows: [ProcessRow], myUID: UInt32, helpers: [Int32: UInt64] = [:], simulators: () -> [OpenSimulator] = { [] }, arguments: (Int32) -> [String]? = { _ in nil }) {
        most = most.filter { jobs.contains($0.key) }
        worked = worked.filter { jobs.contains($0.key) }
        guard !jobs.isEmpty else { return }
        let table = ProcessTree.children(rows)
        var read: [OpenSimulator]?
        for pid in jobs {
            let tree = ProcessTree.members(of: pid, rows: rows, myUID: myUID, otherRoots: [], never: [], table: table)
            var now = JobHelpers.held(tree, helpers)
            let commands = Simulators.commands(in: tree, arguments: arguments)
            if !commands.isEmpty || worked[pid] != nil {
                let open = read ?? simulators()
                read = open
                let named = open.filter { s in commands.contains { Simulators.isFor($0, s, alone: open.count == 1) } }.map(\.id)
                if !named.isEmpty { worked[pid, default: []].formUnion(named) }  // a plain build works on none
                now += open.filter { worked[pid]?.contains($0.id) == true }.reduce(0) { $0 + $1.bytes }
            }
            if now > most[pid] ?? 0 { most[pid] = now }
        }
    }
}
