import Foundation
import Testing
@testable import PulseCore
@testable import PulseGateKit

/// T229: the times of the gate's jobs as Steinra on Windows keeps them, look by look.
@Suite struct GateBookTests {
    static let t0 = Date(timeIntervalSince1970: 1_798_000_000)
    static let steady = ContinuousClock.Instant.now, awake = SuspendingClock.Instant.now
    /// A look `s` seconds on, of which the PC slept `asleep`.
    static func time(_ s: Double, asleep: Double = 0) -> ReadTime {
        ReadTime(date: t0.addingTimeInterval(s), steady: steady.advanced(by: .seconds(s)), awake: awake.advanced(by: .seconds(s - asleep)))
    }
    static func job(_ id: String, pid: Int32?) -> GateState.Job {
        .init(id: id, name: "suite", pid: pid, gpu: false, needRAM: 1, grantedAt: t0, paused: false, folder: "C:\\p")
    }
    static func done(_ s: Double) -> (String) -> GateFiles.Done? { { .init(id: $0, exitCode: 0, endedAt: t0.addingTimeInterval(s)) } }

    @Test func whatThePCSleptIsNoWork() {
        var book = GateBook()
        book.take(PastRuns())
        _ = book.look([Self.job("a", pid: 7)], at: Self.time(0), now: Self.t0, done: Self.done(0))
        _ = book.look([Self.job("a", pid: 7)], at: Self.time(5), now: Self.t0.addingTimeInterval(5), done: Self.done(0))
        #expect(abs((book.worked(7) ?? 0) - 5) < 0.01)
        // The lid closed for an hour.
        _ = book.look([Self.job("a", pid: 7)], at: Self.time(3_609, asleep: 3_600), now: Self.t0.addingTimeInterval(3_609), done: Self.done(0))
        #expect(abs((book.worked(7) ?? 0) - 9) < 0.01, "\(String(describing: book.worked(7)))")
        let ended = book.look([], at: Self.time(3_614, asleep: 3_600), now: Self.t0.addingTimeInterval(3_614), done: Self.done(3_611))
        #expect(ended.count == 1 && abs((ended.first?.seconds ?? 0) - 11) < 0.01, "\(ended)")
        #expect(book.worked(7) == nil)
    }

    @Test func aJobHeStoppedLeavesNoLine() {
        var book = GateBook()
        book.take(PastRuns())
        _ = book.look([Self.job("a", pid: 7), Self.job("b", pid: 8)], at: Self.time(0), now: Self.t0, done: Self.done(0))
        book.endedByHim([70, 7])
        // It takes a look to close: still his.
        #expect(book.look([Self.job("a", pid: 7), Self.job("b", pid: 8)], at: Self.time(5), now: Self.t0.addingTimeInterval(5), done: Self.done(0)).isEmpty)
        #expect(book.look([], at: Self.time(10), now: Self.t0.addingTimeInterval(10), done: Self.done(9)).count == 1, "the other one's alone")
        // Its pid is handed out again: that job is nobody's stop.
        _ = book.look([Self.job("c", pid: 7)], at: Self.time(12), now: Self.t0.addingTimeInterval(12), done: Self.done(0))
        #expect(book.look([], at: Self.time(17), now: Self.t0.addingTimeInterval(17), done: Self.done(16)).count == 1)
    }

    @Test func aRunThatEndsBeforeTheLedgerIsReadIsKeptAndCountedOnce() {
        var book = GateBook()
        _ = book.look([Self.job("a", pid: 7)], at: Self.time(0), now: Self.t0, done: Self.done(0))
        #expect(book.look([], at: Self.time(5), now: Self.t0.addingTimeInterval(5), done: Self.done(4)).isEmpty && book.past == nil)
        let old = (0..<2).map { JobRun(name: "suite", folder: "C:\\p", seconds: 60 + Double($0), exit: 0, ended: Self.t0) }
        book.take(PastRuns(old))
        #expect(book.look([], at: Self.time(10), now: Self.t0.addingTimeInterval(10), done: Self.done(0)).map(\.seconds) == [4])
        #expect(book.look([], at: Self.time(15), now: Self.t0.addingTimeInterval(15), done: Self.done(0)).isEmpty, "written once")
        #expect(book.past?.of("suite", in: "C:\\p") == [60, 61, 4], "and the next one's time counts it")
    }
}
