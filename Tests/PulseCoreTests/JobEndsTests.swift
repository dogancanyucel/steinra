import Foundation
import Testing
@testable import PulseCore

/// T292 (owner, 2026-12-24): a sound when a job of My jobs ends.
@Suite struct JobEndsTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    /// - ran: seconds it had run at `t0`.
    static func job(_ pid: Int32, ran: TimeInterval = 600, pids: Set<Int32> = [], waits: Bool = false, left: Bool = false, request: String? = nil) -> JobEnds.Job {
        .init(key: JobKey(pid: pid, started: t0 - ran), pids: pids.union([pid]), waits: waits, isLeftBehind: left, request: request)
    }
    /// One look at a list that holds these jobs and nothing else.
    static func look(_ e: inout JobEnds, _ jobs: [JobEnds.Job], at: TimeInterval, _ sound: JobSound = .minute, gone: [JobEnds.Job] = [], living: [JobEnds.Job]? = nil, stopped: [JobEnds.Job] = []) -> [Int32] {
        e.look(jobs, living: Set((living ?? jobs).map(\.key)), gone: Set(gone.map(\.key)), shortest: sound.shortest ?? .infinity, now: t0 + at) { key in stopped.contains { $0.key == key } }.map(\.key.pid)
    }

    @Test func aJobsEndIsHeardOnce() {
        var e = JobEnds()
        #expect(Self.look(&e, [Self.job(1), Self.job(2)], at: 0).isEmpty, "nothing was known before")
        #expect(Self.look(&e, [Self.job(2)], at: 5) == [1])
        #expect(Self.look(&e, [Self.job(2)], at: 30).isEmpty)
        #expect(Self.look(&e, [], at: 35, living: [Self.job(2)]).isEmpty, "off the page, it still runs")
        #expect(Self.look(&e, [Self.job(2)], at: 40).isEmpty)
        #expect(Self.look(&e, [Self.job(2)], at: 45, gone: [Self.job(2)], living: [Self.job(2)]) == [2], "the system said so before the list did")
        #expect(Self.look(&e, [Self.job(2)], at: 60, gone: [Self.job(2)], living: [Self.job(2)]).isEmpty)
    }

    @Test func onlyAsLongOnesAsHeWants() {
        for (sound, heard) in [(JobSound.every, [3, 2, 1]), (.minute, [3, 2]), (.fiveMinutes, [3]), (.off, [])] as [(JobSound, [Int32])] {
            var e = JobEnds()
            _ = Self.look(&e, [Self.job(1, ran: 12), Self.job(2, ran: 61), Self.job(3, ran: 301)], at: 0, sound)
            #expect(Self.look(&e, [], at: 0, sound) == heard, "\(sound)")
        }
        var unread = JobEnds()
        let job = JobEnds.Job(key: JobKey(pid: 5, started: nil), pids: [5])
        _ = Self.look(&unread, [job], at: 0)
        #expect(Self.look(&unread, [], at: 5).isEmpty, "a start nobody has read is no minute")
        #expect(JobSound.allCases.map(\.pace) == [nil, 5, 42.5, 60])
        #expect([JobSound.minute, .fiveMinutes].allSatisfy { ActiveWork.minCommandAge + $0.pace! * 1.1 + 2 <= $0.shortest! }, "seen before it ends: a timer a tenth late, a read of two seconds")
    }

    /// `render-run.sh start -- steinra run -- suite`: three ends of one job.
    @Test func whatEndsTogetherIsOneSound() {
        var e = JobEnds()
        let suite = Self.job(1), script = Self.job(2), other = Self.job(3), late = Self.job(4)
        _ = Self.look(&e, [suite, script, other, late], at: 0)
        #expect(Self.look(&e, [script, other, late], at: 5) == [1])
        #expect(Self.look(&e, [other, late], at: 8).isEmpty)
        #expect(Self.look(&e, [late], at: 5 + JobEnds.together) == [3], "counted from the sound, not from the last end: many jobs in a row are not silent")
        var both = JobEnds()
        _ = Self.look(&both, [suite, script], at: 0)
        #expect(Self.look(&both, [], at: 5).count == 2)
    }

    @Test func whatHeStopsIsNotHeardNorWhatEndsWithIt() {
        var e = JobEnds()
        let suite = Self.job(1), script = Self.job(2), other = Self.job(3)
        _ = Self.look(&e, [suite, script, other], at: 0)
        #expect(Self.look(&e, [script, other], at: 5, stopped: [suite]).isEmpty)
        #expect(Self.look(&e, [other], at: 9).isEmpty, "the script around it")
        #expect(Self.look(&e, [], at: 60) == [3])
        var agents = JobEnds()
        _ = Self.look(&agents, [script], at: 0)
        agents.hush(at: Self.t0 + 4)
        #expect(Self.look(&agents, [], at: 5).isEmpty, "its agent had ended the job inside")
    }

    @Test func oneThatNeverRanOrGoesOnIsNotHeard() {
        var e = JobEnds()
        _ = Self.look(&e, [Self.job(1, waits: true)], at: 0)
        #expect(Self.look(&e, [], at: 5).isEmpty, "cancelled in the line")
        // cat x | python y
        _ = Self.look(&e, [Self.job(2, pids: [2, 7])], at: 10)
        #expect(Self.look(&e, [Self.job(7)], at: 15).isEmpty)
        #expect(Self.look(&e, [], at: 20) == [7])
        // A script that leaves its server running has ended all the same.
        _ = Self.look(&e, [Self.job(3, pids: [3, 8])], at: 40)
        #expect(Self.look(&e, [Self.job(8, left: true)], at: 45) == [3])
    }

    /// T300: the process ends first, its `steinra run` writes a moment later how. Asked in between, a job its agent had cancelled was heard as one that is done.
    @Test func oneWhoseRecordIsNotWrittenYetIsJudgedAtTheNextLook() {
        var e = JobEnds()
        let asked = Self.job(4)
        func look(_ jobs: [JobEnds.Job], at s: TimeInterval, told: Bool, stopped: Bool = false) -> [Int32] {
            e.look(jobs, living: Set(jobs.map(\.key)), shortest: 60, now: Self.t0 + s, isTold: { $0 != asked || told }, isStopped: { stopped && $0 == asked.key }).map(\.key.pid)
        }
        _ = look([asked, Self.job(5)], at: 0, told: false)
        #expect(look([Self.job(5)], at: 2, told: false).isEmpty && e.knows(asked.key) && e.knows(Self.job(5).key))
        #expect(look([Self.job(5)], at: 4, told: false).isEmpty && e.knows(asked.key), "for as long as it takes")
        #expect(look([Self.job(5)], at: 6, told: true) == [4] && !e.knows(asked.key))
        var other = JobEnds()
        _ = other.look([asked], living: [asked.key], shortest: 60, now: Self.t0, isStopped: { _ in false })
        _ = other.look([], living: [], shortest: 60, now: Self.t0 + 2, isTold: { _ in false }, isStopped: { _ in false })
        #expect(other.look([], living: [], shortest: 60, now: Self.t0 + 4, isStopped: { $0 == asked.key }).isEmpty, "the record says that it was stopped")
        // One that ended beside it is heard at once.
        _ = look([asked, Self.job(6)], at: 40, told: true)
        #expect(look([], at: 60, told: false) == [6] && e.knows(asked.key))
    }
}
