import Foundation
import Testing
@testable import PulseCore

/// T209 (owner, 2026-12-22): the project he put first goes ahead of the gate's line, and the others wait for it a while.
@Suite struct FirstProjectTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000), gb: UInt64 = 1 << 30
    static func ask(_ id: String, at: TimeInterval, need: UInt64 = 5, gpu: Bool = false, startAfter: TimeInterval? = nil) -> GateRequest {
        GateRequest(id: id, name: "job-" + id, folder: "/", command: ["x"], needRAM: need * gb, gpu: gpu, client: JobKey(pid: 1, started: nil), askedAt: t0 + at, via: "cli",
                    startAfter: startAfter.map { t0 + $0 })
    }
    static func reading(free: UInt64 = 24, celsius: Double? = nil, gamer: Bool = false) -> GateReading {
        GateReading(availableRAM: free * gb, pressure: .normal, gpuBusy: 0, totalRAM: 32 * gb, hottestSoC: celsius, gamerMode: gamer)
    }

    @Test func aProjectHoldsItsFolderAndWhatLiesUnderIt() {
        let p = FirstProject(folder: "/Users/o/Projects/a", now: Self.t0)
        #expect(p.holds("/Users/o/Projects/a") && p.holds("/Users/o/Projects/a/.claude/worktrees/x") && p.name == "a")
        #expect(!p.holds("/Users/o/Projects/ab") && !p.holds("/Users/o/Projects") && !p.holds(nil) && !p.holds(""))
        #expect(!FirstProject(folder: "", now: Self.t0).holds("/Users/o"))
    }

    @Test func hisProjectsAreTheOutermostFoldersOfTheirWork() {
        let work = ["/Users/o/Projects/Cairn/MacOS", "/Users/o/Projects/Cairn", "/Users/o/Projects/b/.claude/worktrees/x1", "/Users/o/Projects/a", "/Users/o/Projects/ab",
                    "/Users/o", "/Users", "/", "/tmp", "/private/tmp/x", "/private/var/folders/q"]
        let projects = ["/Users/o/Projects/a", "/Users/o/Projects/ab", "/Users/o/Projects/b", "/Users/o/Projects/Cairn"]
        #expect(FirstProject.choices(work, home: "/Users/o") == projects)
        // The folder he keeps them in is no project: one session there left only that folder to choose.
        #expect(FirstProject.choices(work + ["/Users/o/Desktop", "/Users/o/Projects"], home: "/Users/o") == projects)
        #expect(FirstProject.choices(["/Users/o/D/P/Cairn", "/Users/o/D/P/Cairn/Mac", "/Users/o/D/P/Cairn/Win"], home: "/Users/o") == ["/Users/o/D/P/Cairn"])
    }

    @Test func itEndsByItselfAndWithAClockSetBack() {
        let p = FirstProject(folder: "/a", now: Self.t0)
        #expect(p.isOn(at: Self.t0) && p.isOn(at: Self.t0 + FirstProject.lasts - 1) && !p.isOn(at: Self.t0 + FirstProject.lasts))
        #expect(p.isOn(at: Self.t0 - 5), "the clock's own small step")
        #expect(!p.isOn(at: Self.t0 - 3600) && p.since == Self.t0)
    }

    @Test func itsJobStandsBeforeOnesAskedEarlier() {
        let line = [Self.ask("other", at: 0), Self.ask("mine", at: 60)], owners = Gate.First(ids: ["mine"], since: Self.t0)
        #expect(Gate.next(waiting: line, running: [], reading: Self.reading(), now: Self.t0 + 61, owners: owners) == .grant("mine"))
        #expect(Gate.next(waiting: line, running: [], reading: Self.reading(), now: Self.t0 + 61) == .grant("other"))
        #expect(Gate.places(waiting: line, owners: Gate.First(ids: ["mine"])) == ["mine": 1, "other": 2])
    }

    /// Each waits only for its own room (owner, 2026-12-14), so a small job of another project took the memory the first one waited for.
    @Test func theOthersAreHeldWhileItWaitsTenMinutesAtMost() throws {
        let line = [Self.ask("other", at: 0, need: 2), Self.ask("mine", at: 60, need: 20)]
        func why(_ at: TimeInterval, since: TimeInterval = 0) -> [String: GateWait] {
            Gate.reasons(waiting: line, running: [], reading: Self.reading(free: 12), now: Self.t0 + at, owners: Gate.First(ids: ["mine"], since: Self.t0 + since))
        }
        guard case .nearLine("job-mine", let gap)? = why(61)["other"] else { Issue.record("held: \(why(61))"); return }
        #expect(gap > 0 && why(Gate.nearLineHold - 1)["other"] != nil)
        #expect(why(Gate.nearLineHold + 1)["other"] == nil, "a job the Mac never makes room for stalls nobody for long")
        // Counted by the held job: with a new job of the first project every five minutes, a small one of another did not start in four hours.
        let loop = line + [Self.ask("mine-2", at: Gate.nearLineHold - 10, need: 20)]
        #expect(Gate.reasons(waiting: loop, running: [], reading: Self.reading(free: 12), now: Self.t0 + Gate.nearLineHold + 1, owners: Gate.First(ids: ["mine", "mine-2"], since: Self.t0))["other"] == nil)
        #expect(why(7200, since: 7100)["other"] != nil, "from the moment he put it first, though it had waited two hours by then")
        #expect(Gate.reasons(waiting: line, running: [], reading: Self.reading(free: 12), now: Self.t0 + 61)["other"] == nil)
        // A timed job of its own before its time waits for nothing yet.
        let timed = [Self.ask("other", at: 0, need: 2), Self.ask("mine", at: 0, startAfter: 3600)]
        #expect(Gate.reasons(waiting: timed, running: [], reading: Self.reading(), now: Self.t0 + 1, owners: Gate.First(ids: ["mine"], since: Self.t0))["other"] == nil)
    }

    /// T133's hold judges the line's first by the same order, and is not added to the first project's own: together they held a job for twenty minutes.
    @Test func theTwoHoldsAreNotAddedUp() {
        // 1 GB short on either system, for a first that has waited two hours.
        let need = 13 - Gate.lateMargin / Self.gb
        let line = [Self.ask("other", at: 0, need: need), Self.ask("mine", at: 60, need: need)], owners = Gate.First(ids: ["mine"], since: Self.t0)
        let near = Gate.nearLine(previous: nil, waiting: line + [Self.ask("small", at: 70, need: 2)], running: [], reading: Self.reading(free: 12), now: Self.t0 + 7200, owners: owners)
        #expect(near == nil)
        #expect(Gate.nearLine(previous: nil, waiting: line + [Self.ask("small", at: 70, need: 2)], running: [], reading: Self.reading(free: 12), now: Self.t0 + 7200)?.first == "other")
    }

    @Test func heatHoldsItOnlyUntilTheOthersWereSlowed() {
        let line = [Self.ask("other", at: 0), Self.ask("mine", at: 1)]
        func next(_ ignores: Bool, gamer: Bool = false) -> Gate.Decision {
            Gate.next(waiting: line, running: [], reading: Self.reading(celsius: 101, gamer: gamer), now: Self.t0 + 2, owners: Gate.First(ids: ["mine"], since: Self.t0, ignoresHeat: ignores))
        }
        #expect(next(false) == .wait("mine", .heat(celsius: 101)) && next(true) == .grant("mine"))
        #expect(next(true, gamer: true) == .wait("mine", .gamerMode), "while he plays nothing new starts")
        #expect(Gate.reasons(waiting: line, running: [], reading: Self.reading(celsius: 101), now: Self.t0 + 2, owners: Gate.First(ids: ["mine"], since: Self.t0, ignoresHeat: true))["other"]
                == .heat(celsius: 101), "the others wait as before")
    }

    static func job(_ pid: Int32, first: Bool = false, slowed: Bool = false, cpu: Double = 300) -> Conductor.Job {
        Conductor.Job(key: JobKey(pid: pid, started: t0 + Double(pid)), place: nil, cpu: cpu, isFirst: first, isSlowed: slowed)
    }

    /// Red memory with one other job eased off nobody: left out as "the most needed", it was the only one the look could touch.
    @Test func underRedMemoryTheOthersAreEasedOffFirstAndItsOwnLast() {
        var c = Conductor()
        let jobs = [Self.job(1, first: true), Self.job(2, slowed: true)]
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0) == .pause(jobs[1].key), "slowed for it already")
        var d = Conductor()
        let three = [Self.job(3, first: true), Self.job(4, first: true), Self.job(1)]
        #expect(Conductor.leastNeededFirst(three).first == three[2].key && Conductor.leastNeededFirst(three).count == 2)
        #expect(d.step(jobs: three, pressure: .critical, now: Self.t0) == .slow(three[2].key) && d.step(jobs: three, pressure: .critical, now: Self.t0 + 30) == .pause(three[2].key))
        guard case .slow(let own)? = d.step(jobs: three, pressure: .critical, now: Self.t0 + 60) else { Issue.record("its own come last"); return }
        #expect(own != three[2].key)
    }

    /// Paused straight from the first project's slowing, it kept a level nothing undid: slow for good after that project was first no more.
    @Test func afterCalmTheConductorHasNothingLeftOfAJobItPausedSlowed() {
        var c = Conductor()
        let jobs = [Self.job(1, first: true), Self.job(2, slowed: true)], step = Conductor.stepEvery
        #expect(c.step(jobs: jobs, pressure: .critical, now: Self.t0) == .pause(jobs[1].key))
        #expect(c.step(jobs: jobs, pressure: .normal, now: Self.t0 + step) == nil)
        #expect(c.step(jobs: jobs, pressure: .normal, now: Self.t0 + 2 * step) == .resume(jobs[1].key) && !c.isActing)
        // One the conductor slowed itself first goes back in two steps, as ever.
        var d = Conductor()
        let two = [Self.job(1), Self.job(2)]
        for n in 0...3 { _ = d.step(jobs: two, pressure: n < 2 ? .critical : .normal, now: Self.t0 + Double(n) * step) }
        #expect(d.levels == [two[1].key: .slowed] || d.levels == [two[1].key: .paused])
        #expect(d.step(jobs: two, pressure: .normal, now: Self.t0 + 4 * step) != nil && d.step(jobs: two, pressure: .normal, now: Self.t0 + 5 * step) == nil && !d.isActing)
    }

    @Test func heatNeverEasesItsJobsOffAndGivesBackOneItHad() {
        var c = Conductor()
        #expect(c.step(jobs: [Self.job(1, first: true, cpu: 900), Self.job(2, cpu: 100)], pressure: .normal, heat: 101, now: Self.t0) == .slow(Self.job(2).key))
        var alone = Conductor()
        #expect(alone.step(jobs: [Self.job(1, first: true, cpu: 900)], pressure: .normal, heat: 101, now: Self.t0) == nil)
        // Paused by heat before he put its project first, it stayed paused.
        var before = Conductor()
        #expect(before.step(jobs: [Self.job(1)], pressure: .normal, heat: 101, now: Self.t0) == .slow(Self.job(1).key))
        #expect(before.step(jobs: [Self.job(1, first: true)], pressure: .normal, heat: 101, now: Self.t0 + 5) == .free(Self.job(1).key) && !before.isActing)
    }

    /// T221: a chat opened in the home folder renders in noodlewhy: noodlewhy was put first and its own render ran slowed.
    @Test func whereAJobsWorkCounts() {
        let home = "/Users/o", nw = home + "/Desktop/Projects/noodlewhy", root = home + "/Desktop/Projects", first = FirstProject(folder: nw, now: Self.t0)
        func place(asked: String? = nil, session: String?, own: String? = nw) -> String? { first.place(asked: asked, session: session, own: { own }, home: home, personal: [root]) }
        #expect(place(session: home) == nw && place(session: root) == nw && place(session: nil) == nw)
        #expect(place(session: nw + "/tools", own: "/") == nw + "/tools" && place(session: home + "/a", own: nw) == home + "/a", "a session in a project speaks for its jobs")
        #expect(FirstProject(folder: nw + "/app", now: Self.t0).place(asked: nil, session: nw, own: { nw + "/app/x" }, home: home) == nw + "/app/x", "a chat opened around it")
        #expect(place(asked: home + "/b", session: nw) == home + "/b" && place(asked: "/private/tmp/x", session: nw, own: "/private/tmp/x") == nw)
        #expect(place(asked: "/private/tmp/x", session: home, own: nil) == home && place(asked: "/tmp", session: nil, own: nil) == "/tmp")
    }

    /// T221: `sh -c "nohup python3 x &"` in a slowed script: the shell ends before the next read, and what it started is on no list, born slowed.
    @Test func whatASlowedJobLetGoIsFoundUnderLaunchd() {
        func row(_ pid: Int32, _ ppid: Int32, group: Int32, uid: UInt32 = 501, after s: Double) -> ProcessRow {
            ProcessRow(pid: pid, path: "/x", uid: uid, footprint: 0, ppid: ppid, started: Self.t0.addingTimeInterval(s), pgid: group)
        }
        let rows = [row(10, 1, group: 5, after: -90), row(11, 1, group: 11, after: 5), row(12, 1, group: 12, after: -5), row(13, 1, group: 13, after: 5),
                    row(14, 1, group: 14, after: 5), row(15, 1, group: 5, uid: 0, after: 5), row(16, 9, group: 5, after: 5)]
        let says: [Int32: UnderLaunchd] = [11: .detached, 12: .leftBehind, 13: .launchdJob]
        func left(since: Date?) -> [Int32] { ProcessTree.leftBehind(rows, groups: [5, 0], since: since, myUID: 501, launchdSays: { says[$0.pid] }).map(\.pid) }
        #expect(left(since: Self.t0) == [10, 11], "its group's; one of its own group that came since; never launchd's own, nor one nobody can tell")
        #expect(left(since: nil) == [10], "after a crash, by the group alone")
    }

    /// T242: what a slowed process had started was found by its group, asked of that process: ended by then, it named none, and what it had started ran slowed for good.
    @Test func theGroupOfASlowedProcessThatEndedIsKnown() {
        func row(_ pid: Int32, group: Int32, after s: Double) -> ProcessRow { ProcessRow(pid: pid, path: "/x", uid: 501, footprint: 0, ppid: 1, started: Self.t0.addingTimeInterval(s), pgid: group) }
        func key(_ pid: Int32, after s: Double) -> JobKey { JobKey(pid: pid, started: Self.t0.addingTimeInterval(s)) }
        let rows = [row(1, group: 1, after: -900), row(20, group: 7, after: 5), row(21, group: 7, after: 6), row(30, group: 30, after: 9)]
        #expect(ProcessTree.groups(of: [key(7, after: 1), key(20, after: 5)], rows: rows) == [7])
        #expect(ProcessTree.groups(of: [key(7, after: 1)], rows: rows) == [7], "it led that group: macOS gives the number to nobody while one is left in it")
        #expect(ProcessTree.groups(of: [key(30, after: 1)], rows: rows).isEmpty, "another process has its number")
        #expect(ProcessTree.groups(of: [key(7, after: -950)], rows: rows).isEmpty, "a list from before this start of the Mac names strangers")
    }
}
