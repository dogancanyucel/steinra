import Foundation
import Testing
@testable import PulseCore

/// T286: a Gradle build's work is done by a daemon under launchd: its job stood at 0 % and 101 MB on My jobs while it used five cores (seen 2026-12-24), took no turn, was not slowed and not paused.
@Suite struct BuildDaemonsTests {
    typealias Link = BuildDaemons.Link
    static let me: UInt32 = 501, t0 = Date(timeIntervalSince1970: 1_798_100_000), jbr = "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java"
    static func row(_ pid: Int32, _ ppid: Int32, _ path: String = jbr, cpu: Double = 0, mb: UInt64 = 100, started: Double = -600) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: me, footprint: mb << 20, ppid: ppid, cpuNanos: UInt64(cpu * 1e9), started: t0 + started, pgid: pid)
    }
    /// A chat's gate job: `steinra run -- final.sh`, its Gradle client, and the daemon a build of yesterday started, with a program it tests with.
    static func list(cpu: Double = 0) -> [ProcessRow] {
        [row(1, 0, "/sbin/launchd"), row(8, 1, "/Users/me/.local/share/claude/versions/2.1/claude"), row(9, 8, "/Users/me/.local/bin/steinra"), row(10, 9, "/bin/zsh", cpu: 0.5, mb: 5), row(11, 10, cpu: 0.5, mb: 60),
         row(20, 1, cpu: cpu, mb: 1000, started: -90_000), row(21, 20, cpu: cpu / 2, mb: 300, started: -20)]
    }
    static let tools: [Int32: String] = [20: "Gradle", 30: "Gradle", 40: "Kotlin"]
    static let ends: [Int32: Set<Link>] = [11: [Link(own: 5, other: 100)], 20: [Link(own: 100, other: 5), Link(own: 101, other: 7)], 21: [Link(own: 7, other: 101)]]
    static func lend(_ rows: [ProcessRow], _ ends: [Int32: Set<Link>] = ends) -> [ProcessRow] {
        BuildDaemons.lend(rows, myUID: me, tool: { tools[$0.pid] }, links: { ends[$0] ?? [] })
    }
    static func parents(_ rows: [ProcessRow]) -> [Int32: Int32] { Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, $0.ppid) }) }

    @Test func aDaemonStandsUnderTheBuildItWorksFor() {
        let rows = Self.lend(Self.list() + [Self.row(30, 1, started: -50_000)])
        #expect(Self.parents(rows) == [1: 0, 8: 1, 9: 8, 10: 9, 11: 10, 20: 11, 21: 20, 30: 1], "the other one is idle, and launchd's")
        #expect(rows.filter(\.isBuildDaemon).map(\.pid) == [20, 30] && rows.filter(\.isLent).map(\.pid) == [20])
        // Its build is over: only the program it tested with is still joined to it, and that is no client.
        #expect(Self.parents(Self.lend(Self.list(), [20: [Link(own: 101, other: 7)], 21: [Link(own: 7, other: 101)]]))[20] == 1)
        // Another program's connection of the same number is not the other end of this one.
        #expect(Self.parents(Self.lend(Self.list(), [11: [Link(own: 5, other: 99)], 20: [Link(own: 100, other: 5)]]))[20] == 1)
        #expect(Self.parents(Self.lend(Self.list(), [11: [Link(own: 5, other: 100)], 20: [Link(own: 100, other: 6)]]))[20] == 1)
        // One its client started itself stays where it is.
        var own = Self.list()
        own[5].ppid = 10
        #expect(Self.parents(Self.lend(own))[20] == 10 && Self.lend(own).allSatisfy { !$0.isLent })
    }

    /// Nearly always no `java` runs: nothing is asked then.
    @Test func withNoDaemonNothingIsAsked() {
        let none = Self.list().filter { $0.path != Self.jbr }
        #expect(BuildDaemons.lend(none, myUID: Self.me, tool: { _ in Issue.record("asked"); return nil }, links: { _ in Issue.record("asked"); return [] }) == none)
        let studio = none + [Self.row(50, 1)]
        #expect(BuildDaemons.lend(studio, myUID: Self.me, tool: { _ in nil }, links: { _ in Issue.record("asked"); return [] }) == studio)
        #expect(BuildDaemons.lend(Self.list(), myUID: 502, tool: { Self.tools[$0.pid] }, links: { Self.ends[$0] ?? [] }) == Self.list(), "another user's")
    }

    /// Gradle's asks Kotlin's to compile, and Kotlin's talks back to it: neither may stand under the other in a ring. A second client is one that asks for its state.
    @Test func kotlinsStandsUnderGradlesAndNeverTheOtherWay() {
        var ends = Self.ends
        ends[20]?.formUnion([Link(own: 200, other: 300), Link(own: 102, other: 41)])
        ends[40] = [Link(own: 300, other: 200), Link(own: 41, other: 102)]
        ends[12] = [Link(own: 6, other: 100)]
        ends[20]?.insert(Link(own: 100, other: 6))
        let more = Self.list() + [Self.row(40, 1, started: -95_000), Self.row(12, 10, started: -10)]
        #expect(Self.parents(Self.lend(more, ends)) == [1: 0, 8: 1, 9: 8, 10: 9, 11: 10, 12: 10, 20: 11, 21: 20, 40: 20])
        ends[11] = []; ends[12] = []
        #expect(Self.parents(Self.lend(more, ends))[20] == 1, "Kotlin's alone is no build")
    }

    @Test func theJobShowsWhatItsBuildUses() throws {
        let before = Self.lend(Self.list(cpu: 2)), now = Self.lend(Self.list(cpu: 22))
        func job(_ rows: [ProcessRow]) throws -> WorkItem {
            try #require(ActiveWork.find(rows, previous: Dictionary(uniqueKeysWithValues: before.map { ($0.pid, $0.cpuNanos) }), interval: 5, myUID: Self.me, gateNames: [10: "final.sh"], now: Self.t0,
                                         cwd: { _ in nil }, arguments: { $0 == 8 ? ["claude"] : [] }).first { $0.viaGate })
        }
        let seen = try job(now)
        #expect(seen.pid == 10 && abs((seen.cpuPercent ?? 0) - 600) < 0.01 && seen.bytes == 1365 << 20 && Set(seen.treePIDs) == [10, 11, 20, 21])
        let was = try job(Self.list(cpu: 22))
        #expect(was.cpuPercent == 0 && was.bytes == 65 << 20, "as it stood there")
        // What its buttons reach.
        #expect(Set(ProcessTree.everything(under: 10, rows: now, myUID: Self.me).map(\.pid)) == [10, 11, 20, 21])
        #expect(Set(ProcessTree.members(of: 10, rows: now, myUID: Self.me, otherRoots: [], never: []).map(\.pid)) == [10, 11, 20, 21])
    }

    /// The daemon ends: launchd waits for it, not the client it stood under.
    @Test func itsTimeIsTakenOffNobody() {
        var before = Self.lend(Self.list(cpu: 50)), after = before.filter { ![20, 21].contains($0.pid) }
        before[4].reapedNanos = 1_000_000_000
        after[4].reapedNanos = 3_000_000_000
        #expect(EndedUse.since(before, at: Self.t0, now: after) == [11: 2_000_000_000])
    }

    /// He put another project first: the daemon goes slowed with the job it builds for, and back at the end of that build, for the next one may be that project's.
    @Test func itIsSlowedWithItsJobAndGoesBackWithTheBuildsEnd() {
        let rows = Self.lend(Self.list()), byPID = Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, JobKey($0)) })
        func keys(_ pids: [Int32]) -> [JobKey] { pids.compactMap { byPID[$0] } }
        func turns(_ rows: [ProcessRow], _ slowed: [Int32: [Int32]]) -> (slow: [JobKey: Set<JobKey>], back: Set<JobKey>) {
            let t = BuildDaemons.turns(rows, slowed: Dictionary(uniqueKeysWithValues: slowed.map { (byPID[$0.key]!, keys($0.value)) }), myUID: Self.me) { key in
                ProcessTree.members(of: key.pid, rows: rows, myUID: Self.me, otherRoots: [], never: []).map(JobKey.init)
            }
            return (t.slow.mapValues(Set.init), t.back)
        }
        let begins = turns(rows, [10: [10, 11]]), goes = turns(rows, [10: [10, 11, 20, 21]]), over = turns(Self.lend(Self.list(), [:]), [10: [10, 11, 20, 21]]), other = turns(rows, [8: [8], 10: [10, 11]])
        #expect(begins.slow == [byPID[10]!: Set(keys([20, 21]))] && begins.back.isEmpty)
        #expect(goes.slow.isEmpty && goes.back.isEmpty, "said once")
        #expect(over.slow.isEmpty && over.back == Set(keys([20, 21])))
        #expect(other.slow.keys.map(\.pid) == [10], "a client of the gate stands between the chat and its job")
        #expect(turns(rows, [:]).slow.isEmpty && turns(rows, [11: [11]]).slow.keys.map(\.pid) == [11])
    }
}
