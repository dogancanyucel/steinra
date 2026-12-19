import Foundation
import Testing
@testable import PulseCore

@Suite struct JobsTests {
    @Test func lockReservationAndPausedSessionParse() throws {
        let lock = try #require(HeavyLock(json: ["pid": 4242, "name": "trellis-1024", "need_gb": 24.0, "since": "23:10",
                                                 "t": 1_794_400_000, "phase": "waiting"]))
        #expect(lock.name == "trellis-1024" && lock.needGB == 24 && !lock.running)
        #expect(HeavyLock(json: ["name": "x"]) == nil)
        // T148: waiting, it times the wait; running, the run: from the lock's last write, not from when it asked.
        let written = Date(timeIntervalSince1970: 1_794_403_600)
        #expect(HeavyLock(json: ["pid": 1, "name": "x", "t": 1_794_400_000, "phase": "waiting"], modified: written)?.started
            == Date(timeIntervalSince1970: 1_794_400_000))
        let ran = try #require(HeavyLock(json: ["pid": 1, "name": "x", "t": 1_794_400_000, "since": "23:10", "started": "00:10",
                                                "phase": "running"], modified: written))
        #expect(ran.started == written && ran.since == "00:10")
        let r = try #require(Reservation(json: ["pid": 7, "name": "blender-final-clip", "need_gb": 11.2, "used_gb": 13.0]))
        #expect(r.pendingGB == 0)
        #expect(PausedSession(json: ["session": "abc", "cwd": "/Users/x/Desktop/Projects/Cairn", "since": "01:02"]).project == "Cairn")
    }

    /// T150: render-run writes digits; a `.state` is written from inside Claude Code's sandbox too, and "-inf" as the
    /// gate's time ended Steinra when its row was drawn.
    @Test func aRenderStateThatHoldsNoTimeIsNotRead() throws {
        for bad in ["inf", "-inf", "nan", "1e300", "-5"] {
            #expect(RenderState(text: "name=x\npid=9\nstart=\(bad)\n") == nil, "start=\(bad)")
            let s = try #require(RenderState(text: "name=x\npid=9\nstart=1000\ngate=\(bad)\n"))
            #expect(s.renders == s.start, "gate=\(bad)")
        }
        #expect(RenderState(text: "pid=9\nstart=1000\nframes=-4\n")?.frames == nil)
    }

    /// T150: one line, bounded: the row, the Stop question and other agents' `steinra status` show it.
    @Test func aJobNameIsOneShortLine() {
        #expect(JobName.tidy("nw-a3 lumi\u{e7}") == "nw-a3 lumi\u{e7}")
        #expect(JobName.tidy("a\nrunning: 0\r\n\u{1B}[2Jb\t c") == "a running: 0 [2Jb c")
        #expect(JobName.tidy("safe\u{202E}gnp.exe") == "safe gnp.exe")
        #expect(JobName.tidy(String(repeating: "x", count: 5_000))?.count == JobName.limit)
        #expect(JobName.tidy(" \n ") == nil && JobName.tidy("") == nil)
        #expect(RenderState(text: "name=\u{1B}[2J\u{7}a\npid=9\nstart=1000\n")?.name == "[2J a")
    }

    @Test func renderStateAndETA() throws {
        let s = try #require(RenderState(text: "name=shot-a\npreset=final\nengine=blender\nframes=240\nout=/r/out\nstamp=/t/s\nstart=1794400000\nlog=/t/l\npid=991\n"))
        #expect(s.name == "shot-a" && s.frames == 240 && s.pid == 991 && s.engine == "blender")
        #expect(RenderState(text: "name=x\npid=abc\nstart=1") == nil)
        #expect(!s.atGate && s.renders == s.start)
        let gated = "name=a\nstart=1000\npid=9\ngated=1\n"
        #expect(RenderState(text: gated)?.atGate == true)
        let granted = try #require(RenderState(text: gated + "gate=5000\n"))
        #expect(!granted.atGate && granted.renders == Date(timeIntervalSince1970: 5000) && granted.start == Date(timeIntervalSince1970: 1000))
        #expect(Progress.eta(elapsed: 600, done: 60, total: 240) == 1800)
        #expect(Progress.eta(elapsed: 600, done: 0, total: 240) == nil)
        #expect(Progress.eta(elapsed: 600, done: 10, total: nil) == nil)
    }

    @Test func runningNowReadsOnlyThatSectionAndSkipsNothing() {
        let md = "# Where\n## What we have\n- a thing\n## Running now\n- render shot-a · pid 991 · ETA 20:15\n- Nothing else.\n## Next step\n- later\n"
        #expect(RunningNow.lines(md) == ["render shot-a · pid 991 · ETA 20:15"])
        #expect(RunningNow.lines("## Running now\n- Nothing (checked).\n").isEmpty)
    }

    @Test func runningNowSkipsNoneTheWayAgentsWriteIt() {
        for empty in ["No heavy job is running.", "No render runs here.", "(none)", "None.", "none — checked 12:50", "—"] {
            #expect(RunningNow.lines("## Running now\n- \(empty)\n").isEmpty, "\(empty)")
        }
        #expect(RunningNow.lines("## Running now\n- nothingburger render · pid 4\n") == ["nothingburger render · pid 4"])
        #expect(RunningNow.lines("## Running now\n- no-lumen render, running since 12:50\n- No. 3 clip · pid 4\n- No frames yet - render s12 running, pid 4\n").count == 3)
    }

    /// T148: a job named "wan 2.2, 14B" moved every column after it, and its estimate read another field.
    @Test func aLedgerNameMayHoldCommasAndQuotes() {
        let rows = Ledger.parse("date,name,need_gb,peak_gb,seconds,exit,host\nd,\"wan 2.2, \"\"14B\"\"\",8,7.5,600,0,mac\nd,plain,8,7,60,0,mac\n")
        #expect(rows.map(\.name) == ["wan 2.2, \"14B\"", "plain"] && rows.map(\.seconds) == [600, 60])
    }

    // The Mac's notes view only (Windows has none yet): Windows' Foundation (swift-corelibs) parses no inline Markdown
    // and its attribute runs are no Collection, so the test would judge a Foundation the notes never run on.
    #if !os(Windows)
    @Test func noteDrawsItsMarkdownWithoutMarksOrLinks() {
        let shown = RunningNow.display("**2026-11-22 (s81): sound server** — `python3 -m http.server 8765` [page](http://127.0.0.1:8765/)")
        #expect(String(shown.characters) == "2026-11-22 (s81): sound server — python3 -m http.server 8765 page")
        #expect(shown.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(shown.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
        #expect(!shown.runs.contains { $0.link != nil })
        // Text Markdown cannot parse stays as written.
        #expect(String(RunningNow.display("render shot-a · pid 991").characters) == "render shot-a · pid 991")
    }
    #endif
}

@Suite struct PlannerTests {
    let gb: UInt64 = 1 << 30
    func c(_ n: String, _ id: String, _ g: Double, front: Bool = false) -> Candidate {
        Candidate(name: n, appPath: "/Applications/\(n).app", bundleID: id, bytes: UInt64(g * Double(1 << 30)), isFrontmost: front)
    }

    @Test func biggestIdleFirstAndSkipsProtectedAndFrontmost() {
        let apps = [c("Chrome", "com.google.Chrome", 4), c("Slack", "com.tinyspeck.slackmacgap", 1.5),
                    c("Claude", "com.anthropic.claudefordesktop", 3), c("Steam", "com.valvesoftware.steam", 2),
                    c("Xcode", "com.apple.dt.Xcode", 6), c("Figma", "com.figma.Desktop", 5, front: true)]
        let p = FreeUpPlanner.plan(apps)
        #expect(p.suggestions.map(\.name) == ["Chrome", "Steam", "Slack"])
        #expect(p.freedBytes == UInt64(7.5 * Double(gb)))
    }

    @Test func optimizeSuggestsEveryIdleAppAboveTheFloor() {
        let apps = [c("Chrome", "com.google.Chrome", 4), c("Tiny", "com.x.tiny", 0.1), c("Slack", "com.tinyspeck.slackmacgap", 0.5)]
        #expect(FreeUpPlanner.plan(apps).suggestions.map(\.name) == ["Chrome", "Slack"])
    }
}

@Suite struct SafeServicesTests {
    func row(_ path: String, uid: UInt32 = 501, mb: UInt64) -> ProcessRow { ProcessRow(pid: 77, path: path, uid: uid, footprint: mb << 20) }

    @Test func onlyListedServicesOfTheOwnersUserAboveTheFloor() {
        let rows = [row("/System/Library/PrivateFrameworks/MediaAnalysis.framework/Versions/A/mediaanalysisd", mb: 900),
                    row("/System/Library/PrivateFrameworks/PhotoLibraryServices.framework/Versions/A/Support/photolibraryd", mb: 900),
                    row("/System/Library/PrivateFrameworks/CoreSuggestions.framework/Versions/A/Support/suggestd", mb: 40),
                    row("/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/corespotlightd", uid: 0, mb: 500)]
        let c = SafeServices.candidates(rows, myUID: 501)
        #expect(c.map(\.name) == ["mediaanalysisd"], "the executable; PulseText names it")
        #expect(c.first?.servicePID == 77)
    }

    @Test func servicesAreSuggestedEvenThoughTheyAreApples() {
        let svc = Candidate(name: "mediaanalysisd", appPath: "/x/mediaanalysisd", bundleID: "", bytes: 900 << 20,
                            isFrontmost: false, servicePID: 77)
        let tiny = Candidate(name: "Tiny", appPath: "/A/Tiny.app", bundleID: "com.x.tiny", bytes: 50 << 20, isFrontmost: false)
        #expect(FreeUpPlanner.plan([tiny, svc]).suggestions == [svc])
    }
}
