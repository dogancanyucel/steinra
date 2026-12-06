import Foundation
import Testing
@testable import PulseCore

@Suite struct LeakWatchTests {
    static let gb: UInt64 = 1_073_741_824
    static let mb: UInt64 = 1_048_576
    /// A clock hour's start (500,000 × 3600), so hour k of a test is a whole clock hour.
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let born = Date(timeIntervalSince1970: 1_799_990_000)

    func process(_ bytes: UInt64, pid: Int32 = 501, started: Date? = nil, group: AppGroup = .apps, name: String = "Leaky")
        -> WatchedProcess {
        WatchedProcess(pid: pid, started: started ?? born, path: "/Applications/\(name).app/Contents/MacOS/\(name)",
                       name: name, group: group, footprint: bytes)
    }

    /// Reads once a minute (`reads` per hour, from the hour's start); in each hour the footprint is `floors[k]`, with a
    /// spike of `spike` on every tenth read. Returns what the watch held after each read, by hour.
    @discardableResult
    func run(_ w: inout LeakWatch, floors: [UInt64], reads: [Int]? = nil, spike: UInt64 = 0, startHour: Int = 0,
             make: (UInt64) -> WatchedProcess) -> [Int: [LeakFinding]] {
        var out: [Int: [LeakFinding]] = [:]
        for (k, floor) in floors.enumerated() {
            let n = reads?[k] ?? 60
            for m in 0..<n {
                let bytes = m % 10 == 5 ? floor + spike : floor
                let now = t0.addingTimeInterval(Double((startHour + k) * 3600 + m * 60))
                out[k] = w.observe([make(bytes)], at: now)
            }
        }
        return out
    }

    /// One read in the hour after the run: closing the last hour is what judges it.
    func next(_ w: inout LeakWatch, hour: Int, _ p: WatchedProcess) -> [LeakFinding] {
        w.observe([p], at: t0.addingTimeInterval(Double(hour * 3600)))
    }

    @Test func fourHoursOfSteadyGrowthOverOneGBIsALeak() {
        var w = LeakWatch()
        let floors: [UInt64] = [2, 2.3, 2.6, 2.9, 3.2].map { UInt64($0 * Double(Self.gb)) }
        let held = run(&w, floors: floors) { process($0) }
        #expect(held.values.allSatisfy { $0.isEmpty })   // no hour is judged before it ends
        let found = next(&w, hour: 5, process(floors[4]))
        #expect(found.count == 1)
        #expect(found.first?.name == "Leaky")
        #expect(found.first?.fromBytes == floors[0])
        #expect(found.first?.toBytes == floors[4])
        #expect(found.first?.hours == 4)
        #expect(found.first?.key == "leak:501:1799990000")
    }

    /// The owner's threshold is "at least 1 GB": 0.9 GB in 4 hours is not enough.
    @Test func lessThanOneGBIsNotALeak() {
        var w = LeakWatch()
        let floors: [UInt64] = [2, 2.2, 2.4, 2.6, 2.9].map { UInt64($0 * Double(Self.gb)) }
        run(&w, floors: floors) { process($0) }
        #expect(next(&w, hour: 5, process(floors[4])).isEmpty)
    }

    /// Three hours of growth are not four.
    @Test func threeHoursAreNotEnough() {
        var w = LeakWatch()
        let floors: [UInt64] = [2, 2.5, 3, 3.5].map { UInt64($0 * Double(Self.gb)) }
        run(&w, floors: floors) { process($0) }
        #expect(next(&w, hour: 4, process(floors[3])).isEmpty)
    }

    /// A working app spikes and comes back: its floor stays where it was, whatever the spikes reach.
    @Test func spikesThatComeBackAreNotALeak() {
        var w = LeakWatch()
        let floors = [UInt64](repeating: 2 * Self.gb, count: 5)
        run(&w, floors: floors, spike: 6 * Self.gb) { process($0) }
        #expect(next(&w, hour: 5, process(2 * Self.gb)).isEmpty)
    }

    /// Peaks that climb every hour while the app still gives memory back between them (bigger jobs, not a leak): the
    /// floor decides, so the highest reading of an hour never does.
    @Test func climbingPeaksOverAFlatFloorAreNotALeak() {
        var w = LeakWatch()
        for k in 0..<5 {
            for m in 0..<60 {
                let peak = 2 * Self.gb + UInt64(k) * Self.gb / 2 + Self.gb
                let bytes = m % 10 == 5 ? peak : 2 * Self.gb
                _ = w.observe([process(bytes)], at: t0.addingTimeInterval(Double(k * 3600 + m * 60)))
            }
        }
        #expect(next(&w, hour: 5, process(2 * Self.gb)).isEmpty)
    }

    /// Memory given back in one hour breaks the run: that is an app working, not leaking.
    @Test func aFallInTheMiddleBreaksTheRun() {
        var w = LeakWatch()
        let floors: [UInt64] = [2, 2.6, 2.3, 2.9, 3.3].map { UInt64($0 * Double(Self.gb)) }
        run(&w, floors: floors) { process($0) }
        #expect(next(&w, hour: 5, process(floors[4])).isEmpty)
    }

    /// A floor a few megabytes lower is noise (3 % or 50 MB): the run still holds.
    @Test func aDipInsideTheSlackStillCounts() {
        var w = LeakWatch()
        let g = Double(Self.gb)
        let floors: [UInt64] = [UInt64(2 * g), UInt64(2.6 * g), UInt64(2.6 * g) - 40 * Self.mb, UInt64(2.9 * g), UInt64(3.2 * g)]
        run(&w, floors: floors) { process($0) }
        #expect(next(&w, hour: 5, process(floors[4])).count == 1)
    }

    /// An hour with too few reads (the Mac slept) is a hole in the run; the next four whole hours make a run again.
    @Test func anHourNotWatchedBreaksTheRunUntilFourWholeHoursFollow() {
        var w = LeakWatch()
        let floors: [UInt64] = [2, 2.3, 2.6, 2.9, 3.2, 3.5, 3.8, 4.1].map { UInt64($0 * Double(Self.gb)) }
        var reads = [Int](repeating: 60, count: 8)
        reads[2] = 20
        let held = run(&w, floors: floors, reads: reads) { process($0) }
        #expect(held[5] == [])                        // hour 4 closed, but hour 2 is missing
        #expect(held[6] == [])
        #expect(held[7] == [])                        // hours 3–6 are four, the run needs five floors
        #expect(next(&w, hour: 8, process(floors[7])).count == 1)   // hours 3–7
    }

    /// Hours with no read at all (Steinra was not running) are holes too.
    @Test func hoursWithNoReadAreHoles() {
        var w = LeakWatch()
        let g = Double(Self.gb)
        run(&w, floors: [UInt64(2 * g), UInt64(2.3 * g)]) { process($0) }
        run(&w, floors: [UInt64(2.6 * g), UInt64(2.9 * g), UInt64(3.2 * g)], startHour: 3) { process($0) }
        #expect(next(&w, hour: 6, process(UInt64(3.2 * g))).isEmpty)
    }

    /// macOS reuses pids: a new process under an old pid starts its hours again.
    @Test func aReusedPidStartsAgain() {
        var w = LeakWatch()
        let floors: [UInt64] = [2, 2.3, 2.6, 2.9].map { UInt64($0 * Double(Self.gb)) }
        run(&w, floors: floors) { process($0) }
        let reborn = Date(timeIntervalSince1970: 1_800_000_000)
        run(&w, floors: [UInt64(3.4 * Double(Self.gb))], startHour: 4) { process($0, started: reborn) }
        #expect(next(&w, hour: 5, process(4 * Self.gb, started: reborn)).isEmpty)
        #expect(w.watching == 1)   // the old one ended and was forgotten
    }

    /// macOS's own processes are never watched: Steinra never touches them, and only a restart would free them.
    @Test func systemProcessesAreNotWatched() {
        var w = LeakWatch()
        let floors: [UInt64] = [2, 2.5, 3, 3.5, 4].map { UInt64($0 * Double(Self.gb)) }
        run(&w, floors: floors) { process($0, group: .system, name: "WindowServer") }
        #expect(next(&w, hour: 5, process(4 * Self.gb, group: .system, name: "WindowServer")).isEmpty)
        #expect(w.watching == 0)
    }

    /// Several processes at once: each is judged alone, the biggest growth first.
    @Test func eachProcessIsJudgedAlone() {
        var w = LeakWatch()
        let g = Double(Self.gb)
        for k in 0..<5 {
            for m in 0..<60 {
                let now = t0.addingTimeInterval(Double(k * 3600 + m * 60))
                _ = w.observe([process(UInt64((1 + 0.3 * Double(k)) * g), pid: 1, name: "Small"),
                               process(UInt64((1 + 0.6 * Double(k)) * g), pid: 2, name: "Big"),
                               process(UInt64(1 * g), pid: 3, name: "Flat")], at: now)
            }
        }
        let found = w.observe([process(UInt64(2.2 * g), pid: 1, name: "Small"), process(UInt64(3.4 * g), pid: 2, name: "Big"),
                               process(UInt64(1 * g), pid: 3, name: "Flat")], at: t0.addingTimeInterval(5 * 3600))
        #expect(found.map(\.name) == ["Big", "Small"])
    }

    /// One notification per process for good: a key already in the log does not ring again.
    @Test func aProcessRingsOnce() {
        let f = LeakFinding(key: "leak:501:1799990000", pid: 501, name: "Leaky", group: .apps, fromBytes: 2 * Self.gb,
                            toBytes: 3 * Self.gb + 200 * Self.mb, hours: 4)
        let first = LeakWatch.toRing([f], rung: [], now: t0)
        #expect(first.map(\.kind) == [.leak])
        #expect(first.first?.key == f.key)
        #expect(first.first?.facts == .leak(app: "Leaky", fromBytes: f.fromBytes, toBytes: f.toBytes, hours: 4))
        #expect(LeakWatch.toRing([f], rung: [f.key], now: t0).isEmpty)
    }

    /// The key outlives a relaunch: without a start time it falls back to the path's own number, the same every launch.
    @Test func theKeyIsTheSameOnEveryLaunch() {
        // Built here, not with `process(_:)`, whose default start time would stand in for the missing one.
        let p = WatchedProcess(pid: 501, started: nil, path: "/Applications/Leaky.app/Contents/MacOS/Leaky", name: "Leaky",
                               group: .apps, footprint: 1)
        let q = WatchedProcess(pid: 501, started: nil, path: "/Applications/Other.app/Contents/MacOS/Other", name: "Other",
                               group: .apps, footprint: 1)
        #expect(p.leakKey == "leak:501:p" + String(WatchedProcess.stableHash(p.path), radix: 16))
        #expect(p.leakKey != q.leakKey)
        #expect(WatchedProcess.stableHash("a") == 0xaf63dc4c8601ec8c)   // FNV-1a's published value for "a"
    }
}
