import Foundation
import Testing
@testable import PulseCore

/// T336 (owner, 2026-12-27: the big ones wait too long): on the Mac the first in line starts with half the reserve left free once it has waited five minutes: 2 GB, not 4. On Windows every job leaves 1 GB
/// from its first look on (T340; owner, 2026-12-28), and the first no less.
@Suite struct LateReserveTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000), gb: UInt64 = 1 << 30, whole = Gate.margin / gb, half = Gate.lateMargin / gb
    static func request(_ id: String, asked: TimeInterval, gb need: UInt64, at: Date? = nil) -> GateRequest {
        GateRequest(id: id, name: id, folder: "/tmp", command: ["true"], needRAM: need * gb, gpu: false, client: JobKey(pid: 1000, started: t0), askedAt: t0 + asked, via: "cli", startAfter: at)
    }
    /// The stills of 04:16 on 2026-12-27: 10 GB asked, a suite at work.
    static let stills = request("stills", asked: 0, gb: 10), suite = request("suite", asked: 60, gb: 8)
    static let work = [Gate.Running(request: request("film", asked: -900, gb: 4), grantedAt: t0 - 800, held: 4 * gb)]
    static func reading(_ free: UInt64, _ pressure: PressureLevel = .normal, promise: UInt64? = nil) -> GateReading {
        GateReading(availableRAM: free * gb, pressure: pressure, gpuBusy: 40, totalRAM: 32 * gb, cpuBusy: 40, commitFree: promise.map { $0 * gb })
    }
    static func next(_ line: [GateRequest], _ free: UInt64, at s: TimeInterval, owners: Gate.First = .init(), _ pressure: PressureLevel = .normal) -> Gate.Decision {
        Gate.next(waiting: line, running: work, reading: reading(free, pressure), now: t0 + s, owners: owners)
    }

    @Test func theFirstStartsWithLessLeftFreeOnceItHasWaited() {
        let enough = 10 + Self.half
        #if os(Windows)
        #expect(Self.next([Self.stills], enough, at: 0) == .grant("stills") && Self.next([Self.stills], enough - 1, at: 300) != .grant("stills"))
        #else
        #expect(Self.next([Self.stills], enough, at: 299) != .grant("stills") && Self.next([Self.stills], enough, at: 300) == .grant("stills"))
        #endif
        #expect(Self.next([Self.stills], 10 + Self.whole, at: 0) == .grant("stills"), "with the whole reserve it starts at once")
        #expect(Gate.startsAt(Self.stills, reading: Self.reading(enough - 1), running: Self.work, now: Self.t0 + 300, isFirst: true) == enough * Self.gb)
    }

    @Test func neverWithLessThanHalfOrUnderPressure() {
        let enough = 10 + Self.half
        #expect(Self.next([Self.stills], enough - 1, at: 9000) == .wait("stills", .memory(need: 10 * Self.gb, available: (enough - 1) * Self.gb, startsAt: enough * Self.gb)))
        #expect(Self.next([Self.stills], enough, at: 9000, .warning) == .wait("stills", .pressure(.warning)))
        #if os(Windows)
        #expect(Gate.lateMargin == 1 << 30)
        #else
        #expect(Gate.lateMargin == 2 << 30)
        #endif
    }

    @Test func theFirstAlone() {
        // The stills lack some; the suite would fit with the smaller reserve and waits for its whole one. On Windows there is one for both.
        let free = 8 + Self.half
        let why = Gate.reasons(waiting: [Self.stills, Self.suite], running: Self.work, reading: Self.reading(free), now: Self.t0 + 900)
        #if os(Windows)
        #expect(why["suite"] == nil)
        #else
        #expect(why["suite"] == .memory(need: 8 * Self.gb, available: free * Self.gb, startsAt: (8 + Self.whole) * Self.gb))
        #endif
        #expect(why["stills"] == .memory(need: 10 * Self.gb, available: free * Self.gb, startsAt: (10 + Self.half) * Self.gb))
        // By his order the suite is the first.
        #expect(Self.next([Self.stills, Self.suite], free, at: 900, owners: .init(placed: ["suite"])) == .grant("suite"))
    }

    @Test func aTimedJobsWaitBeginsAtItsTime() {
        let timed = Self.request("timed", asked: -7200, gb: 10, at: Self.t0), enough = 10 + Self.half
        #if os(Windows)
        #expect(Self.next([timed], enough, at: -1) != .grant("timed") && Self.next([timed], enough, at: 0) == .grant("timed"))
        #else
        #expect(Self.next([timed], enough, at: 299) != .grant("timed") && Self.next([timed], enough, at: 300) == .grant("timed"))
        #endif
        #expect(Gate.firstInLine([Self.request("later", asked: -7200, gb: 1, at: Self.t0 + 50), Self.stills], now: Self.t0 + 10) == "stills", "one before its time is not in the line yet")
    }

    static func told(_ reading: GateReading, at s: TimeInterval, running: [Gate.Running] = work, takes: TimeInterval? = nil) -> GateForecast.Start? {
        let now = t0 + s
        return GateForecast.starts(waiting: [stills], running: running, reading: reading, why: Gate.reasons(waiting: [stills], running: running, reading: reading, now: now), now: now, runs: { _ in takes.map { [$0] } ?? [] })["stills"]
    }

    /// Whether the stills begin with what this reading says, asked a minute after them: on the Mac foretold for the end of their five minutes, on Windows at once.
    static func begin(_ reading: GateReading, running: [Gate.Running] = work) -> Bool {
        #if os(Windows)
        Gate.next(waiting: [stills], running: running, reading: reading, now: t0 + 60) == .grant("stills")
        #else
        told(reading, at: 60, running: running)?.at == t0 + 300
        #endif
    }

    @Test func itsStartIsForetoldByIt() {
        #expect(Self.begin(Self.reading(10 + Self.half)), "nobody knows when the film ends, and it need not")
        #if !os(Windows)
        #expect(Self.told(Self.reading(10 + Self.half), at: 60)?.after == nil)
        #endif
        #expect(Self.told(Self.reading(10 + Self.half - 1), at: 60)?.at == nil)
    }

    /// T337: short of memory a program is slow, short of what Windows promised it fails.
    @Test func ofWhatWindowsPromisesTwoGBStay() {
        #expect(Gate.promiseMargin == 2 << 30)
        let enough = 10 + Self.half, all = 10 + Gate.promiseMargin / Self.gb, now = Self.t0 + 900
        let short = Self.reading(enough, promise: all - 1), open = Self.reading(enough, promise: all)
        func why(_ reading: GateReading) -> GateWait? { Gate.reasons(waiting: [Self.stills], running: Self.work, reading: reading, now: now)["stills"] }
        #expect(why(short) == .memory(need: 10 * Self.gb, available: (all - 1) * Self.gb, startsAt: all * Self.gb, promised: true))
        #expect(Gate.startsAt(Self.stills, reading: short, running: Self.work, now: now, isFirst: true) == all * Self.gb, "the row says the line its reason says")
        #expect(why(open) == nil && Gate.startsAt(Self.stills, reading: open, running: Self.work, now: now, isFirst: true) == enough * Self.gb)
        // Short of both, it is the free memory he sees that is named.
        #expect(why(Self.reading(enough - 1, promise: all - 1)) == .memory(need: 10 * Self.gb, available: (enough - 1) * Self.gb, startsAt: enough * Self.gb))
        #expect(Self.told(short, at: 60)?.at == nil && !Self.begin(short) && Self.begin(open))
        // A job that has just begun takes its part of both; one that ends gives it back to both.
        let begun = [Gate.Running(request: Self.request("film", asked: -900, gb: 4), grantedAt: Self.t0 + 50)]
        #expect(!Self.begin(Self.reading(enough + 4, promise: all + 3), running: begun) && Self.begin(Self.reading(enough + 4, promise: all + 4), running: begun))
        let whole = 10 + Self.whole
        #expect(Self.told(Self.reading(whole - 4, promise: all - 4), at: 60, takes: 1000) == .init(at: Self.t0 + 200, after: "film"))
        #expect(Self.told(Self.reading(whole - 4, promise: all - 5), at: 60, takes: 1000)?.at == nil, "the film's end gives back 4 of the 5 that Windows lacks")
    }
}
