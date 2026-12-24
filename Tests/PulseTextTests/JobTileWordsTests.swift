import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T229: the four numbers over Windows' My jobs.
@Suite struct JobTileWordsTests {
    init() { English.use() }
    static let now = Date(timeIntervalSince1970: 1_798_000_000)
    static func cards(_ work: [WorkItem] = [], waiting: [GateState.Waiting] = []) -> JobCards { JobCards(work: work, waiting: waiting, now: now, isPaused: { $0.pid == 21 }) }
    static func job(_ pid: Int32) -> WorkItem { WorkItem(kind: .command, name: "suite", detail: "", cpuPercent: 80, bytes: 1, started: now - 60, pid: pid, viaGate: true) }
    static func words(_ cards: JobCards, jobsRead: Bool = true, gateRead: Bool = true) -> JobTileWords {
        let past = PastRuns((0..<PastRuns.fewest).map { _ in JobRun(name: "suite", folder: "", seconds: 480, exit: 0, ended: now) })
        let granted = [Int32(20), 21].map { (pid: Int32) in GateState.Job(id: String(pid), name: "suite", pid: pid, gpu: false, needRAM: 1, grantedAt: now - 60, paused: false) }
        return JobTileWords(cards, times: JobTimes(past: past, granted: granted, now: now), jobsRead: jobsRead, gateRead: gateRead)
    }

    @Test func nothingIsAZeroBeforeItIsKnown() {
        let nothing = Self.words(Self.cards(), jobsRead: false)
        #expect(nothing.running == nil && nothing.waiting == nil && nothing.paused == nil && nothing.free == nil)
        // The programs are read and the gate has not looked: who waits, and so when the PC is free, nobody knows.
        let half = Self.words(Self.cards([Self.job(20)]), gateRead: false)
        #expect(half.running == "1" && half.paused == "0" && half.waiting == nil && half.free == nil)
        let none = Self.words(Self.cards())
        #expect(none.running == "0" && none.waiting == "0" && none.paused == "0" && none.free == Format.minutes(0))
    }

    @Test func theFourNumbers() {
        let all = Self.words(Self.cards([Self.job(20), Self.job(21)], waiting: [.init(id: "w", name: "suite", place: 1, wait: nil)]))
        #expect(all.running == "1" && all.waiting == "1" && all.paused == "1" && all.free == "15m", "7 min left and 8 more")
        #expect(Self.words(Self.cards([Self.job(22)])).free == nil, "one job with no known end")
    }
}
