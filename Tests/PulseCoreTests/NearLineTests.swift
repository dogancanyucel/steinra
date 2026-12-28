import Foundation
import Testing
@testable import PulseCore

/// T133 (owner, 2026-12-14, both proposals): a job that fits is held while the first waits for memory and is no
/// further from its start than that job would take, at most `Gate.nearLineHold` per approach; and a job that has waited
/// 30 min for memory is told to the owner once.
@Suite struct NearLineTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let gb: UInt64 = 1 << 30
    /// What is left free for a first that has waited its hour (T336).
    static let m: UInt64 = Gate.lateMargin / gb

    /// Asked an hour before `t0`: every look below comes after the asking.
    static func request(_ id: String, at offset: TimeInterval, gb need: UInt64, gpu: Bool = false) -> GateRequest {
        GateRequest(id: id, name: id, folder: "/tmp", command: ["true"], needRAM: need * gb, gpu: gpu,
                    client: JobKey(pid: 1000, started: t0), askedAt: t0 - 3600 + offset, via: "cli")
    }

    static func reading(freeGB: UInt64, gpu: Double = 5) -> GateReading {
        GateReading(availableRAM: freeGB * gb, pressure: .normal, gpuBusy: gpu)
    }

    /// The 20 GB first is 3 GB short of its start; a 4 GB job fits and would take more than the gap.
    static let head = request("nw-p2-export", at: 0, gb: 20)
    static let near = request("capture", at: 30, gb: 4)
    static let nearFree = 20 + m - 3
    /// A job at work that holds what the first lacks.
    static let film = [Gate.Running(request: request("film", at: -60, gb: 6), grantedAt: t0 - 3600, held: 6 * gb)]

    @Test func aJobThatFitsIsHeldNearTheFirstsLineThenStartsAfterTheHold() {
        let line = [Self.head, Self.near], reading = Self.reading(freeGB: Self.nearFree), now = Self.t0 + 600
        let approach = Gate.nearLine(previous: nil, waiting: line, running: Self.film, reading: reading, now: now)
        #expect(approach == Gate.NearLine(first: "nw-p2-export", since: now))
        let why = Gate.reasons(waiting: line, running: Self.film, reading: reading, now: now, nearLine: approach)
        #expect(why["capture"] == .nearLine(first: "nw-p2-export", gap: 3 * Self.gb))
        #expect(Gate.next(waiting: line, running: Self.film, reading: reading, now: now, nearLine: approach)
                == .wait("nw-p2-export", .memory(need: 20 * Self.gb, available: Self.nearFree * Self.gb, startsAt: (20 + Self.m) * Self.gb)))
        // Under the hold the approach keeps its start; at it, the job that fits starts again.
        let before = now + Gate.nearLineHold - 1, after = now + Gate.nearLineHold
        let kept = Gate.nearLine(previous: approach, waiting: line, running: Self.film, reading: reading, now: before)
        #expect(kept == approach)
        #expect(Gate.next(waiting: line, running: Self.film, reading: reading, now: before, nearLine: kept) != .grant("capture"))
        #expect(Gate.next(waiting: line, running: Self.film, reading: reading, now: after, nearLine: kept) == .grant("capture"))
        // nil holds nobody: the rule of 5fea3ced.
        #expect(Gate.next(waiting: line, running: Self.film, reading: reading, now: now) == .grant("capture"))
    }

    /// T332, 00:14 on 2026-12-27: five jobs waited and none ran. The first lacked 2.5 GB that only his own programs held, and four that fitted stood for it.
    @Test func withNothingAtWorkThatHoldsWhatTheFirstLacksNobodyIsHeld() {
        let line = [Self.head, Self.near], reading = Self.reading(freeGB: Self.nearFree), t = Self.t0
        func look(_ previous: Gate.NearLine?, _ running: [Gate.Running], at s: TimeInterval) -> (near: Gate.NearLine?, starts: Bool) {
            let near = Gate.nearLine(previous: previous, waiting: line, running: running, reading: reading, now: t + s)
            return (near, Gate.next(waiting: line, running: running, reading: reading, now: t + s, nearLine: near) == .grant("capture"))
        }
        let begun = look(nil, [], at: 0)
        #expect(begun.near == Gate.NearLine(first: "nw-p2-export", since: t, alone: t) && !begun.starts, "a job may have ended this second, and its memory comes back")
        #expect(!look(begun.near, [], at: 59).starts && look(begun.near, [], at: 60).starts)
        // The film ends five minutes into the hold: a minute from then, not from its beginning.
        let held = look(nil, Self.film, at: 0), ended = look(held.near, [], at: 300)
        #expect(held.near?.alone == nil && !look(held.near, Self.film, at: 599).starts && !ended.starts && !look(ended.near, [], at: 359).starts && look(ended.near, [], at: 360).starts)
        #expect(look(ended.near, Self.film, at: 330).near?.alone == nil, "another at work holds enough")
        // It began while nothing else fitted: its end too has a minute of its own.
        let unseen = Gate.nearLine(previous: begun.near, waiting: [Self.head], running: Self.film, reading: reading, now: t + 100)
        #expect(unseen?.alone == nil && !look(unseen, [], at: 200).starts)
        // Nonsense in two request files is no number to add up.
        let nonsense = [1, 2].map { i in Gate.Running(request: GateRequest(id: "n\(i)", name: "n", folder: "/tmp", command: ["true"], needRAM: .max, gpu: false, client: JobKey(pid: 9, started: t), askedAt: t, via: "cli"), grantedAt: t) }
        #expect(Gate.gives(nonsense, gap: 1))
        // One that holds less than the first lacks, or stands paused, brings it no nearer.
        let little = [Gate.Running(request: Self.request("little", at: -60, gb: 6), grantedAt: t - 3600, held: 2 * Self.gb)]
        var paused = Self.film; paused[0].paused = true
        for idle in [little, paused] { #expect(look(nil, idle, at: 0).near?.alone == t) }
    }

    @Test func aJobSmallerThanTheGapStartsAndEndsNoApproach() {
        let small = Self.request("tests", at: 30, gb: 2), reading = Self.reading(freeGB: Self.nearFree)
        #expect(Gate.nearLine(previous: nil, waiting: [Self.head, small], running: [], reading: reading, now: Self.t0) == nil)
        let under = Gate.NearLine(first: "nw-p2-export", since: Self.t0)
        #expect(Gate.nearLine(previous: under, waiting: [Self.head, small], running: [], reading: reading, now: Self.t0 + 5) == nil,
                "every job that fits is far: the approach ends")
        #expect(Gate.next(waiting: [Self.head, small], running: [], reading: reading, now: Self.t0 + 5, nearLine: under) == .grant("tests"))
    }

    @Test func aFirstWaitingForSomethingElseHoldsNobody() {
        let render = Self.request("ue-render", at: 0, gb: 6, gpu: true), tests = Self.request("tests", at: 30, gb: 4)
        let reading = Self.reading(freeGB: 24, gpu: 99)
        #expect(Gate.nearLine(previous: nil, waiting: [render, tests], running: [], reading: reading, now: Self.t0) == nil)
        let stale = Gate.NearLine(first: "ue-render", since: Self.t0)
        #expect(Gate.reasons(waiting: [render, tests], running: [], reading: reading, now: Self.t0, nearLine: stale)["tests"] == nil)
    }

    @Test func anApproachGoesOnWithNoJobToJudgeAndBelongsToItsFirstOnly() {
        let under = Gate.NearLine(first: "nw-p2-export", since: Self.t0)
        let reading = Self.reading(freeGB: Self.nearFree)
        #expect(Gate.nearLine(previous: under, waiting: [Self.head], running: Self.film, reading: reading, now: Self.t0 + 900) == under)
        let other = Self.request("other-head", at: -10, gb: 20)
        #expect(Gate.nearLine(previous: under, waiting: [other, Self.head, Self.near], running: Self.film, reading: reading, now: Self.t0 + 5)
                == Gate.NearLine(first: "other-head", since: Self.t0 + 5), "a new first begins its own approach")
        let away = Gate.nearLine(previous: under, waiting: [Self.head, Self.near], running: Self.film, reading: Self.reading(freeGB: 12), now: Self.t0 + 60)
        #expect(away == nil, "far from the line")
        #expect(Gate.nearLine(previous: away, waiting: [Self.head, Self.near], running: Self.film, reading: reading, now: Self.t0 + 120)
                == Gate.NearLine(first: "nw-p2-export", since: Self.t0 + 120), "back near: a new approach, a new hold")
    }

    static func row(_ id: String, _ wait: GateWait?) -> GateState.Waiting {
        GateState.Waiting(id: id, name: "job-" + id, place: 1, wait: wait)
    }

    static let memory = GateWait.memory(need: 20 * gb, available: 17 * gb, startsAt: 24 * gb)

    @Test func aLongMemoryWaitIsToldOnceWithItsLineAndFreeMemory() throws {
        var notices = MemoryWaitNotices()
        #expect(notices.toTell([Self.row("a", Self.memory)], now: Self.t0).isEmpty)
        #expect(notices.toTell([Self.row("a", Self.memory)], now: Self.t0 + MemoryWaitNotices.after - 1).isEmpty)
        let told = notices.toTell([Self.row("a", Self.memory)], now: Self.t0 + MemoryWaitNotices.after)
        #expect(told == [Alert(kind: .memoryWait, key: "memwait-a",
                               facts: .memoryWait(job: "job-a", startsAt: 24 * Self.gb, free: 17 * Self.gb, waitedSeconds: 1800),
                               time: Self.t0 + MemoryWaitNotices.after)])
        #expect(notices.toTell([Self.row("a", Self.memory)], now: Self.t0 + 7200).isEmpty, "once per job")
        // T223, J7: which of the two amounts it waits for goes with it, and a line written before the word reads as free memory.
        let promise = GateWait.memory(need: 4 * Self.gb, available: 2 * Self.gb, startsAt: 6 * Self.gb, promised: true)
        _ = notices.toTell([Self.row("b", promise)], now: Self.t0)
        let facts = AlertFacts.memoryWait(job: "job-b", startsAt: 6 * Self.gb, free: 2 * Self.gb, waitedSeconds: 1800, promised: true)
        #expect(notices.toTell([Self.row("b", promise)], now: Self.t0 + MemoryWaitNotices.after).map(\.facts) == [facts])
        let old = #"{"memoryWait":{"job":"a","startsAt":5,"free":3,"waitedSeconds":1800}}"#
        #expect(try JSONDecoder().decode(AlertFacts.self, from: Data(old.utf8)) == .memoryWait(job: "a", startsAt: 5, free: 3, waitedSeconds: 1800))
    }

    @Test func anotherReasonKeepsTheClockButIsNotToldAndLeavingTheLineForgets() {
        var notices = MemoryWaitNotices()
        _ = notices.toTell([Self.row("a", Self.memory)], now: Self.t0)
        #expect(notices.toTell([Self.row("a", .pressure(.warning))], now: Self.t0 + 1800).isEmpty)
        #expect(notices.toTell([Self.row("a", Self.memory)], now: Self.t0 + 1805).map(\.key) == ["memwait-a"])
        _ = notices.toTell([Self.row("b", Self.memory)], now: Self.t0)
        _ = notices.toTell([], now: Self.t0 + 10)
        #expect(notices.toTell([Self.row("b", Self.memory)], now: Self.t0 + 1800).isEmpty, "gone and back: its clock starts again")
    }

    /// T196: a clock set back held the notice until the clock was back where the wait began.
    @Test func aClockSetBackStartsTheWaitsClockAgain() {
        var notices = MemoryWaitNotices()
        _ = notices.toTell([Self.row("a", Self.memory)], now: Self.t0)
        let back = Self.t0 - 7200
        #expect(notices.toTell([Self.row("a", Self.memory)], now: back).isEmpty)
        #expect(notices.toTell([Self.row("a", Self.memory)], now: back + MemoryWaitNotices.after - 1).isEmpty)
        #expect(notices.toTell([Self.row("a", Self.memory)], now: back + MemoryWaitNotices.after).map(\.key) == ["memwait-a"])
    }

    @Test func theNoticeIsLeftOutOfTheWeeklyCounts() {
        let alert = Alert(kind: .memoryWait, key: "memwait-a", facts: nil, time: Self.t0)
        #expect(WeeklyReportBuilder.build(now: Self.t0 + 60, records: [], scans: [], alerts: [alert]).alerts.isEmpty)
    }
}
