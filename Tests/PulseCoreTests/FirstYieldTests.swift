import Foundation
import Testing
@testable import PulseCore

/// T209, T218: which jobs run slowed for the project the owner put first, look by look.
@Suite struct FirstYieldTests {
    static let t0 = Date(timeIntervalSince1970: 1_797_970_000)
    static func key(_ pid: Int32) -> JobKey { JobKey(pid: pid, started: Date(timeIntervalSince1970: Double(1_797_000_000 + Int(pid)))) }
    /// 1 and 2 are the project's own; the others are other projects'.
    static let mine: Set<JobKey> = [key(1), key(2)]

    /// - cpu: by pid; missing = not known this time. - paused: by the owner. - held: by heat or memory.
    static let project = FirstProject(folder: "/Users/o/a", now: t0)
    static func look(_ y: inout FirstYield, for project: FirstProject = project, at seconds: Double, jobs: [Int32], known: [Int32] = [], alive: [Int32]? = nil, gate: Bool = false,
                     cpu: [Int32: Double] = [:], paused: Set<Int32> = [], held: Set<Int32> = []) -> FirstYield.Step {
        y.look(for: project, jobs: jobs.map(key), known: known.map(key), alive: Set((alive ?? jobs + known).map(key)), gateWork: gate, now: t0.addingTimeInterval(seconds),
               isOwn: { mine.contains($0) }, cpu: { cpu[$0.pid] }, isPaused: { paused.contains($0.pid) || held.contains($0.pid) }, isHeld: { held.contains($0.pid) })
    }

    @Test func theOthersRunSlowedWhileItHasWorkAndForHalfAMinuteAfter() {
        var y = FirstYield()
        #expect(Self.look(&y, at: 0, jobs: [1, 8, 9], cpu: [1: 90]) == .init(slow: [Self.key(8), Self.key(9)]))
        #expect(y.own == [Self.key(1)] && y.behind == [Self.key(8), Self.key(9)])
        #expect(Self.look(&y, at: 5, jobs: [1, 8, 9], cpu: [1: 2]) == .init(), "between two short jobs of a loop")
        #expect(Self.look(&y, at: 29, jobs: [1, 8, 9], cpu: [1: 2]) == .init())
        #expect(Self.look(&y, at: 31, jobs: [1, 8, 9], cpu: [1: 2]) == .init(giveBack: [Self.key(8), Self.key(9)]))
        #expect(y.behind.isEmpty && y.own == [Self.key(1)], "it is first still: heat leaves its jobs alone")
        #expect(Self.look(&y, at: 40, jobs: [1, 8, 9], cpu: [1: 50]).slow == [Self.key(8), Self.key(9)], "work again")
    }

    @Test func whatCountsAsItsWork() {
        func slows(_ jobs: [Int32], known: [Int32] = [], gate: Bool = false, cpu: [Int32: Double] = [:], paused: Set<Int32> = [], held: Set<Int32> = []) -> Bool {
            var y = FirstYield()
            return Self.look(&y, at: 0, jobs: jobs, known: known, gate: gate, cpu: cpu, paused: paused, held: held).slow == [Self.key(9)]
        }
        #expect(slows([9], gate: true), "a job of its at the gate that runs, or waits for anything but memory")
        #expect(slows([1, 9], cpu: [1: 10]) && !slows([1, 9], cpu: [1: 9.9]), "a dev server only stands there")
        #expect(slows([9], known: [2], cpu: [2: 60]), "one let go with & is its work too")
        #expect(slows([1, 9], held: [1]), "heat or memory paused it: it wants to work")
        #expect(!slows([1, 9], cpu: [1: 90], paused: [1]), "the owner paused it")
        #expect(slows([1, 9]), "a new one, until what it uses is known")
        #expect(!slows([9]), "it has nothing at all")
    }

    /// T218: a list read after a gap knows no CPU. Taken for work each time, an idle dev server had the others slowed 32 s and free 20 s, for four hours.
    @Test func anUnknownCPUIsWhatItWasBefore() {
        var y = FirstYield()
        _ = Self.look(&y, at: 0, jobs: [1, 9])
        for s in stride(from: 5.0, through: 25, by: 5) { _ = Self.look(&y, at: s, jobs: [1, 9], cpu: [1: 0]) }
        #expect(Self.look(&y, at: 32, jobs: [1, 9], cpu: [1: 0]).giveBack == [Self.key(9)])
        for s in stride(from: 50.0, through: 200, by: 18) { #expect(Self.look(&y, at: s, jobs: [1, 9]) == .init(), "at \(s)") }
        #expect(Self.look(&y, at: 210, jobs: [1, 9], cpu: [1: 80]).slow == [Self.key(9)])
        #expect(Self.look(&y, at: 230, jobs: [1, 9]) == .init() && y.behind == [Self.key(9)], "it worked when that was last known")
    }

    /// T218: an editor an agent rendered in is the owner's once its render ended; it stayed slowed under his hands for hours.
    @Test func aJobThatIsNoLongerSteinrasIsGivenBackAfterHalfAMinute() {
        var y = FirstYield()
        _ = Self.look(&y, at: 0, jobs: [1, 8, 9], cpu: [1: 90])
        // Out of the managed ones, alive: for ten seconds between two frames, then for good.
        #expect(Self.look(&y, at: 5, jobs: [1, 9], alive: [1, 8, 9], cpu: [1: 90]) == .init())
        #expect(Self.look(&y, at: 15, jobs: [1, 8, 9], cpu: [1: 90]) == .init(), "it renders on")
        #expect(Self.look(&y, at: 20, jobs: [1, 9], alive: [1, 8, 9], cpu: [1: 90]) == .init())
        #expect(Self.look(&y, at: 49, jobs: [1, 9], alive: [1, 8, 9], cpu: [1: 90]) == .init(), "since it was last one of them, not since the first time")
        #expect(Self.look(&y, at: 51, jobs: [1, 9], alive: [1, 8, 9], cpu: [1: 90]) == .init(giveBack: [Self.key(8)]) && y.behind == [Self.key(9)])
        // One he paused himself is on his list, not lost.
        var z = FirstYield()
        _ = Self.look(&z, at: 0, jobs: [1, 8], cpu: [1: 90])
        for s in [60.0, 95] { #expect(Self.look(&z, at: s, jobs: [1], alive: [1, 8], cpu: [1: 90], paused: [8]) == .init(), "at \(s)") }
    }

    /// T221: Turn off and another project pressed between two looks: his word about a job, and the work of the one before, went over to the new one.
    @Test func anotherProjectStartsWithNothingOfTheOneBefore() {
        var y = FirstYield()
        _ = Self.look(&y, at: 0, jobs: [1, 8, 9], cpu: [1: 90])
        _ = y.leave(Self.key(8), stands: true)
        let other = FirstProject(folder: "/Users/o/c", now: Self.t0.addingTimeInterval(4))
        // It has an idle server alone: nobody waits for it, and what was slowed for the one before goes back.
        #expect(Self.look(&y, for: other, at: 5, jobs: [1, 8, 9], cpu: [1: 0]) == .init(giveBack: [Self.key(9)]))
        #expect(Self.look(&y, for: other, at: 10, jobs: [1, 8, 9], cpu: [1: 90]).slow == [Self.key(8), Self.key(9)], "his word was about the other one's time")
    }

    @Test func theOwnersWordStandsUntilAnotherIsFirst() {
        var y = FirstYield()
        _ = Self.look(&y, at: 0, jobs: [1, 8, 9], cpu: [1: 90])
        #expect(y.leave(Self.key(8), stands: true) && !y.leave(Self.key(7), stands: true))
        #expect(Self.look(&y, at: 5, jobs: [1, 7, 8, 9], cpu: [1: 90]) == .init() && y.behind == [Self.key(9)])
        #expect(y.end() == [Self.key(9)] && y == FirstYield(), "nothing is kept for the next time")
        #expect(Self.look(&y, at: 10, jobs: [1, 8, 9], cpu: [1: 90]).slow == [Self.key(8), Self.key(9)])
        // While none is first his press leaves no mark.
        var z = FirstYield()
        #expect(!z.leave(Self.key(8), stands: false) && z == FirstYield())
    }

    /// He puts another first without ending this one: its jobs were slowed for the one before.
    @Test func itsOwnJobsSlowedForTheOneBeforeAreGivenBackAtOnce() {
        var y = FirstYield()
        let all = [1, 8, 9].map(Self.key), step = y.look(for: FirstProject(folder: "/Users/o/b", now: Self.t0), jobs: all, known: [], alive: Set(all), gateWork: true, now: Self.t0, isOwn: { $0.pid == 8 }, cpu: { _ in 50 },
                                                         isPaused: { _ in false }, isHeld: { _ in false })
        #expect(step.slow == [Self.key(1), Self.key(9)])
        #expect(Self.look(&y, at: 5, jobs: [1, 8, 9], cpu: [1: 90]) == .init(slow: [Self.key(8)], giveBack: [Self.key(1)]))
    }

    @Test func oneThatCannotBeSlowedIsAskedOnceAndOneThatEndedIsForgotten() {
        var y = FirstYield()
        _ = Self.look(&y, at: 0, jobs: [1, 8, 9], cpu: [1: 90])
        y.refuse(Self.key(8))
        #expect(y.behind == [Self.key(9)] && Self.look(&y, at: 5, jobs: [1, 8, 9], cpu: [1: 90]) == .init())
        #expect(Self.look(&y, at: 10, jobs: [1, 8], cpu: [1: 90]) == .init() && y.behind.isEmpty, "9 ended: nothing to give back")
        y.startOver()
        #expect(Self.look(&y, at: 15, jobs: [1, 9], cpu: [1: 90]).slow == [Self.key(9)])
    }
}
