import Foundation

/// A build tool's daemon (`BuildHelpers`) hangs under launchd and works for whoever asked it last. Gradle's used 3.5 to 5.6 cores for a test suite whose job stood at 0 % and 101 MB on My
/// jobs, made no other job wait its turn, ran on at full speed beside the project he had put first, and went on testing under "Paused" (seen 2026-12-24, T286). While it builds, the client that
/// asked for the build holds a connection to it: so long it stands under that client here, and all that asks what a job uses, whose it is and what its buttons reach goes by it.
public enum BuildDaemons {
    /// One end of a connection between two programs: its own port, and the other end's.
    public struct Link: Hashable, Sendable {
        public var own: UInt16, other: UInt16
        public init(own: UInt16, other: UInt16) { self.own = own; self.other = other }
        var turned: Link { Link(own: other, other: own) }
    }

    /// - tool: which build tool's daemon a `java` program is, nil for any other. - links: a program's connections. Neither is asked while no `java` runs.
    public static func lend(_ list: [ProcessRow], myUID: UInt32, tool: (JobKey) -> String?, links: (Int32) -> Set<Link>) -> [ProcessRow] {
        let java = list.indices.filter { list[$0].path.hasSuffix("/java") && list[$0].uid == myUID }
        guard !java.isEmpty else { return list }
        let tools = Dictionary(uniqueKeysWithValues: java.compactMap { i in tool(JobKey(list[i])).map { (i, $0) } })
        guard !tools.isEmpty else { return list }
        var rows = list
        let places = Dictionary(rows.indices.map { (rows[$0].pid, $0) }, uniquingKeysWith: { a, _ in a })
        func isUnder(_ i: Int, _ top: Int32) -> Bool {
            var pid = rows[i].ppid
            for _ in 0..<ActiveWork.depth {  // bounded, like every walk up the tree
                if pid == top { return true }
                guard let up = places[pid] else { return false }
                pid = rows[up].ppid
            }
            return false
        }
        for i in tools.keys.sorted() {
            rows[i].isBuildDaemon = true
            guard rows[i].ppid == 1 else { continue }
            let ends = links(rows[i].pid)
            guard !ends.isEmpty else { continue }  // nobody builds with it now
            // The programs it tests with hold connections to it as well, and stand under it. A daemon asks for no build of Gradle's; Gradle's asks Kotlin's to compile, which talks back to it.
            let clients = java.filter { c in c != i && (tools[c] == nil || tools[c] == "Gradle" && tools[i] != "Gradle") && !isUnder(c, rows[i].pid) }  // not words: a product's name
                .sorted { (rows[$0].started ?? .distantFuture) < (rows[$1].started ?? .distantFuture) }
            // The oldest: it is asked for its state while it builds, and says no to a second build.
            guard let client = clients.first(where: { links(rows[$0].pid).contains { ends.contains($0.turned) } }) else { continue }
            rows[i].ppid = rows[client].pid
            rows[i].isLent = true
        }
        return rows
    }

    /// What of the daemons is to run slowed with the job each works for now, and what goes back to full speed. What a job starts is born slowed with it, a daemon is not; and it goes back as
    /// soon as that build is over, for the next one to ask for it may be the project he put first.
    /// - slowed: the jobs that run slowed, with every process that was slowed for them. - members: a job's processes now.
    /// - Returns: slow: by job, what is not slowed for it yet; - back: what is slowed for one it does not work for any more.
    public static func turns(_ rows: [ProcessRow], slowed: [JobKey: [JobKey]], myUID: UInt32, members: (JobKey) -> [JobKey]) -> (slow: [JobKey: [JobKey]], back: Set<JobKey>) {
        let daemons = rows.filter(\.isBuildDaemon)
        guard !daemons.isEmpty, !slowed.isEmpty else { return ([:], []) }
        let known = slowed.mapValues(Set.init), reach = slowed.keys.map { (job: $0, all: Set(members($0))) }
        var slow: [JobKey: [JobKey]] = [:], back = Set<JobKey>()
        for d in daemons {
            let all = ProcessTree.everything(under: d.pid, rows: rows, myUID: myUID).map(JobKey.init)
            if let job = reach.first(where: { $0.all.contains(JobKey(d)) })?.job {
                let new = all.filter { known[job]?.contains($0) != true }
                if !new.isEmpty { slow[job, default: []] += new }
            } else if known.values.contains(where: { $0.contains(JobKey(d)) }) {
                back.formUnion(all)
            }
        }
        return (slow, back)
    }
}
