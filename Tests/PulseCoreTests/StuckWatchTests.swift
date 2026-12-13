import Foundation
import Testing
@testable import PulseCore

/// Stuck crash reporters (owner, 2026-12-13): Unreal's CrashReportClient, orphaned after a Sinew cook, held 98 % of a
/// core for 2 d 5.5 h and Steinra said nothing. Half a core for 15 minutes, nobody left to report to, rung once.
@Suite struct StuckWatchTests {
    static let me: UInt32 = 501
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let born = Date(timeIntervalSince1970: 1_799_000_000)
    static let crc = "/Users/Shared/Epic Games/UE_5.8/Engine/Binaries/Mac/CrashReportClient.app/Contents/MacOS/CrashReportClient"

    static func row(_ cpuSeconds: Double, pid: Int32 = 83549, ppid: Int32 = 1, path: String = crc, uid: UInt32 = me,
                    born: Date = born) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: uid, footprint: 15 << 20, ppid: ppid,
                   cpuNanos: UInt64(cpuSeconds * 1e9), started: born)
    }

    /// One read a minute for `minutes`, the process gaining `share` of a core each minute; the last read's findings.
    static func run(_ watch: inout StuckWatch, minutes: Int, share: Double, from start: Int = 0,
                    make: (Double) -> ProcessRow = { row($0) }) -> [StuckFinding] {
        var found: [StuckFinding] = []
        for m in start...(start + minutes) {
            found = watch.observe([make(Double(m) * 60 * share)], myUID: me, at: t0 + Double(m) * 60)
        }
        return found
    }

    @Test func anOrphanedReporterAtACoreForFifteenMinutesIsFound() throws {
        var w = StuckWatch()
        #expect(Self.run(&w, minutes: 14, share: 0.98).isEmpty, "14 minutes: not yet")
        let f = try #require(w.observe([Self.row(15 * 60 * 0.98)], myUID: Self.me, at: Self.t0 + 15 * 60).first)
        #expect(f.name == "CrashReportClient" && f.percent == 98)
        #expect(f.process == JobKey(pid: 83549, started: Self.born))
        #expect(f.key == "stuck:83549:\(Int(Self.born.timeIntervalSince1970))")
    }

    /// A reporter whose program still runs shows its window; another program, another user's process, or a reporter
    /// under half a core is no stuck reporter.
    @Test func onlyAnOwnOrphanedBusyReporterCounts() {
        var a = StuckWatch(), b = StuckWatch(), c = StuckWatch(), d = StuckWatch()
        #expect(Self.run(&a, minutes: 20, share: 1, make: { Self.row($0, ppid: 4242) }).isEmpty, "its program still runs")
        #expect(Self.run(&b, minutes: 20, share: 1, make: { Self.row($0, path: "/usr/local/bin/blender") }).isEmpty)
        #expect(Self.run(&c, minutes: 20, share: 1, make: { Self.row($0, uid: 0) }).isEmpty, "not the owner's")
        #expect(Self.run(&d, minutes: 20, share: 0.4).isEmpty, "under half a core")
    }

    /// A quiet minute, or a gap of more than five minutes between reads (sleep, Steinra quit), starts the stretch again.
    @Test func aQuietMinuteOrAGapStartsAgain() {
        var w = StuckWatch()
        _ = Self.run(&w, minutes: 10, share: 1)
        _ = w.observe([Self.row(10 * 60 + 5)], myUID: Self.me, at: Self.t0 + 11 * 60)  // 5 s of CPU in a minute
        #expect(Self.run(&w, minutes: 14, share: 1, from: 11, make: { Self.row($0 + 5 - 11 * 60 + 10 * 60) }).isEmpty)
        var g = StuckWatch()
        _ = Self.run(&g, minutes: 10, share: 1)
        let afterGap = g.observe([Self.row(20 * 60)], myUID: Self.me, at: Self.t0 + 20 * 60)
        #expect(afterGap.isEmpty, "10 min busy, then a 10 min gap: no 15 min stretch is known")
    }

    /// A pid taken by a newer process is a new process: its minutes start at zero and it has its own key.
    @Test func aReusedPidStartsItsOwnStretch() {
        var w = StuckWatch()
        _ = Self.run(&w, minutes: 10, share: 1)
        let newer = Self.born + 5000
        #expect(Self.run(&w, minutes: 10, share: 1, from: 11, make: { Self.row($0, born: newer) }).isEmpty)
    }

    /// One notice per process for good: a key already in the log does not ring again.
    @Test func itRingsOncePerProcess() throws {
        var w = StuckWatch()
        let found = Self.run(&w, minutes: 20, share: 1)
        let now = Self.t0 + 20 * 60
        let first = StuckWatch.toRing(found, rung: [], now: now)
        #expect(first.count == 1 && first.first?.kind == .stuckReporter)
        #expect(first.first?.facts == .stuckReporter(app: "CrashReportClient", percent: 100, minutes: 20))
        #expect(StuckWatch.toRing(found, rung: [try #require(first.first).key], now: now).isEmpty)
    }

    /// "Why is it slow?": after red memory, before heat and a busy processor; its action is the confirmed Quit.
    @Test func whySlowNamesItBeforeHeatAndOffersItsQuit() throws {
        var w = StuckWatch()
        let s = try #require(Self.run(&w, minutes: 20, share: 1).first)
        let hot = SlowInput(pressure: .normal, hot: true, cpu: 95, stuck: s)
        #expect(WhySlow.diagnose(hot) == .stuckReporter(s))
        #expect(WhySlow.action(for: .stuckReporter(s)) == .quitStuck(s))
        #expect(WhySlow.level(of: .stuckReporter(s)) == .attention)
        #expect(WhySlow.diagnose(SlowInput(pressure: .critical, cpu: 95, stuck: s)) == .memoryFull(biggest: nil))
    }
}
