import Foundation
import Testing
import TestSupport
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

    /// A virus scanner held the ledger at the first look: asked for again, and the runs that end meanwhile wait for it. After five times it counts as empty.
    @Test func aLedgerThatCouldNotBeReadIsAskedForAgain() {
        var book = GateBook()
        let again = book.take(nil)
        #expect(again && book.past == nil)
        _ = book.look([Self.job("a", pid: 7)], at: Self.time(0), now: Self.t0, done: Self.done(0))
        let held = book.look([], at: Self.time(5), now: Self.t0.addingTimeInterval(5), done: Self.done(5))
        #expect(held.isEmpty, "not written before the ledger is known")
        let read = book.take(PastRuns())
        #expect(!read && book.past != nil)
        #expect(book.look([], at: Self.time(6), now: Self.t0.addingTimeInterval(6), done: Self.done(5)).count == 1)

        var refused = GateBook()
        let answers = (0..<GateBook.tries).map { _ in refused.take(nil) }
        #expect(answers == [true, true, true, true, false] && refused.past != nil, "or no run was ever written down: \(answers)")
    }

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

    /// T258: his Stop is said before a job is asked to close; one with no window left to ask runs on, and counts.
    @Test func aJobHeCouldNotReachCounts() {
        var book = GateBook()
        book.take(PastRuns())
        _ = book.look([Self.job("a", pid: 7)], at: Self.time(0), now: Self.t0, done: Self.done(0))
        book.endedByHim([7, 70])
        book.endedByHim([7, 70], takeBack: true)
        #expect(book.look([], at: Self.time(5), now: Self.t0.addingTimeInterval(5), done: Self.done(4)).count == 1)
    }

    /// T286: a full memory takes small jobs, and `cook` asks 2 GB and holds 8.
    @Test func nobodyIsSmallBeforeTheEarlierRunsAreKnown() {
        var book = GateBook()
        let ask = GateRequest(id: "a", name: "cook", folder: "C:\\p", command: ["x"], needRAM: 2 << 30, gpu: false, client: JobKey(pid: 1, started: Self.t0), askedAt: Self.t0, via: "cli")
        #expect(book.took(ask) == .max)
        book.take(PastRuns())
        #expect(book.took(ask) == nil, "read, and it never ran")
        book.take(PastRuns([JobRun(name: "cook", folder: "C:\\p", seconds: 60, exit: 0, ended: Self.t0, memory: 8 << 30)]))
        #expect(book.took(ask) == 8 << 30)
    }

    /// T276 (the Mac's T271): `cook` asks 2 GB and holds 8. It starts by its own ask, for so much is never free on a small PC; and for its first minute nobody is let in beside it on
    /// memory it is about to take.
    @Test func whatAJobHeldIsKeptFromTheOthersWhileItLoads() throws {
        let folder = TestFolder("gate-book"), files = GateFiles(root: folder.url), gb: UInt64 = 1 << 30
        var book = GateBook()
        func ask(_ id: String, _ name: String, _ need: UInt64, at: Date) throws {
            try files.ask(GateRequest(id: id, name: name, folder: "C:\\p", command: ["x"], needRAM: need * gb, gpu: false, client: JobKey(pid: 1, started: Self.t0), askedAt: at, via: "cli"))
        }
        var state: GateState?
        func look(_ s: Double) -> GateDesk.Look {
            // Room for either beside the margin of the Mac and of Windows; not for the second one beside 8 GB kept back.
            let reading = GateReading(availableRAM: 9 * gb, pressure: .normal, gpuBusy: 1, totalRAM: 32 * gb)
            let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + s, paused: [],
                                     held: { r in book.held(r, runs: state?.running.contains { $0.id == r.id } ?? false) }) { _ in true }
            state = look.state
            return look
        }
        try ask("a", "cook", 2, at: Self.t0)
        #expect(look(0).granted == ["a"])
        let first = try #require(files.request("a"))
        #expect(book.held(first, runs: true) == nil, "nothing is known before the ledger was read")
        book.take(PastRuns([JobRun(name: "cook", folder: "C:\\p", seconds: 60, exit: 0, ended: Self.t0, memory: 8 * gb)]))
        try ask("b", "lint", 1, at: Self.t0 + 1)
        let loads = look(4)
        #expect(loads.granted.isEmpty && loads.state.running.first?.needRAM == 8 * gb, "\(loads.state)")
        #expect(look(61).granted == ["b"], "a minute later the free memory says itself what the first one took")
        // The next run of it does not wait for 8 GB.
        files.end(.init(id: "a", exitCode: 0, endedAt: Self.t0 + 100))
        _ = look(101)
        try ask("c", "cook", 2, at: Self.t0 + 130)
        let again = try #require(files.request("c"))
        #expect(book.held(again, runs: false) == nil && book.held(again, runs: true) == 8 * gb && look(131).granted == ["c"])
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
