import Foundation

/// The rule of `BuildDaemons` on Windows' list (T303, the Mac's T286): Gradle's daemon is started by a client that ends, so nobody stands above it, and it builds for whoever asked it last.
/// While it does, it stands under that client here too.
extension BuildDaemons {
    /// Windows' list as the Mac's rule reads it: a process whose parent is gone has none, as one under launchd.
    private static func rows(_ list: [WinProcess]) -> [ProcessRow] {
        let byPID = Dictionary(list.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return list.map { p in
            var row = ProcessRow(pid: p.pid, path: isJava(p) ? "/java" : "", uid: 0, footprint: 0, ppid: WinWork.parent(of: p, in: byPID)?.pid ?? 1, cpuNanos: 0, started: p.started)
            (row.isBuildDaemon, row.isLent) = (p.isBuildDaemon, p.isLent)
            return row
        }
    }

    public static func isJava(_ p: WinProcess) -> Bool { ["java.exe", "javaw.exe"].contains(WinWork.exe(p.path)) }  // not words: a program's name

    /// - tool, links: as on the Mac; neither is asked while no `java` runs.
    public static func lend(_ list: [WinProcess], tool: (JobKey) -> String?, links: (Int32) -> Set<Link>) -> [WinProcess] {
        guard list.contains(where: isJava) else { return list }
        return zip(list, lend(rows(list), myUID: 0, tool: tool, links: links)).map { p, row in
            guard row.isBuildDaemon else { return p }
            var p = p
            p.isBuildDaemon = true
            if row.isLent { (p.ppid, p.isLent) = (row.ppid, true) }
            return p
        }
    }

    /// What of the daemons is to run slowed with the job each works for now, and what goes back to full speed.
    static func turns(_ list: [WinProcess], slowed: [JobKey: [JobKey]], members: (JobKey) -> [JobKey]) -> (slow: [JobKey: [JobKey]], back: Set<JobKey>) {
        guard !slowed.isEmpty, list.contains(where: \.isBuildDaemon) else { return ([:], []) }
        return turns(rows(list), slowed: slowed, myUID: 0, members: members)
    }

    /// The processes in each job object, and with a client among them the daemon that builds for it now: Windows keeps that in no job object, for it was there before.
    public static func withDaemons(_ members: [Int32: Set<Int32>], in list: [WinProcess]) -> [Int32: Set<Int32>] {
        let lent = list.filter(\.isLent)
        guard !lent.isEmpty, !members.isEmpty else { return members }
        let index = WinWork.TreeIndex(list)
        // Kotlin's daemon works for Gradle's: taken in with that one's tree, whichever stands first in the list.
        let trees = lent.map { (client: $0.ppid, all: Set(WinWork.tree(of: $0.pid, in: index))) }
        return members.mapValues { pids in trees.reduce(into: pids) { out, one in if pids.contains(one.client) { out.formUnion(one.all) } } }
    }

    /// What those daemons used of the processor, added to the account of the jobs they build for: the job object's own holds none of it.
    /// - inObjects: as Windows gives them, without the daemons. - previous, interval: as `CPUBaseline` gives them.
    public static func added(to use: (whole: [Int32: Double], own: [Int32: Double]), members: [Int32: Set<Int32>], inObjects: [Int32: Set<Int32>],
                             in list: [WinProcess], previous: [Int32: UInt64], interval: TimeInterval) -> (whole: [Int32: Double], own: [Int32: Double]) {
        guard members != inObjects, interval > 0, interval <= ActiveWork.maxInterval else { return use }
        var out = use
        let roots = GateJobObject.roots(members), now = Dictionary(list.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
        for (job, pids) in members {
            for pid in pids.subtracting(inObjects[job] ?? []) {
                guard let cpu = now[pid], let before = previous[pid], cpu >= before else { continue }
                let used = Double(cpu - before) / (interval * 1e9) * 100
                out.whole[job, default: 0] += used
                if roots[pid] == job { out.own[job, default: 0] += used }
            }
        }
        return out
    }
}
