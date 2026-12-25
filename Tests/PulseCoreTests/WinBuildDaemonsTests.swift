import Foundation
import Testing
@testable import PulseCore

/// T303 (the Mac's T286): on Windows too a Gradle build is done by a daemon that no job started: its row stood at 0 % beside five busy cores, Pause left the build running, and no other job
/// waited its turn behind it. `BuildDaemonsTests` runs the rule itself.
@Suite struct WinBuildDaemonsTests {
    typealias Link = BuildDaemons.Link
    static let t0 = WinJobsTests.t0, java = "C:\\Program Files\\Java\\jdk-21\\bin\\java.exe"

    /// A chat -> bash -> `steinra run` (700) -> gradlew's cmd (701) -> its client (702); the daemon (20) that a build of yesterday started, its parent gone, with a test worker (21); a second
    /// daemon, idle (30); and a job of another chat (711).
    static func world() -> WinJobsTests.World {
        let p = WinGateJobsTests.p
        return WinJobsTests.World([
            p(2964, 11564, WinWorkTests.code, 0, 100, 3000, false), p(13584, 2964, WinWorkTests.bash, 0, 100, 700, false),
            p(700, 13584, WinGateJobsTests.steinra, 0, 100, 300, false), p(701, 700, "C:\\Windows\\System32\\cmd.exe", 0, 5, 299, false), p(702, 701, java, 0, 60, 298, false),
            p(20, 19, java, 0, 1000, 90_000, false), p(21, 20, java, 0, 300, 20, false), p(30, 29, java, 0, 900, 50_000, false),
            p(710, 13584, WinGateJobsTests.steinra, 0, 100, 600, false), p(711, 710, "C:\\tools\\ffmpeg.exe", 0, 100, 599, false),
        ])
    }
    static let tools: [Int32: String] = [20: "Gradle", 30: "Gradle"], objects: [Int32: Set<Int32>] = [701: [701, 702], 711: [711]]
    static let ends: [Int32: Set<Link>] = [702: [Link(own: 5, other: 100)], 20: [Link(own: 100, other: 5), Link(own: 101, other: 7)], 21: [Link(own: 7, other: 101)]]
    static func lend(_ list: [WinProcess], building: Bool = true) -> [WinProcess] {
        BuildDaemons.lend(list, tool: { tools[$0.pid] }, links: { building || $0 != 702 ? ends[$0] ?? [] : [] })
    }
    static func rows(_ list: [WinProcess], previous: [Int32: UInt64] = [:], interval: TimeInterval = 0, use: [Int32: Double] = [:]) -> [WorkItem] {
        WinWork.find(list, previous: previous, interval: interval, now: t0, cwd: { _ in nil }, gateNames: [701: "gradle", 711: "render"], gateMembers: BuildDaemons.withDaemons(objects, in: list), gateUse: use)
    }

    @Test func aDaemonStandsUnderTheBuildItWorksFor() {
        let list = Self.lend(Self.world().processes), by = Dictionary(uniqueKeysWithValues: list.map { ($0.pid, $0) })
        #expect(by[20]?.ppid == 702 && by[20]?.isLent == true && by[30]?.ppid == 29 && by[30]?.isBuildDaemon == true && by[30]?.isLent == false && by[21]?.ppid == 20)
        #expect(Set(WinWork.tree(of: 701, in: list)) == [701, 702, 20, 21], "older than its client, and under it all the same")
        #expect(WinWork.parent(of: by[20]!, in: by)?.pid == 702)
        let over = Self.lend(Self.world().processes, building: false)
        #expect(over.first { $0.pid == 20 }?.ppid == 19 && Set(WinWork.tree(of: 701, in: over)) == [701, 702])
        // Nearly always no `java` runs: nothing is asked then.
        let none = Self.world().processes.filter { $0.path != Self.java }
        #expect(BuildDaemons.lend(none, tool: { _ in Issue.record("asked"); return nil }, links: { _ in Issue.record("asked"); return [] }) == none)
    }

    @Test func itsJobIsCountedWithIt() throws {
        var now = Self.world().processes
        for (pid, seconds) in [(20, 8.0), (21, 2)] as [(Int32, Double)] { now[now.firstIndex { $0.pid == pid }!].cpuNanos = UInt64(seconds * 1e9) }
        let list = Self.lend(now), previous = Dictionary(uniqueKeysWithValues: now.map { ($0.pid, UInt64(0)) }), members = BuildDaemons.withDaemons(Self.objects, in: list)
        #expect(members == [701: [701, 702, 20, 21], 711: [711]])
        // The job object's own account holds none of the daemon's work.
        let use = BuildDaemons.added(to: ([701: 3, 711: 90], [701: 3, 711: 90]), members: members, inObjects: Self.objects, in: list, previous: previous, interval: 2)
        #expect(use.whole == [701: 503, 711: 90] && use.own == [701: 503, 711: 90], "\(use)")
        let row = try #require(Self.rows(list, previous: previous, interval: 2, use: use.own).first { $0.pid == 701 })
        #expect(row.cpuPercent == 503 && row.bytes == 1365, "\(row.bytes)")
        for gap in [0, -2, ActiveWork.maxInterval + 1] {
            #expect(BuildDaemons.added(to: ([701: 3], [701: 3]), members: members, inObjects: Self.objects, in: list, previous: previous, interval: gap).whole == [701: 3], "\(gap) s say nothing of now")
        }
        // Asked inside a suite that has its turn: counted in the inner job's row, and with the one around it where that one is asked whether it works at all.
        let nested: [Int32: Set<Int32>] = [600: [600, 701, 702], 701: [701, 702]], both = BuildDaemons.withDaemons(nested, in: list)
        let inner = BuildDaemons.added(to: ([600: 10, 701: 3], [600: 7, 701: 3]), members: both, inObjects: nested, in: list, previous: previous, interval: 2)
        #expect(inner.whole == [600: 510, 701: 503] && inner.own == [600: 7, 701: 503], "\(inner)")
        let idle = Self.lend(now, building: false)
        #expect(BuildDaemons.withDaemons(Self.objects, in: idle) == Self.objects)
    }

    static func jobs(_ w: WinJobsTests.World, building: Bool = true) -> WinJobs {
        var j = WinJobsTests.jobs(w)
        see(&j, w, at: 0, building: building)
        return j
    }
    static func see(_ j: inout WinJobs, _ w: WinJobsTests.World, at s: Double, building: Bool = true) {
        let list = lend(w.processes, building: building)
        j.gateMembers = BuildDaemons.withDaemons(objects, in: list)
        // Red memory leaves a job under 256 MB alone (T285): the client by itself holds a gigabyte here.
        j.observe(processes: list, work: WinGateJobsTests.inMB(rows(list)).map { var r = $0; r.bytes <<= 4; return r }, readAt: t0 + s, reading: nil)
    }

    @Test func pauseHoldsTheBuildAndNotItsClientAlone() {
        let w = Self.world()
        var j = Self.jobs(w)
        #expect(j.pause(w.key(701), now: Self.t0) && w.log == ["pause 701,702,20,21"])
        #expect(Set(j.stopMembers(of: w.key(701), before: []).map(\.pid)) == [701, 702, 20, 21])
        j.resume(w.key(701))
        #expect(!w.anySuspended)
        #expect(Set(j.members(of: w.key(711)).map(\.pid)) == [711])
    }

    /// He put another project first, or memory is red: the daemon goes slowed with the job it builds for, and back at that build's end, for the next one may be that project's.
    @Test func itIsSlowedWithItsJobAndGoesBackWithTheBuildsEnd() {
        let w = Self.world()
        var j = Self.jobs(w, building: false)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        #expect(w.log == ["slow 701,702"], "the newest is the least needed")
        // The build begins: what the job starts is born slowed, its daemon is not.
        Self.see(&j, w, at: 2)
        #expect(w.log == ["slow 701,702", "slow 20,21"] && w.slowedNow == [701, 702, 20, 21] && Set(w.saved.slowed.map(\.key.pid)) == [701, 702, 20, 21])
        Self.see(&j, w, at: 4)
        #expect(w.log.count == 2, "asked once: \(w.log)")
        Self.see(&j, w, at: 6, building: false)
        #expect(w.log.last == "unslow 20,21" && w.slowedNow == [701, 702] && Set(w.saved.slowed.map(\.key.pid)) == [701, 702])
        // Slowed again with the next build, and all of it back with the calm.
        Self.see(&j, w, at: 8)
        _ = j.wakeAll()
        #expect(w.slowedNow.isEmpty && w.saved.slowed.isEmpty)
    }

    /// The list cannot be written: nothing is slowed that a crash would leave slow.
    @Test func withNoListWrittenTheDaemonKeepsItsSpeed() {
        let w = Self.world()
        var j = Self.jobs(w, building: false)
        j.conduct(pressure: .critical, on: true, now: Self.t0)
        w.canSave = false
        Self.see(&j, w, at: 2)
        #expect(w.slowedNow == [701, 702])
    }
}
