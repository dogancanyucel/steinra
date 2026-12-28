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

    /// T196: a clock set back left the stretch's start later than now, and the reporter unnamed until the clock had caught up.
    @Test func aClockSetBackStartsTheStretchAgain() {
        var w = StuckWatch()
        _ = Self.run(&w, minutes: 5, share: 1)
        let back = Self.t0 - 7200
        var found: [StuckFinding] = []
        for m in 0...14 { found = w.observe([Self.row(Double(5 + 1 + m) * 60)], myUID: Self.me, at: back + Double(m) * 60) }
        #expect(found.isEmpty, "14 minutes by the new clock")
        found = w.observe([Self.row(Double(5 + 1 + 15) * 60)], myUID: Self.me, at: back + 15 * 60)
        #expect(found.first?.percent == 100 && found.first?.since == back)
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

    // MARK: Windows (T145)

    static let winCRC = #"C:\Program Files\Epic Games\UE_5.7\Engine\Binaries\Win64\CrashReportClientEditor.exe"#
    static let editor = WinProcess(pid: 9100, ppid: 700, path: #"C:\Program Files\Epic Games\UE_5.7\Engine\Binaries\Win64\UnrealEditor.exe"#,
                                   started: born - 60)

    static func win(_ cpuSeconds: Double, ppid: Int32 = 9100, path: String = winCRC, born: Date = born) -> WinProcess {
        WinProcess(pid: 23516, ppid: ppid, path: path, cpuNanos: UInt64(cpuSeconds * 1e9), started: born)
    }

    /// One read a minute for `minutes` of the list `make` builds from the reporter's CPU seconds; the last findings.
    static func runWin(_ watch: inout StuckWatch, minutes: Int, share: Double, make: (Double) -> [WinProcess]) -> [StuckFinding] {
        var found: [StuckFinding] = []
        for m in 0...minutes { found = watch.observe(make(Double(m) * 60 * share), at: t0 + Double(m) * 60) }
        return found
    }

    /// The editor that started the reporter has ended (its pid is not in the list): 15 minutes at a core is stuck,
    /// named as Windows spells the file, keyed by pid and start as on the Mac.
    @Test func windowsFindsAReporterWhoseEditorEnded() throws {
        var w = StuckWatch()
        let f = try #require(Self.runWin(&w, minutes: 15, share: 0.97, make: { [Self.win($0)] }).first)
        #expect(f.name == "CrashReportClientEditor" && f.percent == 97)
        #expect(f.process == JobKey(pid: 23516, started: Self.born))
        #expect(f.key == "stuck:23516:\(Int(Self.born.timeIntervalSince1970))")
    }

    /// Its editor still runs (the reporter is its crash monitor), so it is no orphan; a parent pid held by a process
    /// that started after the reporter is a reused pid, so the reporter is orphaned. Case is ignored in the name.
    @Test func windowsWatchesOnlyOrphanedReporters() {
        var alive = StuckWatch(), reused = StuckWatch(), shouting = StuckWatch(), other = StuckWatch(), idle = StuckWatch()
        #expect(Self.runWin(&alive, minutes: 20, share: 1, make: { [Self.editor, Self.win($0)] }).isEmpty, "its editor runs")
        var newer = Self.editor
        newer.started = Self.born + 600
        #expect(Self.runWin(&reused, minutes: 20, share: 1, make: { [newer, Self.win($0)] }).count == 1, "pid reused")
        // T223: the same clock, set back between the two: Windows' numbers say the editor came first.
        var back = StuckWatch()
        newer.order = 7
        #expect(Self.runWin(&back, minutes: 20, share: 1, make: { var r = Self.win($0); r.order = 8; return [newer, r] }).isEmpty, "its editor runs")
        #expect(Self.runWin(&shouting, minutes: 20, share: 1,
                            make: { [Self.win($0, path: #"D:\UE\Win64\CRASHREPORTCLIENT.EXE"#)] }).first?.name == "CRASHREPORTCLIENT")
        #expect(Self.runWin(&other, minutes: 20, share: 1, make: { [Self.win($0, path: #"C:\Tools\blender.exe"#)] }).isEmpty)
        #expect(Self.runWin(&idle, minutes: 20, share: 0.4, make: { [Self.win($0)] }).isEmpty, "under half a core")
    }

    /// T343: any program that has given its exit code and goes round in its own exit, whoever stands above it; counted from the first read that says it has ended, not from when it was at work.
    @Test func windowsFindsAProgramThatHasEndedAndGoesOn() throws {
        func hung(_ cpu: Double, path: String = #"C:\UE_5.9\Engine\Binaries\Win64\UnrealEditor.exe"#, ended: Bool = true) -> WinProcess {
            var p = Self.win(cpu, path: path)
            p.hasEnded = ended
            return p
        }
        var w = StuckWatch()
        #expect(Self.runWin(&w, minutes: 14, share: 1, make: { [Self.editor, hung($0)] }).isEmpty, "a big program takes its time to go")
        let f = try #require(w.observe([Self.editor, hung(15 * 60)], at: Self.t0 + 15 * 60).first)
        #expect(f.hasEnded && f.name == "UnrealEditor" && f.percent == 100 && f.since == Self.t0 && f.process == JobKey(pid: 23516, started: Self.born))
        let rung = StuckWatch.toRing([f], rung: [], now: Self.t0 + 15 * 60)
        #expect(rung.map(\.facts) == [.stuckReporter(app: "UnrealEditor", percent: 100, minutes: 15, hasEnded: true)] && StuckWatch.toRing([f], rung: [f.key], now: Self.t0).isEmpty)
        // An hour of rendering before it says nothing of the minutes since.
        var worked = StuckWatch()
        for m in 0...60 { _ = worked.observe([hung(Double(m) * 60, ended: false)], at: Self.t0 + Double(m) * 60) }
        for m in 61...75 { #expect(worked.observe([hung(Double(m) * 60)], at: Self.t0 + Double(m) * 60).isEmpty, "minute \(m)") }
        #expect(worked.observe([hung(76 * 60)], at: Self.t0 + 76 * 60).first?.since == Self.t0 + 61 * 60)
        // Windows' own are never his to end, and one that stands still in its exit takes nothing.
        var own = StuckWatch(), still = StuckWatch()
        #expect(Self.runWin(&own, minutes: 20, share: 1, make: { [hung($0, path: #"C:\Windows\System32\cmd.exe"#)] }).isEmpty)
        #expect(Self.runWin(&still, minutes: 20, share: 0, make: { [hung($0)] }).isEmpty)
        // A reporter's finding says it is one, as before.
        var reporter = StuckWatch()
        #expect(Self.runWin(&reporter, minutes: 15, share: 1, make: { [Self.win($0)] }).first?.hasEnded == false)
    }

    /// The log of the weeks before this reads on: no word of it there.
    @Test func anOlderLogsReporterReadsAsOne() throws {
        let old = #"{"stuckReporter":{"app":"CrashReportClient","percent":98,"minutes":20}}"#
        #expect(try JSONDecoder().decode(AlertFacts.self, from: Data(old.utf8)) == .stuckReporter(app: "CrashReportClient", percent: 98, minutes: 20))
    }
}
